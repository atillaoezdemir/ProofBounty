// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {BountyEscrow} from "../contracts/BountyEscrow.sol";
import {IBountyEscrow} from "../contracts/interfaces/IBountyEscrow.sol";
import {NotImplemented} from "../contracts/shared/NotImplemented.sol";
import {Test} from "forge-std/Test.sol";

contract BountyEscrowTest is Test {
  BountyEscrow private escrow;
  address private constant COMPANY = address(0xC011);
  address private constant OTHER_COMPANY = address(0xC022);

  function setUp() public {
    escrow = new BountyEscrow();
    vm.deal(COMPANY, 100 ether);
    vm.deal(OTHER_COMPANY, 100 ether);
  }

  function test_UnknownBountyReturnsEmptyRecord() public view {
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(0);
    assertEq(bounty.company, address(0));
    assertFalse(bounty.open);
    assertEq(bounty.params.reward, 0);
    assertEq(bounty.params.scopeHash, bytes32(0));
    assertEq(bounty.params.versionHashes.length, 0);
    assertEq(bounty.params.knownIssuesHash, bytes32(0));
    assertEq(bounty.params.submissionBond, 0);
    assertEq(bounty.params.rejectionBond, 0);
    assertEq(bounty.params.disputeBond, 0);
    assertEq(bounty.params.revealPeriod, 0);
    assertEq(bounty.params.decisionPeriod, 0);
    assertEq(bounty.params.appealPeriod, 0);
    assertEq(bounty.params.noticePeriod, 0);

    IBountyEscrow.Bounty memory missing = escrow.getBounty(999);
    assertEq(missing.company, address(0));
    assertFalse(missing.open);
  }

  function test_CreateBountyStoresParamsLocksETHAndEmitsEvent() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(5 ether);

    vm.expectEmit(true, true, false, true, address(escrow));
    emit IBountyEscrow.BountyCreated(1, COMPANY);

    vm.prank(COMPANY);
    uint256 bountyId = escrow.createBounty{value: params.reward}(params);

    assertEq(bountyId, 1);
    assertEq(address(escrow).balance, 5 ether);
    assertEq(COMPANY.balance, 95 ether);

    IBountyEscrow.Bounty memory stored = escrow.getBounty(bountyId);
    assertEq(stored.company, COMPANY);
    assertTrue(stored.open);
    assertEq(stored.params.reward, params.reward);
    assertEq(stored.params.scopeHash, params.scopeHash);
    assertEq(stored.params.versionHashes.length, 2);
    assertEq(stored.params.versionHashes[0], params.versionHashes[0]);
    assertEq(stored.params.versionHashes[1], params.versionHashes[1]);
    assertEq(stored.params.knownIssuesHash, params.knownIssuesHash);
    assertEq(stored.params.submissionBond, params.submissionBond);
    assertEq(stored.params.rejectionBond, params.rejectionBond);
    assertEq(stored.params.disputeBond, params.disputeBond);
    assertEq(stored.params.revealPeriod, params.revealPeriod);
    assertEq(stored.params.decisionPeriod, params.decisionPeriod);
    assertEq(stored.params.appealPeriod, params.appealPeriod);
    assertEq(stored.params.noticePeriod, params.noticePeriod);
  }

  function test_CreateMultipleBountiesIncrementsIdsAndAccumulatesEscrow() public {
    IBountyEscrow.BountyParams memory params1 = _defaultParams(3 ether);
    IBountyEscrow.BountyParams memory params2 = _defaultParams(7 ether);

    vm.prank(COMPANY);
    uint256 id1 = escrow.createBounty{value: 3 ether}(params1);

    vm.prank(OTHER_COMPANY);
    uint256 id2 = escrow.createBounty{value: 7 ether}(params2);

    assertEq(id1, 1);
    assertEq(id2, 2);
    assertEq(address(escrow).balance, 10 ether);
    assertEq(escrow.getBounty(id1).company, COMPANY);
    assertEq(escrow.getBounty(id1).params.reward, 3 ether);
    assertEq(escrow.getBounty(id2).company, OTHER_COMPANY);
    assertEq(escrow.getBounty(id2).params.reward, 7 ether);
  }

  function test_CreateBountyRevertsOnZeroReward() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(0);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidReward.selector);
    escrow.createBounty(params);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidReward.selector);
    escrow.createBounty{value: 1 ether}(params);

    assertEq(address(escrow).balance, 0);
  }

  function test_CreateBountyRevertsOnRewardMismatch() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(5 ether);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.RewardMismatch.selector);
    escrow.createBounty{value: 4 ether}(params);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.RewardMismatch.selector);
    escrow.createBounty{value: 6 ether}(params);

    assertEq(address(escrow).balance, 0);
    assertEq(COMPANY.balance, 100 ether);
  }

  function test_CreateBountyRevertsOnZeroPeriods() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(1 ether);
    params.revealPeriod = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidPeriod.selector);
    escrow.createBounty{value: 1 ether}(params);

    params = _defaultParams(1 ether);
    params.decisionPeriod = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidPeriod.selector);
    escrow.createBounty{value: 1 ether}(params);

    params = _defaultParams(1 ether);
    params.appealPeriod = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidPeriod.selector);
    escrow.createBounty{value: 1 ether}(params);

    params = _defaultParams(1 ether);
    params.noticePeriod = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidPeriod.selector);
    escrow.createBounty{value: 1 ether}(params);

    assertEq(address(escrow).balance, 0);
    assertEq(COMPANY.balance, 100 ether);
    assertEq(escrow.getBounty(1).company, address(0));
  }

  function test_CreateBountyRevertsOnZeroBonds() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(1 ether);
    params.submissionBond = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidBondAmount.selector);
    escrow.createBounty{value: 1 ether}(params);

    params = _defaultParams(1 ether);
    params.rejectionBond = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidBondAmount.selector);
    escrow.createBounty{value: 1 ether}(params);

    params = _defaultParams(1 ether);
    params.disputeBond = 0;

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidBondAmount.selector);
    escrow.createBounty{value: 1 ether}(params);

    assertEq(address(escrow).balance, 0);
    assertEq(COMPANY.balance, 100 ether);
    assertEq(escrow.getBounty(1).company, address(0));
  }

  function test_CreateBountyRevertsOnEmptyVersionHashes() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(1 ether);
    params.versionHashes = new bytes32[](0);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.InvalidVersionHashes.selector);
    escrow.createBounty{value: 1 ether}(params);

    assertEq(address(escrow).balance, 0);
    assertEq(COMPANY.balance, 100 ether);
    assertEq(escrow.getBounty(1).company, address(0));
  }

  function test_PendingPayoutAndPullClaim() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(2 ether);
    vm.prank(COMPANY);
    uint256 id = escrow.createBounty{value: 2 ether}(params);
    escrow.linkSubmissions(address(this));
    escrow.registerPending(id);
    escrow.registerPending(id);
    assertEq(escrow.pendingCount(id), 2);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.PendingSubmissions.selector);
    escrow.requestWithdrawal(id);
    escrow.clearPending(id);
    escrow.payout(id, OTHER_COMPANY);
    assertEq(escrow.claimableRewards(OTHER_COMPANY), 2 ether);
    assertFalse(escrow.getBounty(id).open);
    // Later queued submissions can still close after payout.
    escrow.clearPending(id);
    assertEq(escrow.pendingCount(id), 0);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.payout(id, OTHER_COMPANY);
    vm.prank(OTHER_COMPANY);
    escrow.claimReward();
    assertEq(escrow.claimableRewards(OTHER_COMPANY), 0);
    vm.prank(OTHER_COMPANY);
    vm.expectRevert(BountyEscrow.NoRewardToClaim.selector);
    escrow.claimReward();
  }

  function test_WithdrawalRequiresNoticeAndNewSubmissionResetsIt() public {
    IBountyEscrow.BountyParams memory params = _defaultParams(2 ether);
    vm.prank(COMPANY);
    uint256 id = escrow.createBounty{value: 2 ether}(params);
    escrow.linkSubmissions(address(this));
    vm.prank(COMPANY);
    escrow.requestWithdrawal(id);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.NoticeNotExpired.selector);
    escrow.withdraw(id);
    escrow.registerPending(id);
    escrow.clearPending(id);
    vm.warp(block.timestamp + params.noticePeriod);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.NoticeNotExpired.selector);
    escrow.withdraw(id);
    vm.prank(COMPANY);
    escrow.requestWithdrawal(id);
    vm.warp(block.timestamp + params.noticePeriod);
    vm.prank(COMPANY);
    escrow.withdraw(id);
    assertEq(escrow.claimableRewards(COMPANY), 2 ether);
  }

  function testFuzz_CreateBountyLocksRewardAndStoresParams(
    uint96 reward,
    uint64 revealPeriod,
    uint64 decisionPeriod,
    uint64 appealPeriod,
    uint64 noticePeriod,
    uint96 submissionBond,
    uint96 rejectionBond,
    uint96 disputeBond,
    uint8 versionCount
  ) public {
    uint256 boundedReward = bound(uint256(reward), 1, 100 ether);
    uint256 boundedVersionCount = bound(uint256(versionCount), 1, 5);
    bytes32[] memory versionHashes = new bytes32[](boundedVersionCount);
    for (uint256 i = 0; i < boundedVersionCount; i++) {
      versionHashes[i] = keccak256(abi.encode(i));
    }

    IBountyEscrow.BountyParams memory params = _defaultParams(boundedReward);
    params.versionHashes = versionHashes;
    params.revealPeriod = uint64(bound(uint256(revealPeriod), 1, 365 days));
    params.decisionPeriod = uint64(bound(uint256(decisionPeriod), 1, 365 days));
    params.appealPeriod = uint64(bound(uint256(appealPeriod), 1, 365 days));
    params.noticePeriod = uint64(bound(uint256(noticePeriod), 1, 365 days));
    params.submissionBond = bound(uint256(submissionBond), 1, 10 ether);
    params.rejectionBond = bound(uint256(rejectionBond), 1, 10 ether);
    params.disputeBond = bound(uint256(disputeBond), 1, 10 ether);

    vm.prank(COMPANY);
    uint256 bountyId = escrow.createBounty{value: boundedReward}(params);

    IBountyEscrow.Bounty memory stored = escrow.getBounty(bountyId);
    assertEq(bountyId, 1);
    assertEq(stored.company, COMPANY);
    assertTrue(stored.open);
    assertEq(stored.params.reward, boundedReward);
    assertEq(stored.params.versionHashes.length, boundedVersionCount);
    assertEq(stored.params.revealPeriod, params.revealPeriod);
    assertEq(stored.params.decisionPeriod, params.decisionPeriod);
    assertEq(stored.params.appealPeriod, params.appealPeriod);
    assertEq(stored.params.noticePeriod, params.noticePeriod);
    assertEq(stored.params.submissionBond, params.submissionBond);
    assertEq(stored.params.rejectionBond, params.rejectionBond);
    assertEq(stored.params.disputeBond, params.disputeBond);
    assertEq(address(escrow).balance, boundedReward);
    assertEq(COMPANY.balance, 100 ether - boundedReward);
  }

  function _defaultParams(uint256 reward) private pure returns (IBountyEscrow.BountyParams memory) {
    bytes32[] memory versionHashes = new bytes32[](2);
    versionHashes[0] = keccak256("v1.0.0-api");
    versionHashes[1] = keccak256("v1.0.0-web");

    return IBountyEscrow.BountyParams({
      reward: reward,
      scopeHash: keccak256("scope"),
      versionHashes: versionHashes,
      knownIssuesHash: keccak256("known-issues"),
      submissionBond: 0.01 ether,
      rejectionBond: 0.1 ether,
      disputeBond: 0.1 ether,
      revealPeriod: 3 days,
      decisionPeriod: 14 days,
      appealPeriod: 7 days,
      noticePeriod: 7 days
    });
  }
}
