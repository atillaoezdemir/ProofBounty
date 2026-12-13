// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IBountyEscrow} from "./interfaces/IBountyEscrow.sol";
import {Linked} from "./shared/Linked.sol";

contract BountyEscrow is IBountyEscrow, Linked {
  error InvalidReward();
  error RewardMismatch();
  error InvalidPeriod();
  error InvalidBondAmount();
  error InvalidVersionHashes();

  // 1-based so bountyId == 0 always maps to an empty Bounty record.
  uint256 private nextBountyId = 1;
  mapping(uint256 => Bounty) private bounties;
  mapping(uint256 => uint256) private pending;
  mapping(uint256 => uint256) public withdrawalAvailableAt;
  mapping(address => uint256) public claimableRewards;

  error NotCompany();
  error BountyNotOpen();
  error PendingSubmissions();
  error NoticeNotExpired();
  error NoPendingSubmission();
  error NoRewardToClaim();
  error RewardTransferFailed();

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

  function requestWithdrawal(uint256 bountyId) external {
    Bounty storage bounty = bounties[bountyId];
    require(msg.sender == bounty.company, NotCompany());
    require(bounty.open, BountyNotOpen());
    require(pending[bountyId] == 0, PendingSubmissions());
    uint256 availableAt = block.timestamp + bounty.params.noticePeriod;
    withdrawalAvailableAt[bountyId] = availableAt;
    emit WithdrawalRequested(bountyId, availableAt);
  }

  function withdraw(uint256 bountyId) external {
    Bounty storage bounty = bounties[bountyId];
    require(msg.sender == bounty.company, NotCompany());
    require(bounty.open, BountyNotOpen());
    require(pending[bountyId] == 0, PendingSubmissions());
    uint256 availableAt = withdrawalAvailableAt[bountyId];
    require(availableAt != 0 && block.timestamp >= availableAt, NoticeNotExpired());
    bounty.open = false;
    delete withdrawalAvailableAt[bountyId];
    claimableRewards[msg.sender] += bounty.params.reward;
    emit BountyClosed(bountyId);
  }

  function getBounty(uint256 bountyId) external view returns (Bounty memory) {
    return bounties[bountyId];
  }

  function pendingCount(uint256 bountyId) external view returns (uint256) {
    return pending[bountyId];
  }

  function registerPending(uint256 bountyId) external onlySubmissions {
    require(bounties[bountyId].open, BountyNotOpen());
    pending[bountyId]++;
    delete withdrawalAvailableAt[bountyId];
  }

  function clearPending(uint256 bountyId) external onlySubmissions {
    require(pending[bountyId] != 0, NoPendingSubmission());
    pending[bountyId]--;
  }

  function payout(uint256 bountyId, address whitehat) external onlySubmissions {
    Bounty storage bounty = bounties[bountyId];
    require(bounty.open, BountyNotOpen());
    require(whitehat != address(0), ZeroAddress());
    bounty.open = false;
    delete withdrawalAvailableAt[bountyId];
    claimableRewards[whitehat] += bounty.params.reward;
    emit RewardPaid(bountyId, whitehat, bounty.params.reward);
    emit BountyClosed(bountyId);
  }

  /// @notice Pull payment: a recipient cannot block ruling delivery by rejecting ETH.
  function claimReward() external {
    uint256 amount = claimableRewards[msg.sender];
    require(amount != 0, NoRewardToClaim());
    delete claimableRewards[msg.sender];
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, RewardTransferFailed());
  }
}
