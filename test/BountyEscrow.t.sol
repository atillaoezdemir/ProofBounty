// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {BountyEscrow} from "../contracts/BountyEscrow.sol";
import {IBountyEscrow} from "../contracts/interfaces/IBountyEscrow.sol";
import {Linked} from "../contracts/shared/Linked.sol";
import {Test} from "forge-std/Test.sol";

/// @dev Exercises company withdrawals to contracts, including rejecting and reentrant recipients.
contract CompanyReceiver {
  BountyEscrow private immutable escrow;
  bool public rejectPayment;
  bool public reenterWithdraw;
  bool public reentrySucceeded;
  uint256 public reentryBountyId;
  bool public openDuringCallback;

  constructor(BountyEscrow escrow_) {
    escrow = escrow_;
  }

  function createBounty(IBountyEscrow.BountyParams calldata params) external payable returns (uint256) {
    return escrow.createBounty{value: msg.value}(params);
  }

  function requestWithdrawal(uint256 bountyId) external {
    escrow.requestWithdrawal(bountyId);
  }

  function withdraw(uint256 bountyId) external {
    escrow.withdraw(bountyId);
  }

  function setPaymentBehavior(bool rejectPayment_, bool reenterWithdraw_, uint256 bountyId_) external {
    rejectPayment = rejectPayment_;
    reenterWithdraw = reenterWithdraw_;
    reentryBountyId = bountyId_;
  }

  receive() external payable {
    require(!rejectPayment, "Payment rejected");
    openDuringCallback = escrow.getBounty(reentryBountyId).open;
    if (reenterWithdraw) {
      reenterWithdraw = false;
      try escrow.withdraw(reentryBountyId) {
        reentrySucceeded = true;
      } catch {}
    }
  }
}

/// @dev Acts as both Submissions caller and whitehat recipient to test reentrancy inside payout().
contract ReentrantPayoutTarget {
  BountyEscrow private immutable escrow;
  bool public rejectPayment;
  bool public reenterPayout;
  bool public reentrySucceeded;
  uint256 public reentryBountyId;
  bool public openDuringCallback;

  constructor(BountyEscrow escrow_) {
    escrow = escrow_;
  }

  function setPaymentBehavior(bool rejectPayment_, bool reenterPayout_, uint256 bountyId_) external {
    rejectPayment = rejectPayment_;
    reenterPayout = reenterPayout_;
    reentryBountyId = bountyId_;
  }

  function triggerPayout(uint256 bountyId) external {
    escrow.payout(bountyId, address(this));
  }

  function claimReward() external { escrow.claimReward(); }

  receive() external payable {
    require(!rejectPayment, "Payment rejected");
    openDuringCallback = escrow.getBounty(reentryBountyId).open;
    if (reenterPayout) {
      reenterPayout = false;
      try escrow.payout(reentryBountyId, address(this)) {
        reentrySucceeded = true;
      } catch {}
    }
  }
}

contract BountyEscrowTest is Test {
  BountyEscrow private escrow;
  address private constant COMPANY = address(0xC011);
  address private constant OTHER_COMPANY = address(0xC022);
  address private constant WHITEHAT = address(0xA11CE);
  address private constant SUBMISSIONS = address(0x50B);

  function setUp() public {
    escrow = new BountyEscrow();
    escrow.linkSubmissions(SUBMISSIONS);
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

  function test_PendingCountTracksRegistrationsAndClears() public {
    assertEq(escrow.pendingCount(0), 0);
    assertEq(escrow.pendingCount(999), 0);

    uint256 bountyId = _createBounty(COMPANY, 5 ether);
    assertEq(escrow.pendingCount(bountyId), 0);

    vm.startPrank(SUBMISSIONS);
    escrow.registerPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 1);

    escrow.registerPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 2);

    escrow.clearPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 1);

    escrow.clearPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 0);
    vm.stopPrank();
  }

  function test_RegisterPendingRevertsForUnauthorizedOrClosedOrUnknownBounty() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.prank(OTHER_COMPANY);
    vm.expectRevert(Linked.NotSubmissions.selector);
    escrow.registerPending(bountyId);

    vm.startPrank(SUBMISSIONS);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.registerPending(999);

    escrow.payout(bountyId, WHITEHAT);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.registerPending(bountyId);
    vm.stopPrank();
  }

  function test_ClearPendingRevertsForUnauthorizedUnknownOrZeroCount() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.prank(OTHER_COMPANY);
    vm.expectRevert(Linked.NotSubmissions.selector);
    escrow.clearPending(bountyId);

    vm.startPrank(SUBMISSIONS);
    vm.expectRevert(BountyEscrow.UnknownBounty.selector);
    escrow.clearPending(999);

    vm.expectRevert(BountyEscrow.NoPendingSubmissions.selector);
    escrow.clearPending(bountyId);
    vm.stopPrank();
  }

  function test_ClearPendingSucceedsAfterPayoutClosesBounty() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.startPrank(SUBMISSIONS);
    escrow.registerPending(bountyId);
    escrow.registerPending(bountyId);
    escrow.registerPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 3);

    // Mirrors Submissions._pay: clearPending for the paid head, then payout closes the bounty.
    escrow.clearPending(bountyId);
    escrow.payout(bountyId, WHITEHAT);
    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(escrow.pendingCount(bountyId), 2);

    // Remaining queued Submitted submissions call finalize -> _close -> clearPending after payout.
    escrow.clearPending(bountyId);
    escrow.clearPending(bountyId);
    assertEq(escrow.pendingCount(bountyId), 0);

    vm.expectRevert(BountyEscrow.NoPendingSubmissions.selector);
    escrow.clearPending(bountyId);
    vm.stopPrank();
  }

  function test_RequestWithdrawalAndWithdrawHappyPath() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(bountyId);
    uint256 expectedAvailableAt = block.timestamp + bounty.params.noticePeriod;

    vm.expectEmit(true, false, false, true, address(escrow));
    emit IBountyEscrow.WithdrawalRequested(bountyId, expectedAvailableAt);
    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);

    vm.warp(expectedAvailableAt);

    vm.expectEmit(true, false, false, true, address(escrow));
    emit IBountyEscrow.BountyClosed(bountyId);
    vm.prank(COMPANY);
    escrow.withdraw(bountyId);

    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(address(escrow).balance, 0);
    assertEq(COMPANY.balance, 100 ether);
  }

  function test_RequestWithdrawalAllowedWithPendingAndWithdrawAfterCleared() public {
    uint256 bountyId = _createBounty(COMPANY, 4 ether);
    uint64 noticePeriod = escrow.getBounty(bountyId).params.noticePeriod;

    vm.prank(SUBMISSIONS);
    escrow.registerPending(bountyId);

    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);

    vm.warp(block.timestamp + noticePeriod);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.PendingSubmissions.selector);
    escrow.withdraw(bountyId);

    vm.prank(SUBMISSIONS);
    escrow.clearPending(bountyId);

    vm.prank(COMPANY);
    escrow.withdraw(bountyId);

    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(COMPANY.balance, 100 ether);
  }

  function test_RequestWithdrawalRevertConditions() public {
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.requestWithdrawal(999);

    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.prank(OTHER_COMPANY);
    vm.expectRevert(BountyEscrow.NotCompany.selector);
    escrow.requestWithdrawal(bountyId);

    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.WithdrawalAlreadyRequested.selector);
    escrow.requestWithdrawal(bountyId);

    vm.warp(block.timestamp + escrow.getBounty(bountyId).params.noticePeriod);
    vm.prank(COMPANY);
    escrow.withdraw(bountyId);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.requestWithdrawal(bountyId);
  }

  function test_WithdrawRevertConditions() public {
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.withdraw(999);

    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.prank(OTHER_COMPANY);
    vm.expectRevert(BountyEscrow.NotCompany.selector);
    escrow.withdraw(bountyId);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.WithdrawalNotRequested.selector);
    escrow.withdraw(bountyId);

    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);

    uint256 availableAt = block.timestamp + escrow.getBounty(bountyId).params.noticePeriod;
    vm.warp(availableAt - 1);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.NoticePeriodNotElapsed.selector);
    escrow.withdraw(bountyId);

    vm.prank(SUBMISSIONS);
    escrow.registerPending(bountyId);

    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);
    vm.warp(block.timestamp + escrow.getBounty(bountyId).params.noticePeriod);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.PendingSubmissions.selector);
    escrow.withdraw(bountyId);

    vm.prank(SUBMISSIONS);
    escrow.clearPending(bountyId);

    vm.prank(COMPANY);
    escrow.withdraw(bountyId);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.withdraw(bountyId);
  }

  function test_WithdrawRevertsOnFailedTransferAndLeavesBountyOpen() public {
    CompanyReceiver companyContract = new CompanyReceiver(escrow);

    uint256 bountyId = companyContract.createBounty{value: 5 ether}(_defaultParams(5 ether));
    companyContract.requestWithdrawal(bountyId);
    vm.warp(block.timestamp + escrow.getBounty(bountyId).params.noticePeriod);

    companyContract.setPaymentBehavior(true, false, bountyId);
    vm.expectRevert(BountyEscrow.TransferFailed.selector);
    companyContract.withdraw(bountyId);

    assertTrue(escrow.getBounty(bountyId).open);
    assertEq(address(escrow).balance, 5 ether);
    assertEq(address(companyContract).balance, 0);

    companyContract.setPaymentBehavior(false, false, bountyId);
    companyContract.withdraw(bountyId);
    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(address(escrow).balance, 0);
    assertEq(address(companyContract).balance, 5 ether);
  }

  function test_PayoutHappyPathAndRevertConditions() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);

    vm.prank(OTHER_COMPANY);
    vm.expectRevert(Linked.NotSubmissions.selector);
    escrow.payout(bountyId, WHITEHAT);

    vm.startPrank(SUBMISSIONS);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.payout(999, WHITEHAT);

    vm.expectRevert(Linked.ZeroAddress.selector);
    escrow.payout(bountyId, address(0));

    vm.expectEmit(true, true, false, true, address(escrow));
    emit IBountyEscrow.RewardPaid(bountyId, WHITEHAT, 5 ether);
    vm.expectEmit(true, false, false, true, address(escrow));
    emit IBountyEscrow.BountyClosed(bountyId);
    escrow.payout(bountyId, WHITEHAT);

    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(escrow.claimableRewards(WHITEHAT), 5 ether);
    vm.stopPrank();
    vm.prank(WHITEHAT);
    escrow.claimReward();
    vm.startPrank(SUBMISSIONS);
    assertEq(WHITEHAT.balance, 5 ether);
    assertEq(address(escrow).balance, 0);

    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.payout(bountyId, WHITEHAT);
    vm.stopPrank();

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.requestWithdrawal(bountyId);
  }

  function test_WithdrawRevertsAfterPayout() public {
    uint256 bountyId = _createBounty(COMPANY, 5 ether);
    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);
    vm.warp(block.timestamp + escrow.getBounty(bountyId).params.noticePeriod);

    vm.prank(SUBMISSIONS);
    escrow.payout(bountyId, WHITEHAT);

    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.BountyNotOpen.selector);
    escrow.withdraw(bountyId);
  }

  function test_RejectingRecipientDoesNotBlockPayoutAndCanRetryClaim() public {
    ReentrantPayoutTarget recipient = new ReentrantPayoutTarget(escrow);
    uint256 bountyId = _createBounty(COMPANY, 5 ether);
    recipient.setPaymentBehavior(true, false, bountyId);
    vm.prank(SUBMISSIONS);
    escrow.payout(bountyId, address(recipient));
    assertFalse(escrow.getBounty(bountyId).open);
    vm.expectRevert(BountyEscrow.RewardTransferFailed.selector);
    recipient.claimReward();
    assertEq(escrow.claimableRewards(address(recipient)), 5 ether);
    recipient.setPaymentBehavior(false, false, bountyId);
    recipient.claimReward();
    assertEq(escrow.claimableRewards(address(recipient)), 0);
    assertEq(address(recipient).balance, 5 ether);
    vm.expectRevert(BountyEscrow.NoRewardToClaim.selector);
    recipient.claimReward();
  }

  function test_WithdrawRejectsReentrancyAndProtectsOtherBounties() public {
    CompanyReceiver attacker = new CompanyReceiver(escrow);

    uint256 targetBountyId = attacker.createBounty{value: 5 ether}(_defaultParams(5 ether));
    uint256 otherBountyId = _createBounty(OTHER_COMPANY, 7 ether);

    attacker.requestWithdrawal(targetBountyId);
    vm.warp(block.timestamp + escrow.getBounty(targetBountyId).params.noticePeriod);

    attacker.setPaymentBehavior(false, true, targetBountyId);
    attacker.withdraw(targetBountyId);

    assertFalse(attacker.openDuringCallback());
    assertFalse(attacker.reentrySucceeded());
    assertFalse(escrow.getBounty(targetBountyId).open);
    assertTrue(escrow.getBounty(otherBountyId).open);
    assertEq(address(attacker).balance, 5 ether);
    assertEq(address(escrow).balance, 7 ether);
  }

  function test_PayoutRejectsReentrancyAndProtectsOtherBounties() public {
    BountyEscrow dedicatedEscrow = new BountyEscrow();
    ReentrantPayoutTarget reentrantSubmissions = new ReentrantPayoutTarget(dedicatedEscrow);
    dedicatedEscrow.linkSubmissions(address(reentrantSubmissions));

    vm.prank(COMPANY);
    uint256 targetBountyId = dedicatedEscrow.createBounty{value: 5 ether}(_defaultParams(5 ether));
    vm.prank(OTHER_COMPANY);
    uint256 otherBountyId = dedicatedEscrow.createBounty{value: 7 ether}(_defaultParams(7 ether));

    reentrantSubmissions.setPaymentBehavior(false, true, targetBountyId);
    reentrantSubmissions.triggerPayout(targetBountyId);
    reentrantSubmissions.claimReward();

    assertFalse(reentrantSubmissions.openDuringCallback());
    assertFalse(reentrantSubmissions.reentrySucceeded());
    assertFalse(dedicatedEscrow.getBounty(targetBountyId).open);
    assertTrue(dedicatedEscrow.getBounty(otherBountyId).open);
    assertEq(address(reentrantSubmissions).balance, 5 ether);
    assertEq(address(dedicatedEscrow).balance, 7 ether);
  }

  function testFuzz_WithdrawalNoticePeriodAndPayout(
    uint96 reward,
    uint64 noticePeriod,
    uint32 extraDelay
  ) public {
    uint256 boundedReward = bound(uint256(reward), 1, 100 ether);
    uint64 boundedNotice = uint64(bound(uint256(noticePeriod), 1, 365 days));
    uint256 boundedExtra = bound(uint256(extraDelay), 0, 30 days);

    IBountyEscrow.BountyParams memory params = _defaultParams(boundedReward);
    params.noticePeriod = boundedNotice;

    vm.prank(COMPANY);
    uint256 bountyId = escrow.createBounty{value: boundedReward}(params);

    uint256 companyBefore = COMPANY.balance;

    vm.prank(COMPANY);
    escrow.requestWithdrawal(bountyId);
    uint256 availableAt = block.timestamp + boundedNotice;

    vm.warp(availableAt - 1);
    vm.prank(COMPANY);
    vm.expectRevert(BountyEscrow.NoticePeriodNotElapsed.selector);
    escrow.withdraw(bountyId);

    vm.warp(availableAt + boundedExtra);
    vm.prank(COMPANY);
    escrow.withdraw(bountyId);

    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(COMPANY.balance, companyBefore + boundedReward);
    assertEq(address(escrow).balance, 0);
  }

  function testFuzz_PendingClearAfterPayoutAndRewardTransfer(
    uint96 reward,
    uint8 queuedCount
  ) public {
    uint256 boundedReward = bound(uint256(reward), 1, 100 ether);
    uint256 count = bound(uint256(queuedCount), 1, 10);

    uint256 bountyId = _createBounty(COMPANY, boundedReward);

    vm.startPrank(SUBMISSIONS);
    for (uint256 i = 0; i < count; i++) {
      escrow.registerPending(bountyId);
    }
    assertEq(escrow.pendingCount(bountyId), count);

    escrow.clearPending(bountyId);
    escrow.payout(bountyId, WHITEHAT);
    assertFalse(escrow.getBounty(bountyId).open);
    assertEq(escrow.claimableRewards(WHITEHAT), boundedReward);
    assertEq(escrow.pendingCount(bountyId), count - 1);

    for (uint256 i = 0; i < count - 1; i++) {
      escrow.clearPending(bountyId);
    }
    assertEq(escrow.pendingCount(bountyId), 0);
    vm.stopPrank();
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

  function _createBounty(address company, uint256 reward) private returns (uint256) {
    vm.prank(company);
    return escrow.createBounty{value: reward}(_defaultParams(reward));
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
