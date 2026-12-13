// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

/// @notice Juror registration, ETH staking, and dispute arbitration.
interface IArbitration {
  struct Juror {
    bool registered;
    uint256 stake;
    uint256 activePanels;
  }

  struct Voting {
    uint256 submissionId;
    uint64 commitDeadline;
    uint64 revealDeadline;
    uint256 validVotes;
    uint256 invalidVotes;
  }

  struct Vote {
    bytes32 commitment;
    bool revealed;
    bool valid;
  }

  error VotingAlreadyStarted();
  error VotingNotStarted();
  error InvalidVotingDeadlines();
  error InvalidPanel();
  error CommitPeriodEnded();
  error NotRevealPeriod();
  error EmptyVoteCommitment();
  error VoteAlreadyCommitted();
  error VoteNotCommitted();
  error VoteAlreadyRevealed();
  error VoteCommitmentMismatch();

  event VotingStarted(uint256 indexed disputeId, uint64 commitDeadline, uint64 revealDeadline);
  event VoteCommitted(uint256 indexed disputeId, address indexed juror, bytes32 commitment);
  event VoteRevealed(uint256 indexed disputeId, address indexed juror, bool valid);

  error JurorAlreadyRegistered();
  error JurorNotRegistered();
  error InvalidStakeAmount();
  error InsufficientStake();
  error StakeLocked();
  error StakeTransferFailed();
  error JurorAlreadyOnPanel();
  error JurorNotOnPanel();

  event JurorRegistered(address indexed juror);
  event JurorStaked(address indexed juror, uint256 amount);
  event JurorUnstaked(address indexed juror, uint256 amount);
  event JurorStakeLocked(uint256 indexed disputeId, address indexed juror);
  event JurorStakeUnlocked(uint256 indexed disputeId, address indexed juror);
  event DisputeOpened(uint256 indexed disputeId, uint256 indexed submissionId);
  event Ruled(uint256 indexed disputeId, uint256 indexed submissionId, bool valid);

  /// @notice Registers the caller once. Registration alone does not make a juror eligible.
  function registerJuror() external;

  /// @notice Adds msg.value (in testnet ETH) to the registered caller's stake. Must be nonzero.
  function stake() external payable;

  /// @notice Withdraws a nonzero amount to the caller, only when no panel locks remain.
  /// Registration persists after a full withdrawal, so the juror can stake again.
  function unstake(uint256 amount) external;

  /// @notice Returns an empty record for an address that has never registered.
  function getJuror(address juror) external view returns (Juror memory);

  /// @notice Number of registered jurors, including those whose current stake is zero.
  function getJurorCount() external view returns (uint256);

  /// @notice Registered juror at a zero-based index; reverts if the index is out of bounds.
  function getJurorAt(uint256 index) external view returns (address);

  /// @notice Whether the dispute currently holds a lock on this juror's stake.
  function isJurorStakeLocked(uint256 disputeId, address juror) external view returns (bool);

  /// @notice Commits one immutable, nonzero vote before the commit deadline. Selected jurors only.
  /// Hash: keccak256(abi.encode(chainId, arbitrationAddress, disputeId, juror, valid, salt)).
  function commitVote(uint256 disputeId, bytes32 commitment) external;

  /// @notice Reveals after the commit deadline and before the reveal deadline.
  function revealVote(uint256 disputeId, bool valid, bytes32 salt) external;

  /// @notice Deadlines and raw reveal counts, not a ruling. Reverts for an unstarted round.
  function getVoting(uint256 disputeId) external view returns (Voting memory);

  /// @notice Commitment and reveal record. Reverts for an unstarted round.
  function getVote(uint256 disputeId, address juror) external view returns (Vote memory);

  /// @notice Opens a dispute. Only the submissions contract. msg.value must equal
  /// rejectionBond + disputeBond; arbitration returns the winner's bond and pays the jurors.
  function openDispute(
    uint256 submissionId,
    address company,
    address whitehat,
    uint256 rejectionBond,
    uint256 disputeBond
  ) external payable returns (uint256 disputeId);
}
