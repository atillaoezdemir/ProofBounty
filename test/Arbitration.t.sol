// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Arbitration} from "../contracts/Arbitration.sol";
import {IArbitration} from "../contracts/interfaces/IArbitration.sol";
import {Linked} from "../contracts/shared/Linked.sol";
import {NotImplemented} from "../contracts/shared/NotImplemented.sol";
import {ArbitrationHarness} from "../contracts/test/ArbitrationHarness.sol";
import {Test} from "forge-std/Test.sol";

/// @dev Exercises withdrawals to contracts, including failing and reentrant recipients.
contract JurorReceiver {
  IArbitration private immutable arbitration;
  bool public rejectPayment;
  bool public reenter;
  bool public reentrySucceeded;
  uint256 public stakeDuringPayment;

  constructor(IArbitration arbitration_) {
    arbitration = arbitration_;
  }

  function registerAndStake() external payable {
    arbitration.registerJuror();
    arbitration.stake{value: msg.value}();
  }

  function setPaymentBehavior(bool rejectPayment_, bool reenter_) external {
    rejectPayment = rejectPayment_;
    reenter = reenter_;
  }

  function withdraw(uint256 amount) external {
    arbitration.unstake(amount);
  }

  receive() external payable {
    require(!rejectPayment, "Payment rejected");
    stakeDuringPayment = arbitration.getJuror(address(this)).stake;
    if (reenter) {
      reenter = false;
      try arbitration.unstake(msg.value) {
        reentrySucceeded = true;
      } catch {}
    }
  }
}

contract ArbitrationTest is Test {
  ArbitrationHarness private arbitration;
  address private constant ALICE = address(0xA11CE);
  address private constant BOB = address(0xB0B);

  function setUp() public {
    arbitration = new ArbitrationHarness();
    vm.deal(ALICE, 100 ether);
    vm.deal(BOB, 100 ether);
    vm.deal(address(this), 100 ether);
  }

  function test_UnknownJurorHasEmptyRecord() public view {
    IArbitration.Juror memory juror = arbitration.getJuror(ALICE);
    assertFalse(juror.registered);
    assertEq(juror.stake, 0);
    assertEq(juror.activePanels, 0);
    assertEq(arbitration.getJurorCount(), 0);
    assertFalse(arbitration.isJurorStakeLocked(1, ALICE));
  }

  function test_RegisterJurorEmitsEventAndAddsToPool() public {
    vm.expectEmit(true, false, false, true, address(arbitration));
    emit IArbitration.JurorRegistered(ALICE);
    vm.prank(ALICE);
    arbitration.registerJuror();

    IArbitration.Juror memory juror = arbitration.getJuror(ALICE);
    assertTrue(juror.registered);
    assertEq(juror.stake, 0);
    assertEq(juror.activePanels, 0);
    assertEq(arbitration.getJurorCount(), 1);
    assertEq(arbitration.getJurorAt(0), ALICE);
  }

  function test_RegistrationPreservesPoolOrder() public {
    _registerAndStake(ALICE, 1 ether);
    _registerAndStake(BOB, 2 ether);
    assertEq(arbitration.getJurorCount(), 2);
    assertEq(arbitration.getJurorAt(0), ALICE);
    assertEq(arbitration.getJurorAt(1), BOB);
  }

  function test_CannotRegisterTwiceOrResetStakeAndLocks() public {
    _registerAndStake(ALICE, 1 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.JurorAlreadyRegistered.selector);
    arbitration.registerJuror();
    assertEq(arbitration.getJurorCount(), 1);
    assertEq(arbitration.getJuror(ALICE).stake, 1 ether);
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
    assertTrue(arbitration.isJurorStakeLocked(1, ALICE));
  }

  function test_PoolIndexMustExist() public {
    vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x32));
    arbitration.getJurorAt(0);
    _registerAndStake(ALICE, 1 ether);
    vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x32));
    arbitration.getJurorAt(1);
  }

  function test_StakeEmitsEventAndAccumulatesETH() public {
    _registerAndStake(ALICE, 1 ether);
    vm.expectEmit(true, false, false, true, address(arbitration));
    emit IArbitration.JurorStaked(ALICE, 2 ether);
    vm.prank(ALICE);
    arbitration.stake{value: 2 ether}();
    assertEq(arbitration.getJuror(ALICE).stake, 3 ether);
    assertEq(address(arbitration).balance, 3 ether);
    assertEq(ALICE.balance, 97 ether);
  }

  function test_StakeRequiresRegistration() public {
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.JurorNotRegistered.selector);
    arbitration.stake{value: 1 ether}();
    assertEq(address(arbitration).balance, 0);
    assertEq(ALICE.balance, 100 ether);
  }

  function test_StakeRejectsZero() public {
    vm.startPrank(ALICE);
    arbitration.registerJuror();
    vm.expectRevert(IArbitration.InvalidStakeAmount.selector);
    arbitration.stake();
    vm.stopPrank();
    assertEq(arbitration.getJuror(ALICE).stake, 0);
  }

  function test_PartialWithdrawalEmitsEventAndPaysCaller() public {
    _registerAndStake(ALICE, 3 ether);
    vm.expectEmit(true, false, false, true, address(arbitration));
    emit IArbitration.JurorUnstaked(ALICE, 1 ether);
    vm.prank(ALICE);
    arbitration.unstake(1 ether);
    assertEq(arbitration.getJuror(ALICE).stake, 2 ether);
    assertEq(address(arbitration).balance, 2 ether);
    assertEq(ALICE.balance, 98 ether);
  }

  function test_FullWithdrawalKeepsRegistrationAndAllowsRestaking() public {
    _registerAndStake(ALICE, 3 ether);
    vm.startPrank(ALICE);
    arbitration.unstake(3 ether);
    assertTrue(arbitration.getJuror(ALICE).registered);
    assertEq(arbitration.getJuror(ALICE).stake, 0);
    assertEq(address(arbitration).balance, 0);
    assertEq(ALICE.balance, 100 ether);
    arbitration.stake{value: 1 ether}();
    vm.stopPrank();
    assertEq(arbitration.getJurorCount(), 1);
    assertEq(arbitration.getJurorAt(0), ALICE);
    assertEq(arbitration.getJuror(ALICE).stake, 1 ether);
  }

  function test_UnstakeRequiresRegistration() public {
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.JurorNotRegistered.selector);
    arbitration.unstake(1);
  }

  function test_UnstakeRejectsZero() public {
    _registerAndStake(ALICE, 1 ether);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.InvalidStakeAmount.selector);
    arbitration.unstake(0);
    assertEq(arbitration.getJuror(ALICE).stake, 1 ether);
  }

  function test_UnstakeRejectsMoreThanOwnStake() public {
    _registerAndStake(ALICE, 1 ether);
    _registerAndStake(BOB, 3 ether);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.InsufficientStake.selector);
    arbitration.unstake(1 ether + 1);
    assertEq(arbitration.getJuror(ALICE).stake, 1 ether);
    assertEq(arbitration.getJuror(BOB).stake, 3 ether);
    assertEq(address(arbitration).balance, 4 ether);
  }

  function test_ZeroStakeCannotBeWithdrawnTwice() public {
    _registerAndStake(ALICE, 1 ether);
    vm.startPrank(ALICE);
    arbitration.unstake(1 ether);
    vm.expectRevert(IArbitration.InsufficientStake.selector);
    arbitration.unstake(1);
    vm.stopPrank();
  }

  function test_OneJurorCannotWithdrawAnotherJurorsStake() public {
    _registerAndStake(ALICE, 3 ether);
    vm.startPrank(BOB);
    arbitration.registerJuror();
    vm.expectRevert(IArbitration.InsufficientStake.selector);
    arbitration.unstake(1 ether);
    vm.stopPrank();
    assertEq(arbitration.getJuror(ALICE).stake, 3 ether);
    assertEq(address(arbitration).balance, 3 ether);
  }

  function test_PanelLockEmitsEventAndBlocksPartialAndFullWithdrawal() public {
    _registerAndStake(ALICE, 3 ether);
    vm.expectEmit(true, true, false, true, address(arbitration));
    emit IArbitration.JurorStakeLocked(1, ALICE);
    arbitration.lockJurorStake(1, ALICE);
    assertTrue(arbitration.isJurorStakeLocked(1, ALICE));
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);

    vm.startPrank(ALICE);
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(1 ether);
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(3 ether);
    vm.stopPrank();
    assertEq(arbitration.getJuror(ALICE).stake, 3 ether);
    assertEq(address(arbitration).balance, 3 ether);
  }

  function test_UnlockEmitsEventAndRestoresWithdrawal() public {
    _registerAndStake(ALICE, 3 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.expectEmit(true, true, false, true, address(arbitration));
    emit IArbitration.JurorStakeUnlocked(1, ALICE);
    arbitration.unlockJurorStake(1, ALICE);
    assertFalse(arbitration.isJurorStakeLocked(1, ALICE));
    assertEq(arbitration.getJuror(ALICE).activePanels, 0);
    vm.prank(ALICE);
    arbitration.unstake(3 ether);
    assertEq(ALICE.balance, 100 ether);
  }

  function test_EveryPanelMustReleaseItsLock() public {
    _registerAndStake(ALICE, 3 ether);
    arbitration.lockJurorStake(1, ALICE);
    arbitration.lockJurorStake(2, ALICE);
    assertEq(arbitration.getJuror(ALICE).activePanels, 2);
    arbitration.unlockJurorStake(1, ALICE);
    assertFalse(arbitration.isJurorStakeLocked(1, ALICE));
    assertTrue(arbitration.isJurorStakeLocked(2, ALICE));
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(1 ether);
    arbitration.unlockJurorStake(2, ALICE);
    vm.prank(ALICE);
    arbitration.unstake(3 ether);
    assertEq(arbitration.getJuror(ALICE).activePanels, 0);
    assertEq(address(arbitration).balance, 0);
  }

  function test_TopUpsAreAlsoLockedUntilSettlement() public {
    _registerAndStake(ALICE, 1 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.startPrank(ALICE);
    arbitration.stake{value: 2 ether}();
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(2 ether);
    vm.stopPrank();
    assertEq(arbitration.getJuror(ALICE).stake, 3 ether);
    arbitration.unlockJurorStake(1, ALICE);
    vm.prank(ALICE);
    arbitration.unstake(3 ether);
  }

  function test_OneJurorsLockDoesNotBlockAnotherJuror() public {
    _registerAndStake(ALICE, 1 ether);
    _registerAndStake(BOB, 2 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.prank(BOB);
    arbitration.unstake(2 ether);
    assertEq(arbitration.getJuror(ALICE).stake, 1 ether);
    assertTrue(arbitration.isJurorStakeLocked(1, ALICE));
    assertEq(address(arbitration).balance, 1 ether);
  }

  function test_PanelLocksAreIndependentWithinOneDispute() public {
    _registerAndStake(ALICE, 1 ether);
    _registerAndStake(BOB, 2 ether);
    arbitration.lockJurorStake(1, ALICE);
    arbitration.lockJurorStake(1, BOB);
    arbitration.unlockJurorStake(1, ALICE);
    assertEq(arbitration.getJuror(BOB).activePanels, 1);
    assertTrue(arbitration.isJurorStakeLocked(1, BOB));
    vm.prank(BOB);
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(2 ether);
  }

  function test_CannotLockUnregisteredJuror() public {
    vm.expectRevert(IArbitration.JurorNotRegistered.selector);
    arbitration.lockJurorStake(1, ALICE);
    assertEq(arbitration.getJuror(ALICE).activePanels, 0);
    assertFalse(arbitration.isJurorStakeLocked(1, ALICE));
  }

  function test_CannotLockJurorWithoutStake() public {
    vm.prank(ALICE);
    arbitration.registerJuror();
    vm.expectRevert(IArbitration.InvalidStakeAmount.selector);
    arbitration.lockJurorStake(1, ALICE);
    assertEq(arbitration.getJuror(ALICE).activePanels, 0);
  }

  function test_CannotLockJurorAfterFullWithdrawal() public {
    _registerAndStake(ALICE, 1 ether);
    vm.prank(ALICE);
    arbitration.unstake(1 ether);
    vm.expectRevert(IArbitration.InvalidStakeAmount.selector);
    arbitration.lockJurorStake(1, ALICE);
  }

  function test_CannotLockSameJurorTwiceForOneDispute() public {
    _registerAndStake(ALICE, 1 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.expectRevert(IArbitration.JurorAlreadyOnPanel.selector);
    arbitration.lockJurorStake(1, ALICE);
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
  }

  function test_CannotUnlockUnknownPanelOrJuror() public {
    _registerAndStake(ALICE, 1 ether);
    arbitration.lockJurorStake(1, ALICE);
    vm.expectRevert(IArbitration.JurorNotOnPanel.selector);
    arbitration.unlockJurorStake(2, ALICE);
    vm.expectRevert(IArbitration.JurorNotOnPanel.selector);
    arbitration.unlockJurorStake(1, BOB);
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
    assertTrue(arbitration.isJurorStakeLocked(1, ALICE));
  }

  function test_CannotUnlockTwiceAndReleaseAnotherPanelsLock() public {
    _registerAndStake(ALICE, 1 ether);
    arbitration.lockJurorStake(1, ALICE);
    arbitration.lockJurorStake(2, ALICE);
    arbitration.unlockJurorStake(1, ALICE);
    vm.expectRevert(IArbitration.JurorNotOnPanel.selector);
    arbitration.unlockJurorStake(1, ALICE);
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
    assertTrue(arbitration.isJurorStakeLocked(2, ALICE));
  }

  function test_ProductionContractDoesNotExposeLockHooks() public {
    Arbitration production = new Arbitration();
    production.registerJuror();
    production.stake{value: 1 ether}();
    (bool locked, ) = address(production).call(
      abi.encodeCall(ArbitrationHarness.lockJurorStake, (1, address(this)))
    );
    (bool unlocked, ) = address(production).call(
      abi.encodeCall(ArbitrationHarness.unlockJurorStake, (1, address(this)))
    );
    assertFalse(locked);
    assertFalse(unlocked);
    assertEq(production.getJuror(address(this)).activePanels, 0);
  }

  function test_DisputeEntryPointStillRequiresLinkedSubmissions() public {
    vm.expectRevert(Linked.NotSubmissions.selector);
    arbitration.openDispute(1, ALICE, BOB, 0, 0);
    arbitration.linkSubmissions(address(this));
    vm.expectRevert(abi.encodeWithSignature("PolicyNotConfigured()"));
    arbitration.openDispute(1, ALICE, BOB, 0, 0);
  }

  function test_WithdrawalToContractUpdatesStakeBeforePayment() public {
    JurorReceiver receiver = new JurorReceiver(arbitration);
    receiver.registerAndStake{value: 3 ether}();
    receiver.withdraw(1 ether);
    assertEq(receiver.stakeDuringPayment(), 2 ether);
    assertEq(arbitration.getJuror(address(receiver)).stake, 2 ether);
    assertEq(address(receiver).balance, 1 ether);
    assertEq(address(arbitration).balance, 2 ether);
  }

  function test_FailedPaymentRestoresStakeAndCanBeRetried() public {
    JurorReceiver receiver = new JurorReceiver(arbitration);
    receiver.registerAndStake{value: 3 ether}();
    receiver.setPaymentBehavior(true, false);
    vm.expectRevert(IArbitration.StakeTransferFailed.selector);
    receiver.withdraw(1 ether);
    assertEq(arbitration.getJuror(address(receiver)).stake, 3 ether);
    assertEq(address(receiver).balance, 0);
    assertEq(address(arbitration).balance, 3 ether);
    receiver.setPaymentBehavior(false, false);
    receiver.withdraw(3 ether);
    assertEq(arbitration.getJuror(address(receiver)).stake, 0);
    assertEq(address(receiver).balance, 3 ether);
  }

  function test_ReentrantRecipientCannotWithdrawSameStakeTwice() public {
    _registerAndStake(ALICE, 5 ether);
    JurorReceiver receiver = new JurorReceiver(arbitration);
    receiver.registerAndStake{value: 1 ether}();
    receiver.setPaymentBehavior(false, true);
    receiver.withdraw(1 ether);
    assertFalse(receiver.reentrySucceeded());
    assertEq(receiver.stakeDuringPayment(), 0);
    assertEq(arbitration.getJuror(address(receiver)).stake, 0);
    assertEq(address(receiver).balance, 1 ether);
    assertEq(arbitration.getJuror(ALICE).stake, 5 ether);
    assertEq(address(arbitration).balance, 5 ether);
  }

  function testFuzz_StakeAndWithdrawalConserveETH(uint96 deposit, uint96 withdrawal) public {
    uint256 amount = bound(uint256(deposit), 1, 100 ether);
    uint256 withdrawn = bound(uint256(withdrawal), 1, amount);
    _registerAndStake(ALICE, amount);
    vm.prank(ALICE);
    arbitration.unstake(withdrawn);
    assertEq(arbitration.getJuror(ALICE).stake, amount - withdrawn);
    assertEq(address(arbitration).balance, amount - withdrawn);
    assertEq(ALICE.balance, 100 ether - amount + withdrawn);
    assertTrue(arbitration.getJuror(ALICE).registered);
  }

  function testFuzz_TopUpsAndJurorBalancesStaySeparate(uint96 first, uint96 second) public {
    uint256 firstAmount = bound(uint256(first), 1, 50 ether);
    uint256 secondAmount = bound(uint256(second), 1, 50 ether);
    _registerAndStake(ALICE, firstAmount);
    _registerAndStake(BOB, secondAmount);
    vm.prank(ALICE);
    arbitration.stake{value: secondAmount}();
    assertEq(arbitration.getJuror(ALICE).stake, firstAmount + secondAmount);
    assertEq(arbitration.getJuror(BOB).stake, secondAmount);
    assertEq(address(arbitration).balance, firstAmount + 2 * secondAmount);
  }

  function testFuzz_PanelsKeepStakeLockedUntilLastRelease(
    uint96 deposit,
    uint8 panels,
    uint128 firstDisputeId
  ) public {
    uint256 amount = bound(uint256(deposit), 1, 100 ether);
    uint256 panelCount = bound(uint256(panels), 1, 16);
    _registerAndStake(ALICE, amount);
    for (uint256 i = 0; i < panelCount; i++) {
      arbitration.lockJurorStake(uint256(firstDisputeId) + i, ALICE);
    }
    assertEq(arbitration.getJuror(ALICE).activePanels, panelCount);
    for (uint256 i = 0; i < panelCount; i++) {
      vm.prank(ALICE);
      vm.expectRevert(IArbitration.StakeLocked.selector);
      arbitration.unstake(amount);
      arbitration.unlockJurorStake(uint256(firstDisputeId) + i, ALICE);
      assertFalse(arbitration.isJurorStakeLocked(uint256(firstDisputeId) + i, ALICE));
      assertEq(arbitration.getJuror(ALICE).activePanels, panelCount - i - 1);
    }
    vm.prank(ALICE);
    arbitration.unstake(amount);
    assertEq(address(arbitration).balance, 0);
    assertEq(ALICE.balance, 100 ether);
  }

  function _registerAndStake(address juror, uint256 amount) private {
    vm.startPrank(juror);
    arbitration.registerJuror();
    arbitration.stake{value: amount}();
    vm.stopPrank();
  }
}
