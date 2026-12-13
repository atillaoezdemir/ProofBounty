// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {Arbitration} from "../contracts/Arbitration.sol";
import {BountyEscrow} from "../contracts/BountyEscrow.sol";
import {Submissions} from "../contracts/Submissions.sol";
import {KeyRegistry} from "../contracts/KeyRegistry.sol";
import {IBountyEscrow} from "../contracts/interfaces/IBountyEscrow.sol";
import {ISubmissions} from "../contracts/interfaces/ISubmissions.sol";
import {MockRandomnessProvider} from "../contracts/test/MockRandomnessProvider.sol";
import {ArbitrationTypes as T} from "../contracts/shared/ArbitrationTypes.sol";
import {Commitments} from "../contracts/shared/Commitments.sol";

/// @dev All economics below are TEST FIXTURES, not approved deployment parameters.
contract ArbitrationIntegrationTest is Test {
  Arbitration internal arbitration;
  BountyEscrow internal escrow;
  Submissions internal submissions;
  KeyRegistry internal keys;
  MockRandomnessProvider internal randomness;
  address internal constant COMPANY = address(0xC0);
  address internal constant WHITEHAT = address(0xA1);
  address internal constant REMAINDER = address(0xF0);
  address internal constant BOND_RECIPIENT = address(0xF1);
  uint256 internal constant SIGNER_KEY = 0xD1;
  bytes32 internal constant REPORT = keccak256("report package");
  bytes32 internal constant EVIDENCE = keccak256("encrypted delivery manifest");
  mapping(uint256 => mapping(address => bool)) internal choice;

  function setUp() public {
    vm.warp(1_000);
    vm.deal(address(this), 1_000 ether);
    vm.deal(COMPANY, 1_000 ether);
    vm.deal(WHITEHAT, 1_000 ether);
    arbitration = new Arbitration();
    escrow = new BountyEscrow();
    keys = new KeyRegistry();
    randomness = new MockRandomnessProvider();
    submissions = new Submissions(escrow, arbitration, vm.addr(SIGNER_KEY));
    arbitration.linkSubmissions(address(submissions));
    escrow.linkSubmissions(address(submissions));
    arbitration.configure(_policy(), randomness, keys);
    for (uint256 i = 0; i < 30; i++) _register(_juror(i));
  }

  function _policy() internal pure returns (T.Policy memory p) {
    p.minimumStake = 0.1 ether;
    p.caseCollateral = 0.1 ether;
    p.jurorFee = 0.001 ether;
    p.standbyFee = 0.0005 ether;
    p.appealBond = 0.02 ether;
    p.selectionPeriod = 1 hours;
    p.evidencePeriod = 1 hours;
    p.commitPeriod = 1 hours;
    p.revealPeriod = 1 hours;
    p.appealPeriod = 1 days;
    p.suspensionPeriod = 7 days;
    p.faultThreshold = 2;
    p.losingCompensationBps = 2_500;
    p.abortedCompensationBps = 0;
    p.penaltyRemainderRecipient = REMAINDER;
    p.forfeitedBondRecipient = BOND_RECIPIENT;
  }

  function _juror(uint256 i) internal pure returns (address) { return address(uint160(0x1000 + i)); }
  function _register(address juror) internal {
    vm.deal(juror, 100 ether);
    vm.startPrank(juror);
    arbitration.registerJuror();
    arbitration.stake{value: 1 ether}();
    keys.setKey(abi.encodePacked(keccak256(abi.encode(juror))));
    vm.stopPrank();
  }

  function _submission() internal returns (uint256 submissionId) {
    bytes32[] memory versions = new bytes32[](1);
    versions[0] = keccak256("v1");
    IBountyEscrow.BountyParams memory params = IBountyEscrow.BountyParams({
      reward: 1 ether, scopeHash: keccak256("scope"), versionHashes: versions,
      knownIssuesHash: keccak256("known"), submissionBond: 0.01 ether,
      rejectionBond: 0.02 ether, disputeBond: 0.03 ether,
      revealPeriod: 1 days, decisionPeriod: 1 days, appealPeriod: 1 days, noticePeriod: 1 days
    });
    vm.prank(COMPANY);
    uint256 bountyId = escrow.createBounty{value: 1 ether}(params);
    vm.prank(WHITEHAT);
    submissionId = submissions.commit{value: 0.01 ether}(bountyId, Commitments.report(REPORT, REPORT, WHITEHAT));
    bytes32 digest = submissions.deliveryReceiptDigest(submissionId, REPORT, EVIDENCE);
    (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER_KEY, digest);
    vm.prank(WHITEHAT);
    submissions.markRevealed(submissionId, REPORT, EVIDENCE, abi.encodePacked(r, s, v));
  }

  function _open() internal returns (uint256 disputeId) {
    uint256 submissionId = _submission();
    vm.prank(COMPANY);
    submissions.reject{value: 0.02 ether}(submissionId, REPORT, REPORT);
    arbitration.sponsorFees{value: arbitration.levelFee(1)}(submissionId);
    vm.prank(WHITEHAT);
    submissions.dispute{value: 0.03 ether}(submissionId, REPORT);
    disputeId = arbitration.disputeForSubmission(submissionId);
  }

  function _select(uint256 disputeId, uint256 seed) internal returns (uint256 roundId) {
    roundId = arbitration.getDispute(disputeId).roundId;
    arbitration.requestPanel(roundId);
    randomness.fulfill(arbitration.getRound(roundId).requestId, seed);
    arbitration.selectPanel(roundId);
  }

  function _prepare(uint256 disputeId, uint256 seed) internal returns (uint256 roundId) {
    roundId = _select(disputeId, seed);
    vm.prank(WHITEHAT);
    arbitration.submitEvidence(roundId, EVIDENCE);
    T.Round memory r = arbitration.getRound(roundId);
    for (uint256 i = 0; i < r.selected.length; i++) {
      vm.prank(r.selected[i]);
      arbitration.acknowledgeEvidence(roundId, EVIDENCE);
    }
    arbitration.beginVoting(roundId);
  }

  function _salt(uint256 roundId, address juror) internal pure returns (bytes32) {
    return keccak256(abi.encode("fresh test salt", roundId, juror));
  }

  function _commit(uint256 roundId, address juror, bool valid) internal {
    choice[roundId][juror] = valid;
    bytes32 commitment = Commitments.vote(block.chainid, address(arbitration), roundId, juror, valid, _salt(roundId, juror));
    vm.prank(juror);
    arbitration.commitVote(roundId, commitment);
  }

  function _commitExcept(uint256 roundId, address omitted, bool valid) internal {
    T.Round memory r = arbitration.getRound(roundId);
    for (uint256 i = 0; i < r.selected.length; i++) if (r.selected[i] != omitted) _commit(roundId, r.selected[i], valid);
  }

  function _beginReveal(uint256 roundId) internal {
    vm.warp(arbitration.getVoting(roundId).commitDeadline);
    arbitration.advanceRound(roundId);
  }

  function _reveal(uint256 roundId, address juror) internal {
    vm.prank(juror);
    arbitration.revealVote(roundId, choice[roundId][juror], _salt(roundId, juror));
  }

  function _revealExcept(uint256 roundId, address omitted) internal {
    T.Round memory r = arbitration.getRound(roundId);
    for (uint256 i = 0; i < r.seats.length; i++) if (r.seats[i] != omitted) _reveal(roundId, r.seats[i]);
  }

  function _normal(uint256 disputeId, bool valid) internal returns (uint256 roundId) {
    roundId = _prepare(disputeId, disputeId + arbitration.getDispute(disputeId).level);
    _commitExcept(roundId, address(0), valid);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
  }

  function _appeal(uint256 disputeId) internal {
    T.Dispute memory d = arbitration.getDispute(disputeId);
    uint256 value = arbitration.levelFee(d.level + 1) + _policy().appealBond;
    vm.prank(d.valid ? COMPANY : WHITEHAT);
    arbitration.appeal{value: value}(disputeId);
  }

  function _finish(uint256 disputeId) internal {
    vm.warp(arbitration.getDispute(disputeId).appealDeadline);
    arbitration.finalizeDispute(disputeId);
    assertTrue(arbitration.deliverRuling(disputeId));
  }

  function test_RealBountySubmissionDisputeValidRulingAndPullPayout() public {
    uint256 disputeId = _open();
    uint256 submissionId = arbitration.getDispute(disputeId).submissionId;
    _normal(disputeId, true);
    assertEq(escrow.claimableRewards(WHITEHAT), 0);
    assertEq(uint8(submissions.getSubmission(submissionId).status), uint8(ISubmissions.Status.Disputed));
    vm.expectRevert();
    arbitration.finalizeDispute(disputeId);
    _finish(disputeId);
    assertEq(uint8(submissions.getSubmission(submissionId).status), uint8(ISubmissions.Status.Paid));
    assertEq(escrow.claimableRewards(WHITEHAT), 1 ether);
    assertEq(submissions.claimableBonds(WHITEHAT), 0.01 ether);
    uint256 beforeBalance = WHITEHAT.balance;
    vm.prank(WHITEHAT);
    escrow.claimReward();
    assertEq(WHITEHAT.balance - beforeBalance, 1 ether);
    vm.expectRevert();
    arbitration.deliverRuling(disputeId);
    vm.expectRevert();
    arbitration.finalizeDispute(disputeId);
  }

  function test_NormalThreeFiveSevenAppealUsesEighteenDistinctJurors() public {
    uint256 id = _open();
    _normal(id, true);
    _appeal(id);
    _normal(id, false);
    _appeal(id);
    _normal(id, true);
    T.Dispute memory d = arbitration.getDispute(id);
    assertEq(d.level, 3);
    assertEq(uint8(d.status), uint8(T.DisputeStatus.Final));
    uint256 used;
    for (uint256 i = 0; i < 30; i++) if (arbitration.usedJurors(id, _juror(i))) used++;
    assertEq(used, 18);
    assertTrue(arbitration.deliverRuling(id));
    vm.expectRevert();
    arbitration.appeal(id);
  }

  function test_MissingCommitReplacesOnlyOneSeatBeforeAnyReveal() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 22);
    T.Round memory original = arbitration.getRound(roundId);
    address missing = original.seats[0];
    _commitExcept(roundId, missing, true);
    vm.warp(arbitration.getVoting(roundId).commitDeadline);
    vm.prank(original.seats[1]);
    vm.expectRevert();
    arbitration.revealVote(roundId, true, _salt(roundId, original.seats[1]));
    arbitration.advanceRound(roundId);
    T.Round memory changed = arbitration.getRound(roundId);
    assertEq(changed.seats[0], original.standby);
    assertEq(changed.seats[1], original.seats[1]);
    assertEq(changed.seats[2], original.seats[2]);
    assertEq(arbitration.getVoting(roundId).revealDeadline, original.originalRevealDeadline + 24 hours);
    assertEq(arbitration.faultCount(missing), 1);
    assertEq(arbitration.levelAccount(id, 1).penalty, 0.1 ether);
    assertEq(arbitration.claimable(WHITEHAT), 0);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    _finish(id);
    assertEq(arbitration.claimable(WHITEHAT), 0.13 ether);
    assertEq(arbitration.reservedStake(missing), 0);
  }

  function test_MissingRevealPreservesVotesAndActivatesImmutableStandbyCommit() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 33);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, address(0), true);
    _beginReveal(roundId);
    vm.prank(r.standby);
    vm.expectRevert();
    arbitration.revealVote(roundId, true, _salt(roundId, r.standby));
    _revealExcept(roundId, r.seats[0]);
    assertEq(arbitration.getVoting(roundId).validVotes, 2);
    vm.warp(r.originalRevealDeadline);
    arbitration.advanceRound(roundId);
    assertEq(arbitration.getVoting(roundId).validVotes, 2);
    assertEq(arbitration.getVoting(roundId).revealDeadline, r.originalRevealDeadline + 24 hours);
    vm.prank(r.standby);
    vm.expectRevert();
    arbitration.commitVote(roundId, REPORT);
    vm.prank(r.standby);
    vm.expectRevert();
    arbitration.revealVote(roundId, false, _salt(roundId, r.standby));
    _reveal(roundId, r.standby);
    arbitration.advanceRound(roundId);
    _finish(id);
    assertEq(arbitration.faultCount(r.seats[0]), 1);
    assertEq(arbitration.claimable(WHITEHAT), 0.13 ether);
  }

  function test_StandbyFailureAbortsWithoutInvalidRulingAndRefundsBonds() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 44);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, address(0), true);
    _beginReveal(roundId);
    _revealExcept(roundId, r.seats[0]);
    vm.warp(r.originalRevealDeadline);
    arbitration.advanceRound(roundId);
    vm.warp(r.originalRevealDeadline + 24 hours);
    arbitration.advanceRound(roundId);
    T.Dispute memory d = arbitration.getDispute(id);
    assertFalse(d.hasRuling);
    assertEq(uint8(d.status), uint8(T.DisputeStatus.AbortedNoRuling));
    assertEq(arbitration.levelAccount(id, 1).penalty, 0.2 ether);
    assertTrue(arbitration.deliverRuling(id));
    assertEq(uint8(submissions.getSubmission(d.submissionId).status), uint8(ISubmissions.Status.Closed));
    assertEq(submissions.claimableBonds(WHITEHAT), 0.01 ether);
    assertEq(submissions.claimableBonds(COMPANY), 0);
    assertEq(arbitration.claimable(COMPANY), 0.02 ether);
    assertEq(arbitration.claimable(WHITEHAT), 0.03 ether);
    assertEq(escrow.claimableRewards(WHITEHAT), 0);
    vm.expectRevert();
    arbitration.advanceRound(roundId);
  }

  function test_MinorityAndReversedRulingNeverSlashOrFault() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 55);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.seats[0], true);
    _commit(roundId, r.seats[0], false);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    _appeal(id);
    _normal(id, false);
    _finish(id);
    for (uint256 i = 0; i < r.selected.length; i++) {
      assertEq(arbitration.getJuror(r.selected[i]).stake, 1 ether);
      assertEq(arbitration.faultCount(r.selected[i]), 0);
    }
    assertEq(arbitration.claimable(r.seats[0]), _policy().jurorFee);
  }

  function test_LosingApplicantReceivesOnlyConfiguredFractionAfterFinalRuling() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 66);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.seats[0], true);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    assertEq(arbitration.claimable(WHITEHAT), 0);
    _appeal(id);
    _normal(id, false);
    _finish(id);
    assertEq(arbitration.claimable(WHITEHAT), 0.025 ether);
    assertEq(arbitration.claimable(REMAINDER), 0.075 ether);
    assertEq(arbitration.levelAccount(id, 2).applicant, COMPANY);
  }

  function test_LevelTwoFailureFinalizesLevelOneAndLevelThreeFailureFinalizesLevelTwo() public {
    uint256 first = _open();
    _normal(first, true);
    _appeal(first);
    uint256 roundId = arbitration.getDispute(first).roundId;
    vm.warp(arbitration.getRound(roundId).deadline);
    arbitration.advanceRound(roundId);
    assertTrue(arbitration.getDispute(first).valid);
    assertTrue(arbitration.deliverRuling(first));

    uint256 second = _open();
    _normal(second, true);
    _appeal(second);
    _normal(second, false);
    _appeal(second);
    roundId = _select(second, 77);
    vm.warp(arbitration.getRound(roundId).deadline);
    arbitration.advanceRound(roundId);
    assertTrue(arbitration.getDispute(second).hasRuling);
    assertFalse(arbitration.getDispute(second).valid);
    assertTrue(arbitration.deliverRuling(second));
  }

  function test_InsufficientPoolAbortsAndReleasesSnapshotReservations() public {
    for (uint256 i = 2; i < 30; i++) { vm.prank(_juror(i)); arbitration.setJurorActive(false); }
    uint256 id = _open();
    uint256 roundId = arbitration.getDispute(id).roundId;
    arbitration.requestPanel(roundId);
    assertEq(uint8(arbitration.getDispute(id).status), uint8(T.DisputeStatus.AbortedNoRuling));
    for (uint256 i = 0; i < 30; i++) assertEq(arbitration.reservedStake(_juror(i)), 0);
  }

  function test_ThreeEligibleJurorsNeedNoThirtyPersonPrerequisite() public {
    for (uint256 i = 3; i < 30; i++) { vm.prank(_juror(i)); arbitration.setJurorActive(false); }
    uint256 id = _open();
    uint256 roundId = _normal(id, true);
    assertEq(arbitration.getRound(roundId).standby, address(0));
    _finish(id);
  }

  function test_RandomnessTimeoutReleasesAllCandidatesAndIgnoresLateCallback() public {
    uint256 id = _open();
    uint256 roundId = arbitration.getDispute(id).roundId;
    arbitration.requestPanel(roundId);
    T.Round memory r = arbitration.getRound(roundId);
    assertEq(arbitration.reservedStake(_juror(0)), 0.1 ether);
    vm.warp(r.deadline);
    arbitration.advanceRound(roundId);
    randomness.fulfill(r.requestId, 123);
    assertFalse(arbitration.getRound(roundId).entropyReady);
    for (uint256 i = 0; i < 30; i++) assertEq(arbitration.reservedStake(_juror(i)), 0);
  }

  function test_ConcurrentDisputesReserveSeparateCollateral() public {
    for (uint256 i = 4; i < 30; i++) { vm.prank(_juror(i)); arbitration.setJurorActive(false); }
    uint256 a = _open();
    uint256 ar = _prepare(a, 81);
    uint256 b = _open();
    uint256 br = _prepare(b, 82);
    T.Round memory r = arbitration.getRound(ar);
    address missing = r.seats[0];
    assertEq(arbitration.reservedStake(missing), 0.2 ether);
    _commitExcept(ar, missing, true);
    _commitExcept(br, address(0), true);
    _beginReveal(ar);
    assertEq(arbitration.reservedStake(missing), 0.1 ether);
    assertEq(arbitration.allocatedStake(b, missing), 0.1 ether);
    assertEq(arbitration.getJuror(missing).activePanels, 2);
    _revealExcept(ar, address(0));
    arbitration.advanceRound(ar);
    _beginReveal(br);
    _revealExcept(br, address(0));
    arbitration.advanceRound(br);
    _finish(a);
    assertEq(arbitration.getJuror(missing).activePanels, 1);
    vm.prank(missing);
    vm.expectRevert();
    arbitration.unstake(0.1 ether);
    _finish(b);
    assertEq(arbitration.getJuror(missing).activePanels, 0);
  }

  function test_TwoMissingCommitsFailWithoutReplacingHonestJurors() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 90);
    T.Round memory r = arbitration.getRound(roundId);
    _commit(roundId, r.seats[2], true);
    _commit(roundId, r.standby, true);
    _beginReveal(roundId);
    assertFalse(arbitration.getDispute(id).hasRuling);
    assertFalse(arbitration.getRound(roundId).replacementUsed);
    assertEq(arbitration.faultCount(r.seats[0]), 1);
    assertEq(arbitration.faultCount(r.seats[1]), 1);
    assertEq(arbitration.faultCount(r.seats[2]), 0);
    assertEq(arbitration.faultCount(r.standby), 0);
    assertEq(arbitration.levelAccount(id, 1).penalty, 0.2 ether);
    vm.expectRevert();
    arbitration.advanceRound(roundId);
    assertEq(arbitration.levelAccount(id, 1).penalty, 0.2 ether);
  }

  function test_UnusedStandbyHasCommitDutyButNoRevealDuty() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 91);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.standby, true);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    _finish(id);
    assertEq(arbitration.faultCount(r.standby), 1);
    assertEq(arbitration.faultCount(r.seats[0]), 0);
    assertEq(arbitration.claimable(r.standby), 0);
    assertEq(arbitration.getJuror(r.standby).activePanels, 0);
  }

  function test_LateReplacementActivationStillProvidesTwentyFourHours() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 92);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, address(0), true);
    _beginReveal(roundId);
    _revealExcept(roundId, r.seats[0]);
    vm.warp(r.originalRevealDeadline + 12 hours);
    arbitration.advanceRound(roundId);
    assertEq(arbitration.getVoting(roundId).revealDeadline, block.timestamp + 24 hours);
    vm.warp(block.timestamp + 24 hours - 1);
    _reveal(roundId, r.standby);
    arbitration.advanceRound(roundId);
    assertTrue(arbitration.getDispute(id).hasRuling);
  }

  function test_MissingCommitReplacementCannotBeReplacedAgain() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 93);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.seats[0], true);
    _beginReveal(roundId);
    _reveal(roundId, r.seats[1]);
    _reveal(roundId, r.seats[2]);
    vm.warp(arbitration.getVoting(roundId).revealDeadline);
    arbitration.advanceRound(roundId);
    assertEq(uint8(arbitration.getDispute(id).status), uint8(T.DisputeStatus.AbortedNoRuling));
    assertEq(arbitration.faultCount(r.standby), 1);
  }

  function test_SelectionExcludesPartiesPriorPanelsInactiveAndUnderfundedJurors() public {
    _register(COMPANY);
    _register(WHITEHAT);
    vm.prank(_juror(0));
    arbitration.setJurorActive(false);
    vm.prank(_juror(1));
    arbitration.unstake(1 ether);
    uint256 id = _open();
    uint256 first = _normal(id, true);
    T.Round memory old = arbitration.getRound(first);
    for (uint256 i = 0; i < old.selected.length; i++) {
      assertTrue(old.selected[i] != COMPANY && old.selected[i] != WHITEHAT);
      assertTrue(old.selected[i] != _juror(0) && old.selected[i] != _juror(1));
    }
    _appeal(id);
    for (uint256 i = 0; i < old.selected.length; i++) assertFalse(arbitration.isEligible(id, old.selected[i]));
    uint256 second = _select(id, 94);
    T.Round memory next = arbitration.getRound(second);
    for (uint256 i = 0; i < next.selected.length; i++) {
      for (uint256 j = 0; j < old.selected.length; j++) assertTrue(next.selected[i] != old.selected[j]);
    }
  }

  function test_RepeatedFaultsSuspendOnlyFutureAssignments() public {
    for (uint256 i = 4; i < 30; i++) { vm.prank(_juror(i)); arbitration.setJurorActive(false); }
    address missing = _juror(0);
    for (uint256 i = 0; i < 2; i++) {
      uint256 id = _open();
      uint256 roundId = _prepare(id, 95 + i);
      _commitExcept(roundId, missing, true);
      _beginReveal(roundId);
      _revealExcept(roundId, address(0));
      arbitration.advanceRound(roundId);
      _finish(id);
    }
    assertEq(arbitration.faultCount(missing), 2);
    uint256 third = _open();
    assertFalse(arbitration.isEligible(third, missing));
    vm.prank(missing);
    arbitration.stake{value: 1 ether}();
    assertFalse(arbitration.isEligible(third, missing));
    vm.warp(arbitration.suspendedUntil(missing));
    assertTrue(arbitration.isEligible(third, missing));
  }

  function test_PerLevelApplicantsAndPenaltiesRemainSeparate() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 97);
    _commitExcept(roundId, arbitration.getRound(roundId).seats[0], true);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    _appeal(id);
    roundId = _prepare(id, 98);
    _commitExcept(roundId, arbitration.getRound(roundId).seats[0], false);
    _beginReveal(roundId);
    _revealExcept(roundId, address(0));
    arbitration.advanceRound(roundId);
    _finish(id);
    assertEq(arbitration.levelAccount(id, 1).applicant, WHITEHAT);
    assertEq(arbitration.levelAccount(id, 2).applicant, COMPANY);
    assertEq(arbitration.levelAccount(id, 1).penalty, 0.1 ether);
    assertEq(arbitration.levelAccount(id, 2).penalty, 0.1 ether);
    assertEq(arbitration.claimable(WHITEHAT), 0.025 ether);
    assertEq(arbitration.claimable(COMPANY), 0.14 ether);
  }

  function test_CallbackFailureCanRetryWithoutRepeatingEconomicSettlement() public {
    uint256 id = _open();
    _normal(id, true);
    vm.warp(arbitration.getDispute(id).appealDeadline);
    arbitration.finalizeDispute(id);
    uint256 credit = arbitration.claimable(WHITEHAT);
    vm.mockCallRevert(address(submissions), abi.encodeWithSelector(ISubmissions.onRuling.selector), "temporary failure");
    assertFalse(arbitration.deliverRuling(id));
    assertFalse(arbitration.getDispute(id).delivered);
    assertEq(arbitration.claimable(WHITEHAT), credit);
    vm.clearMockedCalls();
    assertTrue(arbitration.deliverRuling(id));
    assertEq(arbitration.claimable(WHITEHAT), credit);
    assertEq(escrow.claimableRewards(WHITEHAT), 1 ether);
  }

  function test_EvidenceTimeoutAndUnavailableProviderCloseWithoutJurorFaults() public {
    uint256 id = _open();
    uint256 roundId = _select(id, 99);
    vm.warp(arbitration.getRound(roundId).deadline);
    arbitration.advanceRound(roundId);
    assertFalse(arbitration.getDispute(id).hasRuling);
    for (uint256 i = 0; i < 30; i++) assertEq(arbitration.faultCount(_juror(i)), 0);
    assertTrue(arbitration.deliverRuling(id));
    uint256 next = _open();
    randomness.setUnavailable(true);
    arbitration.requestPanel(arbitration.getDispute(next).roundId);
    assertFalse(arbitration.getDispute(next).hasRuling);
    for (uint256 i = 0; i < 30; i++) assertEq(arbitration.reservedStake(_juror(i)), 0);
  }

  function test_EntropyAuthenticationReplayAndFrozenKeySnapshot() public {
    uint256 id = _open();
    uint256 roundId = arbitration.getDispute(id).roundId;
    arbitration.requestPanel(roundId);
    T.Round memory r = arbitration.getRound(roundId);
    vm.expectRevert();
    arbitration.receiveRandomness(r.requestId, 17);
    bytes32 oldKey = arbitration.encryptionKeyHash(roundId, _juror(0));
    vm.prank(_juror(0));
    keys.setKey(abi.encodePacked(REPORT));
    assertEq(arbitration.encryptionKeyHash(roundId, _juror(0)), oldKey);
    randomness.fulfill(r.requestId, 0);
    randomness.fulfill(r.requestId, 999);
    assertEq(arbitration.getRound(roundId).seed, 0);
    arbitration.selectPanel(roundId);
    vm.expectRevert();
    arbitration.selectPanel(roundId);
  }

  function test_OnlyExpectedContractsAndPartiesCanAffectLifecycle() public {
    uint256 id = _open();
    T.Dispute memory d = arbitration.getDispute(id);
    vm.expectRevert();
    arbitration.openDispute(999, COMPANY, WHITEHAT, 0, 0);
    vm.expectRevert();
    submissions.onArbitrationAborted(d.submissionId);
    vm.prank(address(submissions));
    vm.expectRevert();
    arbitration.openDispute(d.submissionId, COMPANY, WHITEHAT, 0, 0);
    _normal(id, true);
    uint256 value = arbitration.levelFee(2) + _policy().appealBond;
    vm.prank(WHITEHAT);
    vm.expectRevert();
    arbitration.appeal{value: value}(id);
  }

  function test_OnlyPromotedStandbyGetsTheExtendedRevealDeadline() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 110);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.seats[0], true);
    _beginReveal(roundId);
    _reveal(roundId, r.seats[1]);
    vm.warp(r.originalRevealDeadline);
    vm.prank(r.seats[2]);
    vm.expectRevert();
    arbitration.revealVote(roundId, true, _salt(roundId, r.seats[2]));
    arbitration.advanceRound(roundId);
    assertFalse(arbitration.getDispute(id).hasRuling);
    assertEq(arbitration.faultCount(r.seats[2]), 1);
    // Standby is not slashed before its own extended deadline.
    assertEq(arbitration.faultCount(r.standby), 0);
  }

  function test_CommitReplacementCanWaitForStandbyUntilItsOwnDeadline() public {
    uint256 id = _open();
    uint256 roundId = _prepare(id, 111);
    T.Round memory r = arbitration.getRound(roundId);
    _commitExcept(roundId, r.seats[0], true);
    _beginReveal(roundId);
    _reveal(roundId, r.seats[1]);
    _reveal(roundId, r.seats[2]);
    vm.warp(r.originalRevealDeadline);
    arbitration.advanceRound(roundId);
    assertEq(uint8(arbitration.getDispute(id).status), uint8(T.DisputeStatus.Active));
    assertEq(arbitration.faultCount(r.standby), 0);
    vm.warp(arbitration.getVoting(roundId).revealDeadline - 1);
    _reveal(roundId, r.standby);
    arbitration.advanceRound(roundId);
    _finish(id);
  }

  function test_AllThreeLevelsCanReplaceAndUseOnlyEighteenSelectedJurors() public {
    uint256 id = _open();
    for (uint8 level = 1; level <= 3; level++) {
      uint256 roundId = _prepare(id, 112 + level);
      T.Round memory r = arbitration.getRound(roundId);
      assertEq(r.seats.length, uint256(level) * 2 + 1);
      _commitExcept(roundId, r.seats[0], level != 2);
      _beginReveal(roundId);
      _revealExcept(roundId, address(0));
      arbitration.advanceRound(roundId);
      assertTrue(arbitration.getRound(roundId).replacementUsed);
      assertEq(arbitration.levelAccount(id, level).penalty, 0.1 ether);
      if (level != 3) _appeal(id);
    }
    uint256 used;
    for (uint256 i = 0; i < 30; i++) {
      if (arbitration.usedJurors(id, _juror(i))) used++;
      assertEq(arbitration.reservedStake(_juror(i)), 0);
    }
    assertEq(used, 18);
    _assertAccounting(id);
    assertTrue(arbitration.deliverRuling(id));
  }

  function test_CollateralCannotBeOverbookedByAnotherDispute() public {
    for (uint256 i = 0; i < 30; i++) {
      vm.prank(_juror(i));
      if (i < 3) arbitration.unstake(0.9 ether);
      else arbitration.setJurorActive(false);
    }
    uint256 first = _open();
    uint256 firstRound = arbitration.getDispute(first).roundId;
    arbitration.requestPanel(firstRound);
    uint256 second = _open();
    arbitration.requestPanel(arbitration.getDispute(second).roundId);
    assertFalse(arbitration.getDispute(second).hasRuling);
    for (uint256 i = 0; i < 3; i++) {
      assertEq(arbitration.allocatedStake(first, _juror(i)), 0.1 ether);
      assertEq(arbitration.allocatedStake(second, _juror(i)), 0);
      assertEq(arbitration.freeStake(_juror(i)), 0);
    }
    vm.warp(arbitration.getRound(firstRound).deadline);
    arbitration.advanceRound(firstRound);
    for (uint256 i = 0; i < 3; i++) assertEq(arbitration.reservedStake(_juror(i)), 0);
  }

  function test_AnotherSponsorCannotMonopolizeFundingWithDust() public {
    uint256 id = _open();
    uint256 submissionId = arbitration.getDispute(id).submissionId;
    vm.prank(COMPANY);
    vm.expectRevert();
    arbitration.sponsorFees{value: 1}(submissionId);
    uint256 fee = arbitration.levelFee(1);
    vm.prank(COMPANY);
    arbitration.sponsorFees{value: fee}(submissionId);
    assertEq(arbitration.claimable(address(this)), fee);
    assertEq(arbitration.feeSponsors(submissionId), COMPANY);
    uint256 roundId = _normal(id, true);
    assertEq(arbitration.getRound(roundId).feeSponsor, COMPANY);
    _finish(id);
    _assertAccounting(id);
  }

  function test_CompanyTimeoutOpensZeroBondDisputeAndPaysAfterFinalRuling() public {
    uint256 submissionId = _submission();
    arbitration.sponsorFees{value: arbitration.levelFee(1)}(submissionId);
    vm.warp(submissions.getSubmission(submissionId).deadline + 1);
    vm.prank(address(0xCA11));
    submissions.finalize(submissionId);
    uint256 id = arbitration.disputeForSubmission(submissionId);
    assertEq(arbitration.getDispute(id).rejectionBond, 0);
    assertEq(arbitration.getDispute(id).disputeBond, 0);
    assertEq(arbitration.levelAccount(id, 1).applicant, WHITEHAT);
    _normal(id, true);
    _finish(id);
    assertEq(escrow.claimableRewards(WHITEHAT), 1 ether);
    assertEq(arbitration.claimable(address(0xCA11)), 0);
  }

  function test_EachRulingIsDeliveredOnlyToItsOwnSubmission() public {
    uint256 first = _open();
    _normal(first, true);
    uint256 second = _open();
    _normal(second, false);
    uint256 firstSubmission = arbitration.getDispute(first).submissionId;
    uint256 secondSubmission = arbitration.getDispute(second).submissionId;
    assertTrue(firstSubmission != secondSubmission);
    _finish(first);
    assertEq(uint8(submissions.getSubmission(firstSubmission).status), uint8(ISubmissions.Status.Paid));
    assertEq(uint8(submissions.getSubmission(secondSubmission).status), uint8(ISubmissions.Status.Disputed));
    _finish(second);
    assertEq(uint8(submissions.getSubmission(secondSubmission).status), uint8(ISubmissions.Status.Closed));
    assertEq(escrow.claimableRewards(WHITEHAT), 1 ether);
  }

  function _assertAccounting(uint256 id) internal view {
    T.Dispute memory d = arbitration.getDispute(id);
    uint256 liabilities;
    for (uint256 i = 0; i < 30; i++) {
      address juror = _juror(i);
      liabilities += arbitration.getJuror(juror).stake + arbitration.claimable(juror);
      assertLe(arbitration.reservedStake(juror), arbitration.getJuror(juror).stake);
    }
    liabilities += arbitration.claimable(COMPANY) + arbitration.claimable(WHITEHAT)
      + arbitration.claimable(REMAINDER) + arbitration.claimable(BOND_RECIPIENT) + arbitration.claimable(address(this));
    liabilities += arbitration.sponsoredFees(d.submissionId);
    if (!d.accounted) {
      liabilities += d.rejectionBond + d.disputeBond;
      for (uint8 level = 1; level <= d.level; level++) {
        T.LevelAccount memory a = arbitration.levelAccount(id, level);
        liabilities += a.penalty + a.appealBond;
        liabilities += arbitration.getRound(arbitration.roundAtLevel(id, level)).feeBudget;
      }
    }
    assertEq(address(arbitration).balance, liabilities);
  }

  function testFuzz_AccountingInvariantAcrossFaultReplacementAndSettlement(bool valid, bool replacementReveals) public {
    uint256 id = _open();
    _assertAccounting(id);
    uint256 roundId = _prepare(id, 100);
    T.Round memory r = arbitration.getRound(roundId);
    _assertAccounting(id);
    _commitExcept(roundId, r.seats[0], valid);
    _beginReveal(roundId);
    _assertAccounting(id);
    _reveal(roundId, r.seats[1]);
    _reveal(roundId, r.seats[2]);
    if (replacementReveals) {
      _reveal(roundId, r.standby);
      arbitration.advanceRound(roundId);
      _assertAccounting(id);
      _finish(id);
    } else {
      vm.warp(arbitration.getVoting(roundId).revealDeadline);
      arbitration.advanceRound(roundId);
      assertTrue(arbitration.deliverRuling(id));
    }
    _assertAccounting(id);
    if (arbitration.claimable(WHITEHAT) != 0) { vm.prank(WHITEHAT); arbitration.claim(); }
    _assertAccounting(id);
  }

  function testFuzz_StakeSizeDoesNotChangeSelection(uint96 topUp, uint256 seed) public {
    uint256 id = _open();
    uint256 snapshot = vm.snapshotState();
    uint256 roundId = _select(id, seed);
    address[] memory original = arbitration.getRound(roundId).selected;
    vm.revertToState(snapshot);
    vm.prank(_juror(0));
    arbitration.stake{value: bound(uint256(topUp), 1, 50 ether)}();
    roundId = _select(id, seed);
    address[] memory changed = arbitration.getRound(roundId).selected;
    assertEq(original, changed);
  }
}
