// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Submissions} from "../contracts/Submissions.sol";
import {IArbitration} from "../contracts/interfaces/IArbitration.sol";
import {IBountyEscrow} from "../contracts/interfaces/IBountyEscrow.sol";
import {ISubmissions} from "../contracts/interfaces/ISubmissions.sol";
import {Commitments} from "../contracts/shared/Commitments.sol";
import {Test} from "forge-std/Test.sol";

contract SubmissionsEscrowMock is IBountyEscrow {
  Bounty private bounty;
  mapping(uint256 bountyId => uint256 count) public pendingCount;
  address public paidTo;
  uint256 public payoutCount;

  function setBounty(Bounty calldata bounty_) external {
    bounty = bounty_;
  }

  function createBounty(BountyParams calldata) external payable returns (uint256) {
    revert("unused");
  }

  function requestWithdrawal(uint256) external pure {
    revert("unused");
  }

  function withdraw(uint256) external pure {
    revert("unused");
  }

  function getBounty(uint256) external view returns (Bounty memory) {
    return bounty;
  }

  function registerPending(uint256 bountyId) external {
    pendingCount[bountyId]++;
  }

  function clearPending(uint256 bountyId) external {
    pendingCount[bountyId]--;
  }

  function payout(uint256, address whitehat) external {
    require(bounty.open, "bounty already paid");
    bounty.open = false;
    paidTo = whitehat;
    payoutCount++;
  }
}

/// @dev Arbitration owns jury selection, bond distribution and the eventual callback.
contract SubmissionsArbitrationMock {
  uint256 public submissionId;
  uint256 public rejectionBond;
  uint256 public disputeBond;
  uint256 public openedCount;
  bool public unavailable;

  function setUnavailable(bool unavailable_) external {
    unavailable = unavailable_;
  }

  function openDispute(
    uint256 submissionId_,
    address,
    address,
    uint256 rejectionBond_,
    uint256 disputeBond_
  ) external payable returns (uint256) {
    require(!unavailable, "panel unavailable");
    require(msg.value == rejectionBond_ + disputeBond_, "wrong arbitration funding");
    submissionId = submissionId_;
    rejectionBond = rejectionBond_;
    disputeBond = disputeBond_;
    return ++openedCount;
  }

  function rule(Submissions submissions, bool valid) external {
    submissions.onRuling(submissionId, valid);
  }
}

contract SubmissionsTest is Test {
  uint256 private constant BOUNTY_ID = 7;
  uint256 private constant SUBMISSION_BOND = 0.01 ether; // 1% of 1 ether reward
  uint256 private constant REJECTION_BOND = 0.2 ether;
  uint256 private constant DISPUTE_BOND = 0.3 ether;
  uint64 private constant REVEAL_PERIOD = 2 days;
  uint64 private constant DECISION_PERIOD = 14 days;
  uint64 private constant APPEAL_PERIOD = 7 days;
  bytes32 private constant REPORT_HASH = keccak256("report and attachments");
  bytes32 private constant SALT = keccak256("test salt");
  bytes32 private constant CONVERSATION = keccak256("conversation");
  bytes32 private constant CIPHERTEXT = keccak256("ciphertext");
  bytes32 private constant REASON = keccak256("reason");
  uint256 private constant SIGNER_KEY = 0xD1;
  address private constant COMPANY = address(0xC0);
  address private constant WHITEHAT = address(0xA1);
  address private constant OTHER = address(0xB2);

  SubmissionsEscrowMock private escrow;
  SubmissionsArbitrationMock private arbitration;
  Submissions private submissions;

  function setUp() public {
    escrow = new SubmissionsEscrowMock();
    arbitration = new SubmissionsArbitrationMock();
    submissions = new Submissions(escrow, IArbitration(address(arbitration)), vm.addr(SIGNER_KEY));
    _setBounty(true);
    vm.deal(WHITEHAT, 10 ether);
    vm.deal(OTHER, 10 ether);
    vm.deal(COMPANY, 10 ether);
  }

  function test_CommitPinsReportAndQueuesInTransactionOrder() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    assertEq(submissions.queueHead(BOUNTY_ID), first);
    assertEq(escrow.pendingCount(BOUNTY_ID), 2);
    assertEq(address(submissions).balance, 2 * SUBMISSION_BOND);
    assertEq(submissions.getSubmission(first).commitment, Commitments.report(REPORT_HASH, SALT, WHITEHAT));
    assertEq(submissions.getSubmission(first).deadline, block.timestamp + REVEAL_PERIOD);
    assertEq(submissions.getSubmission(next).deadline, 0);
  }

  function test_CommitRequiresOpenFundedBountyAndExactBond() public {
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.IncorrectBond.selector);
    submissions.acceptBounty{value: SUBMISSION_BOND - 1}(BOUNTY_ID);

    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.BountyNotAccepted.selector);
    submissions.commit(BOUNTY_ID, REPORT_HASH);

    vm.prank(WHITEHAT);
    submissions.acceptBounty{value: SUBMISSION_BOND}(BOUNTY_ID);
    assertEq(submissions.acceptedBondOf(BOUNTY_ID, WHITEHAT), SUBMISSION_BOND);

    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.AlreadyAccepted.selector);
    submissions.acceptBounty{value: SUBMISSION_BOND}(BOUNTY_ID);

    _setBounty(false);
    vm.prank(OTHER);
    vm.expectRevert(Submissions.BountyNotOpen.selector);
    submissions.acceptBounty{value: SUBMISSION_BOND}(BOUNTY_ID);

    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.BountyNotOpen.selector);
    submissions.commit(BOUNTY_ID, REPORT_HASH);
  }

  function test_ReclaimAcceptanceBondAfterBountyCloses() public {
    vm.prank(WHITEHAT);
    submissions.acceptBounty{value: SUBMISSION_BOND}(BOUNTY_ID);

    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.BountyStillOpen.selector);
    submissions.reclaimAcceptanceBond(BOUNTY_ID);

    _setBounty(false);
    vm.prank(WHITEHAT);
    submissions.reclaimAcceptanceBond(BOUNTY_ID);
    assertEq(submissions.acceptedBondOf(BOUNTY_ID, WHITEHAT), 0);
    assertEq(submissions.claimableBonds(WHITEHAT), SUBMISSION_BOND);
  }

  function test_OnlyHeadCanRevealAndDecisionWindowStartsAtReceiptRegistration() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    bytes memory nextReceipt = _signReceipt(next, CIPHERTEXT);
    vm.prank(OTHER);
    vm.expectRevert(Submissions.NotQueueHead.selector);
    submissions.markRevealed(next, CONVERSATION, CIPHERTEXT, nextReceipt);

    vm.warp(block.timestamp + 1 days);
    _reveal(first, WHITEHAT);
    assertEq(submissions.getSubmission(first).deadline, block.timestamp + DECISION_PERIOD);
    assertEq(submissions.getSubmission(first).conversationHash, CONVERSATION);
    uint256 nextDeadline = submissions.getSubmission(next).deadline;
    assertEq(nextDeadline, 0);
  }

  function test_ReceiptIsBoundToCiphertextSubmissionAndWhitehat() public {
    uint256 id = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    bytes memory signature = _signReceipt(next, CIPHERTEXT);
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.InvalidDeliveryReceipt.selector);
    submissions.markRevealed(id, CONVERSATION, CIPHERTEXT, signature);

    signature = _signReceipt(id, CIPHERTEXT);
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.InvalidDeliveryReceipt.selector);
    submissions.markRevealed(id, CONVERSATION, REASON, signature);

    vm.prank(OTHER);
    vm.expectRevert(Submissions.NotWhitehat.selector);
    submissions.markRevealed(id, CONVERSATION, CIPHERTEXT, signature);
  }

  function test_ReceiptCannotReplayAcrossChains() public {
    uint256 id = _commit(WHITEHAT);
    bytes memory signature = _signReceipt(id, CIPHERTEXT);
    vm.chainId(block.chainid + 1);
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.InvalidDeliveryReceipt.selector);
    submissions.markRevealed(id, CONVERSATION, CIPHERTEXT, signature);
  }

  function test_ExpiredRevealStartsNextHeadWithFullRevealWindow() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    _expire(first);

    bytes memory signature = _signReceipt(first, CIPHERTEXT);
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.DeadlinePassed.selector);
    submissions.markRevealed(first, CONVERSATION, CIPHERTEXT, signature);

    submissions.finalize(first);
    _assertStatus(first, ISubmissions.Status.Closed);
    assertEq(submissions.queueHead(BOUNTY_ID), next);
    assertEq(submissions.getSubmission(next).deadline, block.timestamp + REVEAL_PERIOD);
    assertEq(submissions.claimableBonds(COMPANY), SUBMISSION_BOND);
    assertEq(escrow.pendingCount(BOUNTY_ID), 1);
  }

  function test_CompanyAcceptPaysOnceAndQueuedWhitehatsRecoverBonds() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    _reveal(first, WHITEHAT);

    vm.expectRevert(Submissions.NotCompany.selector);
    submissions.accept(first);

    vm.prank(COMPANY);
    submissions.accept(first);
    _assertStatus(first, ISubmissions.Status.Paid);
    assertEq(escrow.paidTo(), WHITEHAT);
    assertEq(escrow.payoutCount(), 1);
    assertEq(submissions.queueHead(BOUNTY_ID), 0);
    assertEq(escrow.pendingCount(BOUNTY_ID), 1);
    assertEq(submissions.claimableBonds(WHITEHAT), SUBMISSION_BOND);

    submissions.finalize(next);
    assertEq(escrow.pendingCount(BOUNTY_ID), 0);
    uint256 balance = OTHER.balance;
    vm.prank(OTHER);
    submissions.claimBonds();
    assertEq(OTHER.balance, balance + SUBMISSION_BOND);
    vm.expectRevert(abi.encodeWithSelector(Submissions.InvalidStatus.selector, ISubmissions.Status.Closed));
    submissions.finalize(next);
  }

  function test_CompanySilenceEscalatesWithNoAppealBondAndNoPayoutUntilRuling() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    _reveal(first, WHITEHAT);
    vm.warp(submissions.getSubmission(first).deadline);
    vm.expectRevert(Submissions.DeadlineNotPassed.selector);
    submissions.finalize(first);
    _expire(first);

    vm.prank(COMPANY);
    vm.expectRevert(Submissions.DeadlinePassed.selector);
    submissions.accept(first);

    vm.prank(OTHER);
    submissions.finalize(first);
    _assertStatus(first, ISubmissions.Status.Disputed);
    assertEq(arbitration.rejectionBond(), 0);
    assertEq(arbitration.disputeBond(), 0);
    assertEq(escrow.payoutCount(), 0);
    assertEq(submissions.queueHead(BOUNTY_ID), first);
    assertEq(submissions.getSubmission(next).deadline, 0);

    arbitration.rule(submissions, true);
    assertEq(escrow.paidTo(), WHITEHAT);
    assertEq(escrow.payoutCount(), 1);
    vm.expectRevert(abi.encodeWithSelector(Submissions.InvalidStatus.selector, ISubmissions.Status.Paid));
    arbitration.rule(submissions, true);
  }

  function test_FailedArbitrationCallLeavesTimeoutRetryable() public {
    uint256 id = _commit(WHITEHAT);
    _reveal(id, WHITEHAT);
    _expire(id);

    arbitration.setUnavailable(true);
    vm.expectRevert(bytes("panel unavailable"));
    submissions.finalize(id);
    _assertStatus(id, ISubmissions.Status.Revealed);
    assertEq(escrow.pendingCount(BOUNTY_ID), 1);

    arbitration.setUnavailable(false);
    submissions.finalize(id);
    _assertStatus(id, ISubmissions.Status.Disputed);
  }

  function test_AppealForwardsBothBondsAndInvalidRulingAdvancesQueue() public {
    uint256 first = _commit(WHITEHAT);
    uint256 next = _commit(OTHER);
    _reveal(first, WHITEHAT);
    _reject(first);

    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.IncorrectBond.selector);
    submissions.dispute(first, CONVERSATION);
    vm.prank(WHITEHAT);
    submissions.dispute{value: DISPUTE_BOND}(first, CONVERSATION);
    assertEq(address(arbitration).balance, REJECTION_BOND + DISPUTE_BOND);
    assertEq(arbitration.rejectionBond(), REJECTION_BOND);
    assertEq(arbitration.disputeBond(), DISPUTE_BOND);

    vm.expectRevert(Submissions.NotArbitration.selector);
    submissions.onRuling(first, false);
    arbitration.rule(submissions, false);
    _assertStatus(first, ISubmissions.Status.Closed);
    assertEq(submissions.claimableBonds(COMPANY), SUBMISSION_BOND);
    assertEq(escrow.payoutCount(), 0);
    assertEq(submissions.queueHead(BOUNTY_ID), next);
    assertEq(escrow.pendingCount(BOUNTY_ID), 1);
    _reveal(next, OTHER);
    vm.prank(COMPANY);
    submissions.accept(next);
    assertEq(escrow.paidTo(), OTHER);
  }

  function test_UnappealedRejectionReturnsCompanyBondAndClosesSubmission() public {
    uint256 id = _commit(WHITEHAT);
    _reveal(id, WHITEHAT);
    _reject(id);
    _expire(id);
    submissions.finalize(id);
    _assertStatus(id, ISubmissions.Status.Closed);
    assertEq(escrow.pendingCount(BOUNTY_ID), 0);
    assertEq(submissions.claimableBonds(COMPANY), REJECTION_BOND + SUBMISSION_BOND);
    assertEq(submissions.queueHead(BOUNTY_ID), 0);
  }

  function test_RejectionRequiresExactBondAndNonemptyReason() public {
    uint256 id = _commit(WHITEHAT);
    _reveal(id, WHITEHAT);

    vm.prank(COMPANY);
    vm.expectRevert(Submissions.IncorrectBond.selector);
    submissions.reject{value: REJECTION_BOND - 1}(id, REASON, CONVERSATION);

    vm.prank(COMPANY);
    vm.expectRevert(Submissions.EmptyHash.selector);
    submissions.reject{value: REJECTION_BOND}(id, bytes32(0), CONVERSATION);
    _assertStatus(id, ISubmissions.Status.Revealed);
  }

  function test_AppealDeadlineSeparatesSubmissionAndFinalization() public {
    uint256 id = _commit(WHITEHAT);
    _reveal(id, WHITEHAT);
    _reject(id);
    vm.warp(submissions.getSubmission(id).deadline);
    vm.expectRevert(Submissions.DeadlineNotPassed.selector);
    submissions.finalize(id);

    _expire(id);
    vm.prank(WHITEHAT);
    vm.expectRevert(Submissions.DeadlinePassed.selector);
    submissions.dispute{value: DISPUTE_BOND}(id, CONVERSATION);

    submissions.finalize(id);
    _assertStatus(id, ISubmissions.Status.Closed);
    assertEq(arbitration.openedCount(), 0);
  }

  function test_UnknownSubmissionHasNoPendingState() public {
    vm.expectRevert(Submissions.UnknownSubmission.selector);
    submissions.getSubmission(999);
  }

  function _commit(address whitehat) private returns (uint256) {
    bytes32 commitment = Commitments.report(REPORT_HASH, SALT, whitehat);
    vm.prank(whitehat);
    submissions.acceptBounty{value: SUBMISSION_BOND}(BOUNTY_ID);
    vm.prank(whitehat);
    return submissions.commit(BOUNTY_ID, commitment);
  }

  function _reveal(uint256 id, address whitehat) private {
    bytes memory signature = _signReceipt(id, CIPHERTEXT);
    vm.prank(whitehat);
    submissions.markRevealed(id, CONVERSATION, CIPHERTEXT, signature);
  }

  function _signReceipt(uint256 id, bytes32 ciphertext) private view returns (bytes memory) {
    bytes32 digest = submissions.deliveryReceiptDigest(id, CONVERSATION, ciphertext);
    (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER_KEY, digest);
    return abi.encodePacked(r, s, v);
  }

  function _reject(uint256 id) private {
    vm.prank(COMPANY);
    submissions.reject{value: REJECTION_BOND}(id, REASON, CONVERSATION);
  }

  function _expire(uint256 id) private {
    vm.warp(uint256(submissions.getSubmission(id).deadline) + 1);
  }

  function _assertStatus(uint256 id, ISubmissions.Status status) private view {
    assertEq(uint256(submissions.getSubmission(id).status), uint256(status));
  }

  function _setBounty(bool open) private {
    bytes32[] memory versions = new bytes32[](1);
    versions[0] = keccak256("version");
    escrow.setBounty(IBountyEscrow.Bounty({
      company: COMPANY,
      open: open,
      params: IBountyEscrow.BountyParams({
        reward: 1 ether,
        scopeHash: keccak256("scope"),
        versionHashes: versions,
        knownIssuesHash: keccak256("known issues"),
        submissionBond: SUBMISSION_BOND,
        rejectionBond: REJECTION_BOND,
        disputeBond: DISPUTE_BOND,
        revealPeriod: REVEAL_PERIOD,
        decisionPeriod: DECISION_PERIOD,
        appealPeriod: APPEAL_PERIOD,
        noticePeriod: 3 days
      })
    }));
  }
}