// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Arbitration} from "../contracts/Arbitration.sol";
import {IArbitration} from "../contracts/interfaces/IArbitration.sol";
import {ArbitrationHarness} from "../contracts/test/ArbitrationHarness.sol";
import {Commitments} from "../contracts/shared/Commitments.sol";
import {Test} from "forge-std/Test.sol";

contract ArbitrationVotingTest is Test {
  ArbitrationHarness private arbitration;
  address private constant ALICE = address(0xA11CE);
  address private constant BOB = address(0xB0B);
  address private constant CAROL = address(0xCA401);
  bytes32 private constant SALT = keccak256("secret vote salt");
  uint64 private constant COMMIT_END = 200;
  uint64 private constant REVEAL_END = 300;

  function setUp() public {
    vm.warp(100);
    arbitration = new ArbitrationHarness();
    _register(ALICE, 1 ether);
    _register(BOB, 2 ether);
    _register(CAROL, 3 ether);
    arbitration.startVoting(1, 42, _panel(), COMMIT_END, REVEAL_END);
  }

  function test_StartStoresDeadlinesAndLocksPanelStakes() public view {
    IArbitration.Voting memory round = arbitration.getVoting(1);
    assertEq(round.submissionId, 42);
    assertEq(round.commitDeadline, COMMIT_END);
    assertEq(round.revealDeadline, REVEAL_END);
    assertEq(round.validVotes, 0);
    assertEq(round.invalidVotes, 0);
    address[] memory panel = _panel();
    for (uint256 i = 0; i < panel.length; i++) {
      assertTrue(arbitration.isJurorStakeLocked(1, panel[i]));
      assertEq(arbitration.getJuror(panel[i]).activePanels, 1);
    }
  }

  function test_StartEmitsDeadlinesAndCannotResetRound() public {
    vm.expectEmit(true, false, false, true, address(arbitration));
    emit IArbitration.VotingStarted(2, COMMIT_END, REVEAL_END);
    arbitration.startVoting(2, 43, _panel(), COMMIT_END, REVEAL_END);
    vm.expectRevert(IArbitration.VotingAlreadyStarted.selector);
    arbitration.startVoting(1, 99, _panel(), COMMIT_END, REVEAL_END);
    assertEq(arbitration.getVoting(1).submissionId, 42);
  }

  function test_StartRejectsInvalidDeadlines() public {
    vm.expectRevert(IArbitration.InvalidVotingDeadlines.selector);
    arbitration.startVoting(2, 43, _panel(), 100, REVEAL_END);
    vm.expectRevert(IArbitration.InvalidVotingDeadlines.selector);
    arbitration.startVoting(2, 43, _panel(), 99, REVEAL_END);
    vm.expectRevert(IArbitration.InvalidVotingDeadlines.selector);
    arbitration.startVoting(2, 43, _panel(), COMMIT_END, COMMIT_END);
    vm.expectRevert(IArbitration.InvalidVotingDeadlines.selector);
    arbitration.startVoting(2, 43, _panel(), COMMIT_END, 199);
  }

  function test_StartRejectsEmptyEvenAndDuplicatePanels() public {
    address[] memory panel = new address[](0);
    vm.expectRevert(IArbitration.InvalidPanel.selector);
    arbitration.startVoting(2, 43, panel, COMMIT_END, REVEAL_END);
    panel = new address[](2);
    panel[0] = ALICE;
    panel[1] = BOB;
    vm.expectRevert(IArbitration.InvalidPanel.selector);
    arbitration.startVoting(2, 43, panel, COMMIT_END, REVEAL_END);
    panel = _panel();
    panel[2] = ALICE;
    vm.expectRevert(IArbitration.JurorAlreadyOnPanel.selector);
    arbitration.startVoting(2, 43, panel, COMMIT_END, REVEAL_END);
    assertFalse(arbitration.isJurorStakeLocked(2, ALICE));
    assertFalse(arbitration.isJurorStakeLocked(2, BOB));
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    arbitration.getVoting(2);
  }

  function test_StartRejectsIneligibleJurorsAtomically() public {
    address[] memory panel = _panel();
    panel[2] = address(0xBAD);
    vm.expectRevert(IArbitration.JurorNotRegistered.selector);
    arbitration.startVoting(2, 43, panel, COMMIT_END, REVEAL_END);
    vm.prank(panel[2]);
    arbitration.registerJuror();
    vm.expectRevert(IArbitration.InvalidStakeAmount.selector);
    arbitration.startVoting(2, 43, panel, COMMIT_END, REVEAL_END);
    assertFalse(arbitration.isJurorStakeLocked(2, ALICE));
    assertEq(arbitration.getJuror(ALICE).activePanels, 1);
  }

  function test_UnknownDisputesRejectReadsAndVotes() public {
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    arbitration.getVoting(2);
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    arbitration.getVote(2, ALICE);
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    arbitration.commitVote(2, SALT);
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    arbitration.revealVote(2, true, SALT);
  }

  function test_CommitStoresHashAndEmitsWithoutCountingVote() public {
    bytes32 commitment = _commitment(1, ALICE, true, SALT);
    vm.expectEmit(true, true, false, true, address(arbitration));
    emit IArbitration.VoteCommitted(1, ALICE, commitment);
    vm.prank(ALICE);
    arbitration.commitVote(1, commitment);
    IArbitration.Vote memory vote = arbitration.getVote(1, ALICE);
    assertEq(vote.commitment, commitment);
    assertFalse(vote.revealed);
    assertEq(arbitration.getVoting(1).validVotes, 0);
    assertEq(arbitration.getVoting(1).invalidVotes, 0);
  }

  function test_OnlySelectedJurorsCanCommitAndReveal() public {
    address outsider = address(0xBAD);
    _register(outsider, 4 ether);
    // A stake lock by itself is not membership in this voting round.
    arbitration.lockJurorStake(1, outsider);
    vm.prank(outsider);
    vm.expectRevert(IArbitration.JurorNotOnPanel.selector);
    arbitration.commitVote(1, SALT);
    vm.warp(COMMIT_END);
    vm.prank(outsider);
    vm.expectRevert(IArbitration.JurorNotOnPanel.selector);
    arbitration.revealVote(1, true, SALT);
  }

  function test_EmptyAndReplacementCommitmentsRevert() public {
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.EmptyVoteCommitment.selector);
    arbitration.commitVote(1, bytes32(0));
    _commit(ALICE, true);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.VoteAlreadyCommitted.selector);
    arbitration.commitVote(1, SALT);
    assertEq(arbitration.getVote(1, ALICE).commitment, _commitment(1, ALICE, true, SALT));
  }

  function test_PhasesMeetExactlyAtCommitDeadline() public {
    vm.warp(COMMIT_END - 1);
    _commit(ALICE, true);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.NotRevealPeriod.selector);
    arbitration.revealVote(1, true, SALT);
    vm.warp(COMMIT_END);
    vm.prank(BOB);
    vm.expectRevert(IArbitration.CommitPeriodEnded.selector);
    arbitration.commitVote(1, SALT);
    vm.prank(ALICE);
    arbitration.revealVote(1, true, SALT);
    assertEq(arbitration.getVoting(1).validVotes, 1);
  }

  function test_RevealDeadlineIsExclusive() public {
    _commit(ALICE, false);
    _commit(BOB, true);
    vm.warp(REVEAL_END - 1);
    vm.prank(ALICE);
    arbitration.revealVote(1, false, SALT);
    vm.warp(REVEAL_END);
    vm.prank(BOB);
    vm.expectRevert(IArbitration.NotRevealPeriod.selector);
    arbitration.revealVote(1, true, SALT);
    assertFalse(arbitration.getVote(1, BOB).revealed);
    assertEq(arbitration.getVoting(1).invalidVotes, 1);
  }

  function test_RevealRequiresCommitAndCannotBeRepeated() public {
    _commit(ALICE, false);
    vm.warp(COMMIT_END);
    vm.prank(BOB);
    vm.expectRevert(IArbitration.VoteNotCommitted.selector);
    arbitration.revealVote(1, false, SALT);
    vm.expectEmit(true, true, false, true, address(arbitration));
    emit IArbitration.VoteRevealed(1, ALICE, false);
    vm.prank(ALICE);
    arbitration.revealVote(1, false, SALT);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.VoteAlreadyRevealed.selector);
    arbitration.revealVote(1, false, SALT);
    assertTrue(arbitration.getVote(1, ALICE).revealed);
    assertFalse(arbitration.getVote(1, ALICE).valid);
    assertEq(arbitration.getVoting(1).invalidVotes, 1);
  }

  function test_WrongVoteOrSaltCanBeRetriedWithCorrectPreimage() public {
    _commit(ALICE, true);
    vm.warp(COMMIT_END);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(1, false, SALT);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(1, true, bytes32(uint256(1)));
    assertFalse(arbitration.getVote(1, ALICE).revealed);
    assertEq(arbitration.getVoting(1).validVotes, 0);
    vm.prank(ALICE);
    arbitration.revealVote(1, true, SALT);
    assertEq(arbitration.getVoting(1).validVotes, 1);
  }

  function test_CopiedCommitmentCannotBeRevealedByAnotherJuror() public {
    bytes32 copied = _commitment(1, ALICE, true, SALT);
    vm.prank(BOB);
    arbitration.commitVote(1, copied);
    vm.warp(COMMIT_END);
    vm.prank(BOB);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(1, true, SALT);
    assertFalse(arbitration.getVote(1, BOB).revealed);
  }

  function test_DisputeDomainPreventsVoteReplay() public {
    arbitration.startVoting(2, 43, _panel(), COMMIT_END, REVEAL_END);
    bytes32 copied = _commitment(1, ALICE, true, SALT);
    vm.startPrank(ALICE);
    arbitration.commitVote(1, copied);
    arbitration.commitVote(2, copied);
    vm.warp(COMMIT_END);
    arbitration.revealVote(1, true, SALT);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(2, true, SALT);
    vm.stopPrank();
    assertEq(arbitration.getVoting(2).validVotes, 0);
  }

  function test_ContractAndChainDomainsPreventVoteReplay() public {
    vm.startPrank(ALICE);
    arbitration.commitVote(1, Commitments.vote(block.chainid, address(0xBAD), 1, ALICE, true, SALT));
    vm.stopPrank();
    vm.prank(BOB);
    arbitration.commitVote(1, Commitments.vote(block.chainid + 1, address(arbitration), 1, BOB, true, SALT));
    vm.warp(COMMIT_END);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(1, true, SALT);
    vm.prank(BOB);
    vm.expectRevert(IArbitration.VoteCommitmentMismatch.selector);
    arbitration.revealVote(1, true, SALT);
  }

  function test_HonestMajorityAndColludingMinorityAreTalliedEquallyPerJuror() public {
    _commit(ALICE, true);
    _commit(BOB, true);
    _commit(CAROL, false);
    vm.warp(COMMIT_END);
    _reveal(ALICE, true);
    _reveal(BOB, true);
    _reveal(CAROL, false);
    assertEq(arbitration.getVoting(1).validVotes, 2);
    assertEq(arbitration.getVoting(1).invalidVotes, 1);
    // The highest-stake juror still has one vote; selection weights belong to #8.
    assertEq(arbitration.getJuror(CAROL).stake, 3 ether);
  }

  function test_MissingRevealsDoNotInventVotesOrReleaseStake() public {
    _commit(ALICE, true);
    _commit(BOB, false);
    vm.warp(COMMIT_END);
    _reveal(ALICE, true);
    vm.warp(REVEAL_END);
    assertEq(arbitration.getVoting(1).validVotes, 1);
    assertEq(arbitration.getVoting(1).invalidVotes, 0);
    assertFalse(arbitration.getVote(1, BOB).revealed);
    assertFalse(arbitration.getVote(1, CAROL).revealed);
    vm.prank(ALICE);
    vm.expectRevert(IArbitration.StakeLocked.selector);
    arbitration.unstake(1 ether);
  }

  function test_ProductionDoesNotExposeVotingInitialization() public {
    Arbitration production = new Arbitration();
    (bool started, ) = address(production).call(
      abi.encodeCall(ArbitrationHarness.startVoting, (1, 42, _panel(), COMMIT_END, REVEAL_END))
    );
    assertFalse(started);
    vm.expectRevert(IArbitration.VotingNotStarted.selector);
    production.commitVote(1, SALT);
  }

  function testFuzz_VoteRoundTrip(bool valid, bytes32 salt, uint64 elapsed) public {
    bytes32 commitment = _commitment(1, ALICE, valid, salt);
    vm.prank(ALICE);
    arbitration.commitVote(1, commitment);
    vm.warp(bound(uint256(elapsed), COMMIT_END, REVEAL_END - 1));
    vm.prank(ALICE);
    arbitration.revealVote(1, valid, salt);
    IArbitration.Vote memory vote = arbitration.getVote(1, ALICE);
    assertTrue(vote.revealed);
    assertEq(vote.valid, valid);
    assertEq(arbitration.getVoting(1).validVotes, valid ? 1 : 0);
    assertEq(arbitration.getVoting(1).invalidVotes, valid ? 0 : 1);
  }

  function _register(address juror, uint256 amount) private {
    vm.deal(juror, amount);
    vm.startPrank(juror);
    arbitration.registerJuror();
    arbitration.stake{value: amount}();
    vm.stopPrank();
  }

  function _panel() private pure returns (address[] memory panel) {
    panel = new address[](3);
    panel[0] = ALICE;
    panel[1] = BOB;
    panel[2] = CAROL;
  }

  function _commitment(uint256 disputeId, address juror, bool valid, bytes32 salt) private view returns (bytes32) {
    return Commitments.vote(block.chainid, address(arbitration), disputeId, juror, valid, salt);
  }

  function _commit(address juror, bool valid) private {
    bytes32 commitment = _commitment(1, juror, valid, SALT);
    vm.prank(juror);
    arbitration.commitVote(1, commitment);
  }

  function _reveal(address juror, bool valid) private {
    vm.prank(juror);
    arbitration.revealVote(1, valid, SALT);
  }
}
