// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IArbitration} from "./interfaces/IArbitration.sol";
import {Linked} from "./shared/Linked.sol";
import {Commitments} from "./shared/Commitments.sol";

/// @dev Reusable S-07/S-10 foundation; lifecycle hooks are overridden by Arbitration.
abstract contract ArbitrationVoting is IArbitration, Linked {
  mapping(address => Juror) internal jurors;
  address[] internal jurorPool;
  mapping(uint256 => mapping(address => bool)) internal jurorStakeLocks;
  mapping(uint256 => Voting) internal voting;
  mapping(uint256 => mapping(address => bool)) internal votingPanel;
  mapping(uint256 => mapping(address => Vote)) internal votes;

  /// @dev Original S-10 initializer, retained for the regression harness. The production
  /// lifecycle prepares its own round after evidence acknowledgements, including its standby.
  function _startVoting(
    uint256 disputeId,
    uint256 submissionId,
    address[] memory panel,
    uint64 commitDeadline,
    uint64 revealDeadline
  ) internal {
    require(voting[disputeId].commitDeadline == 0, VotingAlreadyStarted());
    require(
      commitDeadline > block.timestamp && revealDeadline > commitDeadline,
      InvalidVotingDeadlines()
    );
    require(panel.length != 0 && panel.length % 2 == 1, InvalidPanel());
    voting[disputeId] = Voting(submissionId, commitDeadline, revealDeadline, 0, 0);
    for (uint256 i = 0; i < panel.length; i++) {
      _lockJurorStake(disputeId, panel[i]);
      votingPanel[disputeId][panel[i]] = true;
    }
    emit VotingStarted(disputeId, commitDeadline, revealDeadline);
  }

  function commitVote(uint256 disputeId, bytes32 commitment) external {
    Voting storage round = _getVoting(disputeId);
    require(votingPanel[disputeId][msg.sender], JurorNotOnPanel());
    require(block.timestamp < round.commitDeadline, CommitPeriodEnded());
    _checkCommit(disputeId, msg.sender);
    require(commitment != bytes32(0), EmptyVoteCommitment());
    Vote storage vote = votes[disputeId][msg.sender];
    require(vote.commitment == bytes32(0), VoteAlreadyCommitted());
    vote.commitment = commitment;
    emit VoteCommitted(disputeId, msg.sender, commitment);
  }

  function revealVote(uint256 disputeId, bool valid, bytes32 salt) external {
    Voting storage round = _getVoting(disputeId);
    require(votingPanel[disputeId][msg.sender], JurorNotOnPanel());
    require(
      block.timestamp >= round.commitDeadline && block.timestamp < round.revealDeadline,
      NotRevealPeriod()
    );
    _checkReveal(disputeId, msg.sender);
    Vote storage vote = votes[disputeId][msg.sender];
    require(vote.commitment != bytes32(0), VoteNotCommitted());
    require(!vote.revealed, VoteAlreadyRevealed());
    require(
      vote.commitment == Commitments.vote(
        block.chainid, address(this), disputeId, msg.sender, valid, salt
      ),
      VoteCommitmentMismatch()
    );
    vote.revealed = true;
    vote.valid = valid;
    if (valid) round.validVotes += 1;
    else round.invalidVotes += 1;
    emit VoteRevealed(disputeId, msg.sender, valid);
  }

  function getVoting(uint256 disputeId) external view returns (Voting memory) {
    return _getVoting(disputeId);
  }

  function getVote(uint256 disputeId, address juror) external view returns (Vote memory) {
    _getVoting(disputeId);
    return votes[disputeId][juror];
  }

  function _getVoting(uint256 disputeId) internal view returns (Voting storage round) {
    round = voting[disputeId];
    require(round.commitDeadline != 0, VotingNotStarted());
  }

  function registerJuror() external {
    require(!jurors[msg.sender].registered, JurorAlreadyRegistered());
    jurors[msg.sender].registered = true;
    jurorPool.push(msg.sender);
    emit JurorRegistered(msg.sender);
  }

  function stake() external payable {
    Juror storage juror = jurors[msg.sender];
    require(juror.registered, JurorNotRegistered());
    require(msg.value != 0, InvalidStakeAmount());
    juror.stake += msg.value;
    emit JurorStaked(msg.sender, msg.value);
  }

  function unstake(uint256 amount) external {
    Juror storage juror = jurors[msg.sender];
    require(juror.registered, JurorNotRegistered());
    require(amount != 0, InvalidStakeAmount());
    require(juror.activePanels == 0, StakeLocked());
    require(amount <= juror.stake, InsufficientStake());

    // Update before calling the recipient, so callbacks cannot withdraw the same stake twice.
    juror.stake -= amount;
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, StakeTransferFailed());
    emit JurorUnstaked(msg.sender, amount);
  }

  function getJuror(address juror) external view returns (Juror memory) {
    return jurors[juror];
  }

  function getJurorCount() external view returns (uint256) {
    return jurorPool.length;
  }

  function getJurorAt(uint256 index) external view returns (address) {
    return jurorPool[index];
  }

  function isJurorStakeLocked(uint256 disputeId, address juror) external view returns (bool) {
    return jurorStakeLocks[disputeId][juror];
  }

  /// @dev Called by panel selection in this contract. No external caller may create a lock.
  /// The full stake, including later deposits, stays locked until every panel releases it.
  function _lockJurorStake(uint256 disputeId, address jurorAddress) internal {
    Juror storage juror = jurors[jurorAddress];
    require(juror.registered, JurorNotRegistered());
    require(juror.stake != 0, InvalidStakeAmount());
    require(!jurorStakeLocks[disputeId][jurorAddress], JurorAlreadyOnPanel());
    jurorStakeLocks[disputeId][jurorAddress] = true;
    juror.activePanels += 1;
    emit JurorStakeLocked(disputeId, jurorAddress);
  }

  /// @dev Called by dispute settlement after rewards and penalties have been applied.
  /// Each dispute releases only its own lock; other panels keep the stake locked.
  function _unlockJurorStake(uint256 disputeId, address jurorAddress) internal {
    require(jurorStakeLocks[disputeId][jurorAddress], JurorNotOnPanel());
    delete jurorStakeLocks[disputeId][jurorAddress];
    jurors[jurorAddress].activePanels -= 1;
    emit JurorStakeUnlocked(disputeId, jurorAddress);
  }

  function _checkCommit(uint256, address) internal view virtual {}

  function _checkReveal(uint256, address) internal view virtual {}
}
