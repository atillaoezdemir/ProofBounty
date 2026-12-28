// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

/// @notice Submission lifecycle: commit, reveal, decision, dispute.
interface ISubmissions {
  enum Status {
    None,
    Submitted,
    Revealed,
    Accepted,
    Rejected,
    Disputed,
    Paid,
    Closed
  }

  struct Submission {
    uint256 bountyId;
    address whitehat;
    Status status;
    uint64 deadline; // end of the period that the current status is waiting on
    bytes32 commitment; // Commitments.report
    bytes32 reasonHash; // set on reject
    bytes32 conversationHash; // latest anchored message hash
  }

  event BountyAccepted(uint256 indexed bountyId, address indexed whitehat, uint256 bond);
  event AcceptanceBondReclaimed(uint256 indexed bountyId, address indexed whitehat, uint256 bond);
  event Committed(
    uint256 indexed submissionId,
    uint256 indexed bountyId,
    address indexed whitehat,
    bytes32 commitment
  );
  event RevealWindowOpened(uint256 indexed submissionId, uint64 deadline);
  event Revealed(uint256 indexed submissionId, bytes32 conversationHash, bytes32 ciphertextHash);
  event Accepted(uint256 indexed submissionId);
  event Rejected(uint256 indexed submissionId, bytes32 reasonHash, bytes32 conversationHash);
  event Disputed(uint256 indexed submissionId, uint256 indexed disputeId, bytes32 conversationHash);
  event CompanyTimedOut(uint256 indexed submissionId, uint256 indexed disputeId);
  event Finalized(uint256 indexed submissionId, Status status);

  // Whitehat

  /// @notice Accepts a bounty task by locking 1% of the reward as the submission bond.
  /// Emits BountyAccepted so the dApp can send the initial message to the company.
  function acceptBounty(uint256 bountyId) external payable;

  /// @notice Reclaims an unused acceptance bond once the bounty is closed or has a valid reward candidate.
  function reclaimAcceptanceBond(uint256 bountyId) external;

  function acceptedBondOf(uint256 bountyId, address whitehat) external view returns (uint256);

  /// @notice Commits a report using the bond locked via acceptBounty.
  function commit(
    uint256 bountyId,
    bytes32 commitment
  ) external returns (uint256 submissionId);

  /// @notice Starts the head report's decision window using a signed ciphertext delivery receipt.
  function markRevealed(
    uint256 submissionId,
    bytes32 conversationHash,
    bytes32 ciphertextHash,
    bytes calldata receiptSignature
  ) external;

  /// @notice Disputes a rejection within the appeal period. msg.value must equal the dispute bond.
  function dispute(uint256 submissionId, bytes32 conversationHash) external payable;

  // Company

  /// @notice Records acceptance. Payment waits for all earlier claims to be resolved.
  function accept(uint256 submissionId) external;

  /// @notice Rejects with a reason and immediately lets the next Whitehat reveal.
  /// The rejected Whitehat keeps their appeal window. msg.value must equal the rejection bond.
  function reject(
    uint256 submissionId,
    bytes32 reasonHash,
    bytes32 conversationHash
  ) external payable;

  // Anyone

  /// @notice Finalizes an expired stage by ID or returns an unused report's bond after payout.
  function finalize(uint256 submissionId) external;

  /// @notice An unactivated queued submission has a deadline of zero.
  function getSubmission(uint256 submissionId) external view returns (Submission memory);

  /// @notice The current review turn, or zero. Earlier appeals may still be pending.
  function queueHead(uint256 bountyId) external view returns (uint256);

  /// @notice Withdraws the caller's credited submission and rejection bonds.
  function claimBonds() external;

  // Arbitration

  /// @notice Applies a FINAL substantive ruling. Only the arbitration contract.
  /// Administrative no-ruling closure uses the separate IArbitrationAbortReceiver extension.
  function onRuling(uint256 submissionId, bool valid) external;
}
