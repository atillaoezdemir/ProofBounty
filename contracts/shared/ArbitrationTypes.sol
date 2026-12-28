// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

library ArbitrationTypes {
  enum DisputeStatus { None, Active, Appealable, Final, AbortedNoRuling }
  enum Phase { None, Selecting, Evidence, Commit, Reveal, Complete, Failed }

  /// @dev Deployment inputs, not agreed economic defaults. Immutable after configuration.
  struct Policy {
    uint256 minimumStake;
    uint256 caseCollateral;
    uint256 jurorFee;
    uint256 standbyFee;
    uint256 appealBond;
    uint64 selectionPeriod;
    uint64 evidencePeriod;
    uint64 commitPeriod;
    uint64 revealPeriod;
    uint64 appealPeriod;
    uint64 suspensionPeriod;
    uint16 faultThreshold;
    uint16 losingCompensationBps;
    uint16 abortedCompensationBps;
    address penaltyRemainderRecipient;
    address forfeitedBondRecipient;
  }

  struct Dispute {
    uint256 submissionId;
    address company;
    address whitehat;
    uint256 rejectionBond;
    uint256 disputeBond;
    uint256 roundId;
    uint8 level;
    DisputeStatus status;
    bool hasRuling;
    bool valid;
    uint64 appealDeadline;
    bool accounted;
    bool delivered;
  }

  struct Round {
    uint256 disputeId;
    uint8 level;
    Phase phase;
    uint64 deadline;
    uint64 originalRevealDeadline;
    uint256 requestId;
    bool entropyReady;
    uint256 seed;
    bytes32 evidenceHash;
    address[] candidates;
    address[] selected;
    address[] seats;
    address[] standbys;
    bool replacementUsed;
    uint256 feeBudget;
    address feeSponsor;
  }

  struct LevelAccount {
    address applicant;
    uint256 penalty;
    uint256 appealBond;
  }
}
