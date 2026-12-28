// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {ArbitrationAccounting} from "./ArbitrationAccounting.sol";
import {ArbitrationTypes as T} from "./shared/ArbitrationTypes.sol";
import {ISubmissions} from "./interfaces/ISubmissions.sol";
import {IArbitrationAbortReceiver} from "./interfaces/IArbitrationAbortReceiver.sol";

/// @notice Three levels, one precommitted replacement wave per level, bounded administrative fallback.
contract Arbitration is ArbitrationAccounting {
  uint64 public constant REPLACEMENT_EXTENSION = 24 hours;
  uint256 private nextDisputeId = 1;
  uint256 private nextRoundId = 1;
  mapping(uint256 => T.Dispute) private disputes;
  mapping(uint256 => T.Round) private rounds;
  mapping(uint256 => uint256) public disputeForSubmission;
  mapping(uint256 => mapping(uint8 => uint256)) public roundAtLevel;
  mapping(uint256 => uint256) private requestRound;
  mapping(uint256 => mapping(address => bool)) public evidenceAcknowledged;
  mapping(uint256 => mapping(address => bytes32)) public encryptionKeyHash;
  mapping(uint256 => mapping(address => bool)) public activeSeat;
  mapping(uint256 => mapping(address => bool)) public promotedSeat;

  event PanelRequested(uint256 indexed disputeId, uint256 indexed roundId, uint256 requestId, bytes32 candidatesHash);
  event PanelSelected(uint256 indexed disputeId, uint256 indexed roundId, address[] seats, address[] standbys);
  event EvidenceAnchored(uint256 indexed roundId, bytes32 evidenceHash);
  event JurorReplaced(uint256 indexed roundId, address indexed removed, address indexed replacement, uint64 revealDeadline);
  event ProvisionalRuling(uint256 indexed disputeId, uint256 indexed roundId, bool valid, uint64 appealDeadline);
  event DisputeFinalized(uint256 indexed disputeId, bool hasRuling, bool valid);
  event RulingDelivery(uint256 indexed disputeId, bool delivered);
  event RoundFailed(uint256 indexed roundId, T.Phase failedPhase);

  function getDispute(uint256 disputeId) external view returns (T.Dispute memory) {
    return _dispute(disputeId);
  }

  function getRound(uint256 roundId) external view returns (T.Round memory) {
    require(rounds[roundId].phase != T.Phase.None, WrongPhase());
    return rounds[roundId];
  }

  function isEligible(uint256 disputeId, address juror) external view returns (bool) {
    T.Dispute storage d = _dispute(disputeId);
    return _eligible(disputeId, juror, d.company, d.whitehat);
  }

  function openDispute(
    uint256 submissionId, address company, address whitehat, uint256 rejectionBond, uint256 disputeBond
  ) external payable onlySubmissions returns (uint256 disputeId) {
    require(configured, PolicyNotConfigured());
    require(company != address(0) && whitehat != address(0), InvalidPolicy());
    require(msg.value == rejectionBond + disputeBond, IncorrectPayment());
    require(disputeForSubmission[submissionId] == 0, DuplicateDispute());
    disputeId = nextDisputeId++;
    T.Dispute storage d = disputes[disputeId];
    d.submissionId = submissionId;
    d.company = company;
    d.whitehat = whitehat;
    d.rejectionBond = rejectionBond;
    d.disputeBond = disputeBond;
    d.level = 1;
    d.status = T.DisputeStatus.Active;
    disputeForSubmission[submissionId] = disputeId;
    // For automatic Company-timeout disputes the beneficiary is still the Whitehat,
    // never the unrelated address that called Submissions.finalize.
    levelAccounts[disputeId][1].applicant = whitehat;
    _newRound(disputeId, d);
    emit DisputeOpened(disputeId, submissionId);
  }

  function _newRound(uint256 disputeId, T.Dispute storage d) private {
    uint256 roundId = nextRoundId++;
    d.roundId = roundId;
    roundAtLevel[disputeId][d.level] = roundId;
    T.Round storage r = rounds[roundId];
    r.disputeId = disputeId;
    r.level = d.level;
    r.phase = T.Phase.Selecting;
    r.deadline = uint64(block.timestamp) + policy.selectionPeriod;
  }

  /// @notice Freezes eligibility AND reserves collateral before asking for entropy.
  /// Selection is a separate transaction: openDispute never synchronously calls Submissions.
  function requestPanel(uint256 roundId) external {
    T.Round storage r = rounds[roundId];
    require(r.phase == T.Phase.Selecting && r.requestId == 0, WrongPhase());
    require(block.timestamp < r.deadline, DeadlineExpired());
    T.Dispute storage d = disputes[r.disputeId];
    uint256 requiredFee = levelFee(r.level);
    if (r.level == 1) {
      require(sponsoredFees[d.submissionId] >= requiredFee, IncorrectPayment());
      sponsoredFees[d.submissionId] -= requiredFee;
      r.feeBudget = requiredFee;
      r.feeSponsor = feeSponsors[d.submissionId];
    }
    uint256 size = uint256(r.level) * 2 + 1;
    for (uint256 i = 0; i < jurorPool.length; i++) {
      address juror = jurorPool[i];
      if (_eligible(r.disputeId, juror, d.company, d.whitehat)) {
        _reserve(r.disputeId, juror);
        r.candidates.push(juror);
        encryptionKeyHash[roundId][juror] = keccak256(keyRegistry.keyOf(juror));
      }
    }
    if (r.candidates.length < size) {
      _failRound(roundId);
      return;
    }
    try randomnessProvider.requestRandomness() returns (uint256 requestId) {
      require(requestId != 0 && requestRound[requestId] == 0, InvalidPolicy());
      r.requestId = requestId;
      requestRound[requestId] = roundId;
      emit PanelRequested(r.disputeId, roundId, requestId, keccak256(abi.encode(r.candidates)));
    } catch {
      _failRound(roundId);
    }
  }

  /// @notice Stores only entropy. Duplicate, unknown, expired and obsolete callbacks are ignored.
  function receiveRandomness(uint256 requestId, uint256 seed) external {
    require(msg.sender == address(randomnessProvider), UnauthorizedParty());
    T.Round storage r = rounds[requestRound[requestId]];
    if (r.phase != T.Phase.Selecting || r.entropyReady || block.timestamp >= r.deadline) return;
    r.seed = seed;
    r.entropyReady = true;
  }

  function selectPanel(uint256 roundId) external {
    T.Round storage r = rounds[roundId];
    require(r.phase == T.Phase.Selecting && r.entropyReady, WrongPhase());
    require(block.timestamp < r.deadline, DeadlineExpired());
    uint256 size = uint256(r.level) * 2 + 1;
    uint256 count = r.candidates.length > size * 2 ? size * 2 : r.candidates.length;
    address[] memory pool = r.candidates;
    uint256 nonce;
    for (uint256 i = 0; i < count; i++) {
      uint256 remaining = pool.length - i;
      uint256 threshold;
      unchecked { threshold = (0 - remaining) % remaining; }
      uint256 word;
      do { word = uint256(keccak256(abi.encode(r.seed, roundId, nonce++))); } while (word < threshold);
      uint256 index = i + word % remaining;
      (pool[i], pool[index]) = (pool[index], pool[i]);
      address juror = pool[i];
      r.selected.push(juror);
      usedJurors[r.disputeId][juror] = true;
      votingPanel[roundId][juror] = true;
      if (i < size) {
        r.seats.push(juror);
        activeSeat[roundId][juror] = true;
      } else r.standbys.push(juror);
    }
    for (uint256 i = count; i < pool.length; i++) _release(r.disputeId, pool[i]);
    r.phase = T.Phase.Evidence;
    r.deadline = uint64(block.timestamp) + policy.evidencePeriod;
    emit PanelSelected(r.disputeId, roundId, r.seats, r.standbys);
  }

  /// @notice Hash of the committed report package and encrypted panel delivery manifest.
  /// No plaintext, salt or decryption key belongs on chain. Jurors verify report identity privately.
  function submitEvidence(uint256 roundId, bytes32 evidenceHash) external {
    T.Round storage r = rounds[roundId];
    require(r.phase == T.Phase.Evidence, WrongPhase());
    require(block.timestamp < r.deadline, DeadlineExpired());
    require(msg.sender == disputes[r.disputeId].whitehat, UnauthorizedParty());
    require(evidenceHash != bytes32(0) && r.evidenceHash == bytes32(0), InvalidPolicy());
    r.evidenceHash = evidenceHash;
    emit EvidenceAnchored(roundId, evidenceHash);
  }

  function acknowledgeEvidence(uint256 roundId, bytes32 evidenceHash) external {
    T.Round storage r = rounds[roundId];
    require(r.phase == T.Phase.Evidence, WrongPhase());
    require(block.timestamp < r.deadline, DeadlineExpired());
    require(votingPanel[roundId][msg.sender], JurorNotOnPanel());
    require(r.evidenceHash != bytes32(0) && r.evidenceHash == evidenceHash, InvalidPolicy());
    evidenceAcknowledged[roundId][msg.sender] = true;
  }

  function beginVoting(uint256 roundId) external {
    T.Round storage r = rounds[roundId];
    require(r.phase == T.Phase.Evidence, WrongPhase());
    require(block.timestamp < r.deadline, DeadlineExpired());
    for (uint256 i = 0; i < r.selected.length; i++) require(evidenceAcknowledged[roundId][r.selected[i]], WrongPhase());
    uint64 commitDeadline = uint64(block.timestamp) + policy.commitPeriod;
    uint64 revealDeadline = commitDeadline + policy.revealPeriod;
    voting[roundId] = Voting(disputes[r.disputeId].submissionId, commitDeadline, revealDeadline, 0, 0);
    r.originalRevealDeadline = revealDeadline;
    r.deadline = commitDeadline;
    r.phase = T.Phase.Commit;
    emit VotingStarted(roundId, commitDeadline, revealDeadline);
  }

  /// @notice Applies expired phases; no caller can choose a replacement or extend its deadline.
  function advanceRound(uint256 roundId) external {
    T.Round storage r = rounds[roundId];
    if (r.phase == T.Phase.Selecting || r.phase == T.Phase.Evidence) {
      require(block.timestamp >= r.deadline, DeadlineNotReached());
      _failRound(roundId);
      return;
    }
    if (r.phase == T.Phase.Commit) {
      require(block.timestamp >= r.deadline, DeadlineNotReached());
      for (uint256 i = 0; i < r.selected.length; i++) {
        address juror = r.selected[i];
        if (votes[roundId][juror].commitment == bytes32(0)) _fault(r.disputeId, roundId, r.level, juror, true);
      }
      r.phase = T.Phase.Reveal;
      r.deadline = r.originalRevealDeadline;
      return;
    }
    require(r.phase == T.Phase.Reveal, WrongPhase());
    uint256 count = voting[roundId].validVotes + voting[roundId].invalidVotes;
    if (count == r.seats.length) { _rule(roundId); return; }
    require(block.timestamp >= r.deadline, DeadlineNotReached());
    for (uint256 i = 0; i < r.seats.length; i++) {
      address juror = r.seats[i];
      // A missed commit was already recorded. Never double-charge it as a missed reveal.
      if (!votes[roundId][juror].revealed && !faultRecorded[roundId][juror]) {
        _fault(r.disputeId, roundId, r.level, juror, false);
      }
    }
    if (r.replacementUsed || !_replaceMissing(roundId)) { _failRound(roundId); return; }
    r.deadline = voting[roundId].revealDeadline;
  }

  /// @dev One simultaneous wave after the original reveal deadline collects BOTH types of gaps.
  /// Every reserve committed before any reveal; promotion order is fixed by the random draw.
  function _replaceMissing(uint256 roundId) private returns (bool) {
    T.Round storage r = rounds[roundId];
    uint256 missing;
    uint256 ready;
    for (uint256 i = 0; i < r.seats.length; i++) if (!votes[roundId][r.seats[i]].revealed) missing++;
    for (uint256 i = 0; i < r.standbys.length; i++) {
      if (votes[roundId][r.standbys[i]].commitment != bytes32(0)) ready++;
    }
    if (ready < missing) return false;
    r.replacementUsed = true;
    uint64 deadline = uint64(block.timestamp) + REPLACEMENT_EXTENSION;
    voting[roundId].revealDeadline = deadline;
    uint256 cursor;
    for (uint256 i = 0; i < r.seats.length; i++) {
      address removed = r.seats[i];
      if (votes[roundId][removed].revealed) continue;
      while (votes[roundId][r.standbys[cursor]].commitment == bytes32(0)) cursor++;
      address replacement = r.standbys[cursor++];
      activeSeat[roundId][removed] = false;
      r.seats[i] = replacement;
      activeSeat[roundId][replacement] = true;
      promotedSeat[roundId][replacement] = true;
      emit JurorReplaced(roundId, removed, replacement, deadline);
    }
    return true;
  }

  function _rule(uint256 roundId) private {
    T.Round storage r = rounds[roundId];
    r.phase = T.Phase.Complete;
    T.Dispute storage d = disputes[r.disputeId];
    d.hasRuling = true;
    d.valid = voting[roundId].validVotes > voting[roundId].invalidVotes;
    if (d.level == 3) { _finish(r.disputeId, false); return; }
    d.status = T.DisputeStatus.Appealable;
    d.appealDeadline = uint64(block.timestamp) + policy.appealPeriod;
    emit ProvisionalRuling(r.disputeId, roundId, d.valid, d.appealDeadline);
  }

  function appeal(uint256 disputeId) external payable {
    T.Dispute storage d = _dispute(disputeId);
    require(d.status == T.DisputeStatus.Appealable && d.level < 3, WrongPhase());
    require(block.timestamp < d.appealDeadline, DeadlineExpired());
    require(msg.sender == (d.valid ? d.company : d.whitehat), UnauthorizedParty());
    uint8 nextLevel = d.level + 1;
    require(msg.value == levelFee(nextLevel) + policy.appealBond, IncorrectPayment());
    d.level = nextLevel;
    d.status = T.DisputeStatus.Active;
    levelAccounts[disputeId][nextLevel].applicant = msg.sender;
    levelAccounts[disputeId][nextLevel].appealBond = policy.appealBond;
    _newRound(disputeId, d);
    T.Round storage r = rounds[d.roundId];
    r.feeBudget = levelFee(nextLevel);
    r.feeSponsor = msg.sender;
  }

  function finalizeDispute(uint256 disputeId) external {
    T.Dispute storage d = _dispute(disputeId);
    require(d.status == T.DisputeStatus.Appealable, WrongPhase());
    require(block.timestamp >= d.appealDeadline, DeadlineNotReached());
    _finish(disputeId, false);
  }

  function _failRound(uint256 roundId) private {
    T.Round storage r = rounds[roundId];
    emit RoundFailed(roundId, r.phase);
    // A selection failure has no selected panel; all frozen candidates must be released.
    if (r.phase == T.Phase.Selecting) {
      for (uint256 i = 0; i < r.candidates.length; i++) _release(r.disputeId, r.candidates[i]);
    }
    r.phase = T.Phase.Failed;
    _finish(r.disputeId, !disputes[r.disputeId].hasRuling);
  }

  function _finish(uint256 disputeId, bool aborted) private {
    T.Dispute storage d = disputes[disputeId];
    require(!d.accounted, WrongPhase());
    d.status = aborted ? T.DisputeStatus.AbortedNoRuling : T.DisputeStatus.Final;
    d.accounted = true;
    _allocateBondsAndPenalties(disputeId, d);
    for (uint8 level = 1; level <= d.level; level++) {
      uint256 roundId = roundAtLevel[disputeId][level];
      T.Round storage r = rounds[roundId];
      uint256 fees;
      for (uint256 i = 0; i < r.selected.length; i++) {
        address juror = r.selected[i];
        uint256 fee = votes[roundId][juror].revealed ? policy.jurorFee : 0;
        if (i >= uint256(r.level) * 2 + 1 && votes[roundId][juror].commitment != bytes32(0) && !faultRecorded[roundId][juror]) fee += policy.standbyFee;
        fees += fee;
        claimable[juror] += fee;
        _release(disputeId, juror);
      }
      claimable[r.feeSponsor] += r.feeBudget - fees;
    }
    emit DisputeFinalized(disputeId, d.hasRuling, d.valid);
    if (d.hasRuling) emit Ruled(disputeId, d.submissionId, d.valid);
  }

  /// @notice Retries only delivery, never the economic accounting. Recipient state reverts atomically on failure.
  function deliverRuling(uint256 disputeId) external returns (bool delivered) {
    T.Dispute storage d = _dispute(disputeId);
    require(d.accounted && !d.delivered, WrongPhase());
    require(submissions.code.length != 0, InvalidPolicy());
    d.delivered = true;
    bytes memory data = d.hasRuling
      ? abi.encodeCall(ISubmissions.onRuling, (d.submissionId, d.valid))
      : abi.encodeCall(IArbitrationAbortReceiver.onArbitrationAborted, (d.submissionId));
    (delivered, ) = submissions.call(data);
    if (!delivered) d.delivered = false;
    emit RulingDelivery(disputeId, delivered);
  }

  function _checkCommit(uint256 roundId, address) internal view override {
    // Legacy harness rounds have no lifecycle record; production cannot create those rounds.
    if (rounds[roundId].phase != T.Phase.None) require(rounds[roundId].phase == T.Phase.Commit, WrongPhase());
  }

  function _checkReveal(uint256 roundId, address juror) internal view override {
    if (rounds[roundId].phase != T.Phase.None) {
      require(rounds[roundId].phase == T.Phase.Reveal, WrongPhase());
      require(activeSeat[roundId][juror], JurorNotOnPanel());
      if (!promotedSeat[roundId][juror]) require(block.timestamp < rounds[roundId].originalRevealDeadline, NotRevealPeriod());
    }
  }

  function _dispute(uint256 disputeId) private view returns (T.Dispute storage d) {
    d = disputes[disputeId];
    require(d.status != T.DisputeStatus.None, WrongPhase());
  }
}
