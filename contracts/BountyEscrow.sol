// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IBountyEscrow} from "./interfaces/IBountyEscrow.sol";
import {Linked} from "./shared/Linked.sol";

contract BountyEscrow is IBountyEscrow, Linked {
  struct WithdrawalRequest {
    bool requested;
    uint256 availableAt;
  }

  error InvalidReward();
  error RewardMismatch();
  error InvalidPeriod();
  error InvalidBondAmount();
  error InvalidVersionHashes();
  error UnknownBounty();
  error BountyNotOpen();
  error NotCompany();
  error NoPendingSubmissions();
  error PendingSubmissions();
  error WithdrawalNotRequested();
  error WithdrawalAlreadyRequested();
  error NoticePeriodNotElapsed();
  error TransferFailed();
  error NoRewardToClaim();
  error RewardTransferFailed();
  mapping(address => uint256) public claimableRewards;

  // 1-based so bountyId == 0 always maps to an empty Bounty record.
  uint256 private nextBountyId = 1;
  mapping(uint256 => Bounty) private bounties;
  mapping(uint256 => uint256) private escrowedRewards;
  mapping(uint256 => uint256) private pendingCounts;
  mapping(uint256 => WithdrawalRequest) private withdrawalRequests;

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
    escrowedRewards[bountyId] = params.reward;

    emit BountyCreated(bountyId, msg.sender);
  }

  function requestWithdrawal(uint256 bountyId) external {
    Bounty storage bounty = bounties[bountyId];
    require(bounty.open, BountyNotOpen());
    require(msg.sender == bounty.company, NotCompany());

    WithdrawalRequest storage request = withdrawalRequests[bountyId];
    require(!request.requested, WithdrawalAlreadyRequested());

    uint256 availableAt = block.timestamp + bounty.params.noticePeriod;
    request.requested = true;
    request.availableAt = availableAt;

    emit WithdrawalRequested(bountyId, availableAt);
  }

  function withdraw(uint256 bountyId) external {
    Bounty storage bounty = bounties[bountyId];
    require(bounty.open, BountyNotOpen());
    require(msg.sender == bounty.company, NotCompany());

    WithdrawalRequest storage request = withdrawalRequests[bountyId];
    require(request.requested, WithdrawalNotRequested());
    require(block.timestamp >= request.availableAt, NoticePeriodNotElapsed());
    require(pendingCounts[bountyId] == 0, PendingSubmissions());

    // Update state before transferring ETH so reentrant calls see the closed bounty and zero balance.
    uint256 reward = escrowedRewards[bountyId];
    escrowedRewards[bountyId] = 0;
    bounty.open = false;

    (bool sent, ) = payable(bounty.company).call{value: reward}("");
    require(sent, TransferFailed());

    emit BountyClosed(bountyId);
  }

  function getBounty(uint256 bountyId) external view returns (Bounty memory) {
    return bounties[bountyId];
  }

  function pendingCount(uint256 bountyId) external view returns (uint256) {
    return pendingCounts[bountyId];
  }

  function registerPending(uint256 bountyId) external onlySubmissions {
    require(bounties[bountyId].open, BountyNotOpen());
    pendingCounts[bountyId] += 1;
    delete withdrawalRequests[bountyId];
  }

  function clearPending(uint256 bountyId) external onlySubmissions {
    require(bounties[bountyId].company != address(0), UnknownBounty());
    require(pendingCounts[bountyId] != 0, NoPendingSubmissions());
    pendingCounts[bountyId] -= 1;
  }

  function payout(uint256 bountyId, address whitehat) external onlySubmissions {
    Bounty storage bounty = bounties[bountyId];
    require(bounty.open, BountyNotOpen());
    require(whitehat != address(0), ZeroAddress());

    uint256 reward = escrowedRewards[bountyId];
    escrowedRewards[bountyId] = 0;
    bounty.open = false;
    delete withdrawalRequests[bountyId];
    claimableRewards[whitehat] += reward;
    emit RewardPaid(bountyId, whitehat, reward);
    emit BountyClosed(bountyId);
  }

  /// @notice Pull payment keeps rejecting recipients from blocking ruling delivery.
  function claimReward() external {
    uint256 amount = claimableRewards[msg.sender];
    require(amount != 0, NoRewardToClaim());
    delete claimableRewards[msg.sender];
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, RewardTransferFailed());
  }
}
