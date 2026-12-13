// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {ArbitrationVoting} from "./ArbitrationVoting.sol";
import {ArbitrationTypes as T} from "./shared/ArbitrationTypes.sol";
import {IRandomnessProvider} from "./interfaces/IRandomnessProvider.sol";
import {IKeyRegistry} from "./interfaces/IKeyRegistry.sol";

/// @dev Keeps economic ledgers separate from panel progression. No outcome-based juror slashing.
abstract contract ArbitrationAccounting is ArbitrationVoting {
  T.Policy internal policy;

  function getPolicy() external view returns (T.Policy memory) { return policy; }
  bool public configured;
  IRandomnessProvider public randomnessProvider;
  IKeyRegistry public keyRegistry;
  mapping(address => uint256) public reservedStake;
  mapping(uint256 => mapping(address => uint256)) public allocatedStake;
  mapping(uint256 => mapping(address => bool)) public usedJurors;
  mapping(address => bool) public inactive;
  mapping(address => uint256) public faultCount;
  mapping(address => uint256) public suspendedUntil;
  mapping(uint256 => mapping(address => bool)) public faultRecorded;
  mapping(uint256 => mapping(uint8 => T.LevelAccount)) internal levelAccounts;
  mapping(address => uint256) public claimable;
  mapping(uint256 => uint256) public sponsoredFees;
  mapping(uint256 => address) public feeSponsors;

  error InvalidPolicy();
  error PolicyNotConfigured();
  error WrongPhase();
  error IncorrectPayment();
  error NoClaim();
  error TransferFailed();
  error DuplicateDispute();
  error UnauthorizedParty();
  error DeadlineNotReached();
  error DeadlineExpired();

  event PolicyConfigured(address indexed provider, address indexed keyRegistry);
  event ParticipationFault(uint256 indexed disputeId, uint256 indexed roundId, address indexed juror, bool missedCommit, uint256 penalty);
  event PenaltyAllocated(uint256 indexed disputeId, uint8 indexed level, address indexed applicant, uint256 compensation, uint256 remainder);
  event FeesSponsored(uint256 indexed submissionId, address indexed sponsor, uint256 amount);

  /// @notice One-time setup before accepting disputes. Tests use explicitly illustrative values.
  function configure(T.Policy calldata p, IRandomnessProvider provider, IKeyRegistry keys) external {
    require(msg.sender == deployer, NotDeployer());
    require(!configured && address(provider).code.length != 0 && address(keys).code.length != 0, InvalidPolicy());
    require(p.minimumStake != 0 && p.caseCollateral != 0, InvalidPolicy());
    require(p.selectionPeriod != 0 && p.evidencePeriod != 0 && p.commitPeriod != 0 && p.revealPeriod != 0 && p.appealPeriod != 0, InvalidPolicy());
    require(p.suspensionPeriod != 0 && p.faultThreshold != 0, InvalidPolicy());
    require(p.losingCompensationBps <= 10_000 && p.abortedCompensationBps <= 10_000, InvalidPolicy());
    require(p.penaltyRemainderRecipient != address(0) && p.forfeitedBondRecipient != address(0), InvalidPolicy());
    policy = p;
    randomnessProvider = provider;
    keyRegistry = keys;
    configured = true;
    emit PolicyConfigured(address(provider), address(keys));
  }

  function setJurorActive(bool active) external {
    require(jurors[msg.sender].registered, JurorNotRegistered());
    inactive[msg.sender] = !active;
  }

  function freeStake(address juror) public view returns (uint256) {
    return jurors[juror].stake - reservedStake[juror];
  }

  function _eligible(uint256 disputeId, address juror, address company, address whitehat) internal view returns (bool) {
    return jurors[juror].registered && !inactive[juror] && juror != company && juror != whitehat
      && !usedJurors[disputeId][juror] && block.timestamp >= suspendedUntil[juror]
      && jurors[juror].stake >= policy.minimumStake && freeStake(juror) >= policy.caseCollateral
      && keyRegistry.keyOf(juror).length == 32;
  }

  function _reserve(uint256 disputeId, address juror) internal {
    _lockJurorStake(disputeId, juror);
    allocatedStake[disputeId][juror] = policy.caseCollateral;
    reservedStake[juror] += policy.caseCollateral;
  }

  function _release(uint256 disputeId, address juror) internal {
    reservedStake[juror] -= allocatedStake[disputeId][juror];
    delete allocatedStake[disputeId][juror];
    _unlockJurorStake(disputeId, juror);
  }

  function _fault(uint256 disputeId, uint256 roundId, uint8 level, address juror, bool missedCommit) internal {
    if (faultRecorded[roundId][juror]) return;
    faultRecorded[roundId][juror] = true;
    uint256 amount = allocatedStake[disputeId][juror];
    allocatedStake[disputeId][juror] = 0;
    reservedStake[juror] -= amount;
    jurors[juror].stake -= amount;
    levelAccounts[disputeId][level].penalty += amount;
    faultCount[juror]++;
    if (faultCount[juror] >= policy.faultThreshold) suspendedUntil[juror] = block.timestamp + policy.suspensionPeriod;
    emit ParticipationFault(disputeId, roundId, juror, missedCommit, amount);
  }

  function levelAccount(uint256 disputeId, uint8 level) external view returns (T.LevelAccount memory) {
    return levelAccounts[disputeId][level];
  }

  /// @notice One current sponsor per submission; replacing unconsumed funding refunds its owner.
  function sponsorFees(uint256 submissionId) external payable {
    require(configured, PolicyNotConfigured());
    require(msg.value != 0, IncorrectPayment());
    address previous = feeSponsors[submissionId];
    if (previous != msg.sender) {
      // A dust deposit must not monopolize another submission's funding slot.
      require(msg.value >= levelFee(1) && msg.value >= sponsoredFees[submissionId], IncorrectPayment());
      claimable[previous] += sponsoredFees[submissionId];
      sponsoredFees[submissionId] = 0;
    }
    feeSponsors[submissionId] = msg.sender;
    sponsoredFees[submissionId] += msg.value;
    emit FeesSponsored(submissionId, msg.sender, msg.value);
  }

  function withdrawSponsorship(uint256 submissionId) external {
    require(feeSponsors[submissionId] == msg.sender, UnauthorizedParty());
    uint256 amount = sponsoredFees[submissionId];
    sponsoredFees[submissionId] = 0;
    claimable[msg.sender] += amount;
  }

  function levelFee(uint8 level) public view returns (uint256) {
    require(level >= 1 && level <= 3, InvalidPolicy());
    return (uint256(level) * 2 + 1) * (policy.jurorFee + policy.standbyFee);
  }

  function claim() external {
    uint256 amount = claimable[msg.sender];
    require(amount != 0, NoClaim());
    delete claimable[msg.sender];
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, TransferFailed());
  }

  function _allocateBondsAndPenalties(uint256 disputeId, T.Dispute storage d) internal {
    bool aborted = d.status == T.DisputeStatus.AbortedNoRuling;
    claimable[aborted || !d.valid ? d.company : policy.forfeitedBondRecipient] += d.rejectionBond;
    claimable[aborted || d.valid ? d.whitehat : policy.forfeitedBondRecipient] += d.disputeBond;
    for (uint8 level = 1; level <= d.level; level++) {
      T.LevelAccount storage a = levelAccounts[disputeId][level];
      bool won = (a.applicant == d.whitehat) == d.valid;
      uint256 bps = aborted ? policy.abortedCompensationBps : won ? 10_000 : policy.losingCompensationBps;
      // Split multiplication avoids overflow for arbitrary ETH balances.
      uint256 compensation = a.penalty / 10_000 * bps + a.penalty % 10_000 * bps / 10_000;
      claimable[a.applicant] += compensation;
      claimable[policy.penaltyRemainderRecipient] += a.penalty - compensation;
      claimable[aborted || won ? a.applicant : policy.forfeitedBondRecipient] += a.appealBond;
      emit PenaltyAllocated(disputeId, level, a.applicant, compensation, a.penalty - compensation);
    }
  }
}
