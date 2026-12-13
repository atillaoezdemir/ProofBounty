// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IBountyEscrow} from "./interfaces/IBountyEscrow.sol";
import {Linked} from "./shared/Linked.sol";
import {NotImplemented} from "./shared/NotImplemented.sol";

contract BountyEscrow is IBountyEscrow, Linked {
  error InvalidReward();
  error RewardMismatch();
  error InvalidPeriod();
  error InvalidBondAmount();
  error InvalidVersionHashes();

  // 1-based so bountyId == 0 always maps to an empty Bounty record.
  uint256 private nextBountyId = 1;
  mapping(uint256 => Bounty) private bounties;

  function createBounty(BountyParams calldata params) external payable returns (uint256 bountyId) {
    require(params.reward != 0, InvalidReward());
    require(msg.value == params.reward, RewardMismatch());
    require(
      params.revealPeriod != 0 &&
        params.decisionPeriod != 0 &&
        params.appealPeriod != 0 &&
        params.noticePeriod != 0,
      InvalidPeriod()
    );
    require(
      params.submissionBond != 0 && params.rejectionBond != 0 && params.disputeBond != 0,
      InvalidBondAmount()
    );
    require(params.versionHashes.length != 0, InvalidVersionHashes());

    bountyId = nextBountyId++;
    bounties[bountyId] = Bounty({company: msg.sender, open: true, params: params});

    emit BountyCreated(bountyId, msg.sender);
  }

  function requestWithdrawal(uint256) external {
    revert NotImplemented();
  }

  function withdraw(uint256) external {
    revert NotImplemented();
  }

  function getBounty(uint256 bountyId) external view returns (Bounty memory) {
    return bounties[bountyId];
  }

  function pendingCount(uint256) external view returns (uint256) {
    revert NotImplemented();
  }

  function registerPending(uint256) external onlySubmissions {
    revert NotImplemented();
  }

  function clearPending(uint256) external onlySubmissions {
    revert NotImplemented();
  }

  function payout(uint256, address) external onlySubmissions {
    revert NotImplemented();
  }
}
