# Arbitration MVP

This document describes the implemented integration branch, not a production security guarantee.
The project uses testnet ETH. Numeric policy values in tests and the local demo are fixtures, not
approved economic parameters. Configure the real deployment only after the team chooses them.

## Integration baseline

The original working tree was preserved in commit `788f34e` and a separate backup archive before
merging `origin/main` at `3b34f18`. Merge commit `95024cd` retains the upstream Submissions,
Escrow, KeyRegistry, frontend and relay, together with the local voting foundation. Upstream S-08
and S-09 remain unchanged; the local voting-foundation entry is now S-10.

Two upstream policy discrepancies remain open: Submissions queues reports although D-13 specifies
parallel handling, and escalates Company silence with zero party bonds although D-14 specifies
automatic payout. This implementation preserves the other owner's workflow. Integration tests
are evidence of implemented behavior, not approval of those policy changes.

## Modules and compatibility

- ArbitrationVoting retains the S-07 registration, ETH staking and withdrawal hooks and the S-10
  commit/reveal checks. The original harness tests remain applicable.
- ArbitrationAccounting adds immutable deployment policy, separate collateral reservations,
  participation faults, fee budgets, penalties and pull-payment credits.
- Arbitration manages selection, evidence readiness, panel seats, appeals, finality and callbacks.
- ChainlinkVrfProvider adapts VRF v2.5; MockRandomnessProvider is explicitly test/local only.
- BountyEscrow completes its existing pending/payout/withdrawal signatures. Payout establishes a
  claimable entitlement; claimReward transfers ETH separately. A rejecting recipient cannot block
  Submissions from applying the ruling. New submissions reset a withdrawal notice.
- Submissions adds onArbitrationAborted through a separate IArbitrationAbortReceiver extension.
  Existing ISubmissions signatures and the valid/invalid onRuling callback remain unchanged.
  Administrative abort returns the submission bond to its Whitehat and advances the existing queue.
  This additive integration and the Escrow implementation need their owners' review before merging.

Voting functions retain their ABI types, but their uint256 identifier is now explicitly roundId.
Clients must read getDispute(disputeId).roundId; they must not assume disputeId equals roundId.
Vote hashing remains keccak256(abi.encode(chainId, arbitrationAddress, roundId, juror, valid, salt)).
Round IDs are unique across the contract, so this preserves the existing domain-binding mechanism
without adding another encoding. getRound(roundId).disputeId and getVoting(roundId).submissionId
bind that ballot to its parent case and submission. Only linked Submissions can open a dispute.

## Policy and economics

configure is deployer-only and one-time. It requires a deployed randomness provider and key registry.
All disputes use that immutable policy. There are no live defaults for collateral, fees, bonds,
compensation percentages, residual recipients or timings. The policy must be set before accepting
funds through openDispute. Zero fees or zero percentages are explicit deployment inputs, not an
implicit decision made by this branch.

Policy contains minimumStake, caseCollateral, jurorFee, standbyFee, appealBond, selection/evidence/
commit/reveal/appeal durations, faultThreshold, suspensionPeriod, losingCompensationBps,
abortedCompensationBps, penaltyRemainderRecipient and forfeitedBondRecipient. Percentage inputs use
basis points in [0, 10000]. The team must choose ALL economic inputs and administrative-abort
allocation before public use. Initial party bond amounts still come from the bounty terms.

Ledgers are separate:

| Ledger | Owner / meaning |
| --- | --- |
| Juror.stake | Remaining juror funds after withdrawals and assessed participation penalties |
| reservedStake / allocatedStake | Encumbrances inside stake, not additional ETH liabilities |
| LevelAccount.penalty | Penalty escrow, segregated from stake until final allocation |
| Rejection/dispute/appeal bonds | Party obligations, independent of juror stake and fee budgets |
| Round.feeBudget | Prefunded participation and standby services |
| claimable | Final credits; paid only when the recipient calls claim |
| BountyEscrow.claimableRewards | Final reward entitlement, outside Arbitration |
| Submissions.claimableBonds | Submission-bond credits, outside Arbitration |

A case reserves exactly caseCollateral per selected juror/standby. That allocation is the maximum
participation penalty for that assignment. Top-ups do not enlarge an old allocation. The same ETH
cannot support two allocations: freeStake must cover each new one. Existing whole-balance withdrawal
locks are retained until all case locks end. Other active cases retain their collateral after a slash.
A minimum-stake shortfall or suspension affects new snapshots, not already reserved obligations.

Level 1 fees are sponsored separately by submissionId, before requestPanel. A funding slot cannot
be monopolized by a zero/dust deposit: a different sponsor must supply at least the existing budget
and the Level 1 fee; the previous unconsumed sponsor gets a pull refund. The sponsor may withdraw
unused funding. A missing fee budget cannot freeze the case: the selection deadline leads to fallback.
Appeals carry exactly levelFee(nextLevel) + appealBond. levelFee reserves n * jurorFee + standbyFee,
even if there is no standby; unused budget is refunded to its sponsor at finality.

A juror who completes a valid active reveal earns jurorFee, regardless of vote direction or panel
outcome. A standby that commits and incurs no participation fault earns standbyFee; if promoted and
successfully revealed it additionally earns jurorFee. A faulty participant earns no completion fee. An unused standby hash is not proven to have a valid
opening until activation; the standby service fee is therefore not a proof of substantive review.
Fees are allocated at finality. Their rates and budget funders remain deployment-policy questions.

On an ordinary final ruling the winner's initial bond is returned; the losing party's bond is credited
to the explicitly configured forfeitedBondRecipient. Appeal bonds are treated separately against the
final winner. Administrative Level 1 abort refunds both initial bonds. Submission-bond handling
remains with Submissions, with the abort extension described above.

For each level, its immutable applicant is the Level 1 Whitehat or the party that opened that appeal.
The unrelated caller of an automatic timeout is never a beneficiary. Each level keeps its own penalty
sum. At finality, a winning applicant gets 100% of that level's penalties. A losing applicant gets
losingCompensationBps; the remainder goes to penaltyRemainderRecipient. With no ruling,
abortedCompensationBps applies instead. The last two percentages and recipients are OPEN decisions;
example fixture values do not settle them. Historical penalty records remain readable after allocation;
dispute.accounted prevents them from being counted or paid twice.

## Selection and evidence

The initial pool target is 30, not a registration prerequisite or hard cap. Each level needs only
3, 5 or 7 eligible active seats. One additional standby is selected if available. A juror must be
registered, active, not temporarily suspended, have sufficient stake/free collateral and a 32-byte
registered key, not be either party and never have been selected earlier in the case. General
real-world conflicts and Sybil identities are not discoverable from addresses alone.

requestPanel freezes the full eligible candidate list and reserves each candidate's collateral BEFORE
requesting randomness. This temporarily consumes capacity in other disputes. On selection,
nonselected reservations are released. On selection failure, all candidates are released. All selected
addresses, including an unused standby, enter usedJurors permanently for that dispute.
Eligibility and key hashes are snapshots: a later key change, suspension or voluntary inactivity
cannot rewrite the entropy-dependent candidate set. Clients must retain the snapshotted public keys
and verify them against encryptionKeyHash. Activation of the preselected standby in its own round
is permitted; this is not selection into another round.

Anyone can materialize the panel from the one authenticated seed. Fisher-Yates sampling without
replacement and rejection sampling avoid stake weights and modulo bias. Selection is equal conditional
on the fixed eligible set and uniform provider entropy. A larger stake can fund more concurrent
assignments; it does not change probability within one eligible snapshot. No timestamp/blockhash
fallback exists. Late/duplicate/unknown provider callbacks cannot revive a failed case or replace a seed.

The Whitehat anchors a delivery-manifest hash, then EVERY selected juror and standby acknowledges
that exact manifest before voting starts. Off-chain clients must encrypt the report package to each
snapshotted key, privately open/check its report commitment, and apply D-02/D-27 to the reproduction
environment. An on-chain acknowledgment is not a proof of decryption, content availability or truth.
Both parties' substantive evidence can be included in the signed off-chain conversation.

If readiness is incomplete at evidencePeriod, fallback applies without a commit/reveal penalty.
A selected actor can therefore obstruct readiness without a stake slash: this is a documented MVP
limitation, not a new offense silently added to the permitted penalty rules. D-02 remains the rule
jurors apply when Company has not supplied the required reproduction environment; this branch does
not introduce a trusted on-chain oracle for off-chain environment reachability.

## Voting and replacement

Commit and reveal are separate explicit phases. Selected active jurors AND the standby commit once,
before commitDeadline. No active reveal is accepted until advanceRound closes the commit phase.
The standby cannot reveal while inactive. Hashes are immutable and use fresh secret salts in real use.

There is at most ONE replacement per level, using only that round's precommitted standby:

1. At commit expiry, record one fault per missing commitment, including a noncommitting standby.
2. If exactly one active seat missed commit and the standby committed, promote it before revealing.
3. If all active seats committed, reveal normally; a missing standby commit does not cancel them.
4. At reveal expiry, preserve every valid active vote and penalize only missing active reveals.
5. If exactly one seat is missing, the replacement is unused and standby committed, promote it.
6. Otherwise apply fallback. There is no fresh recruitment after reveals and no whole-panel retry.

Original seats keep their original reveal deadline. Only the promoted standby receives the extension.
Its deadline is max(originalRevealDeadline, activationTime) + 24 hours: timely reveal replacement gets
24 hours, commit replacement gets the original reveal window plus 24 hours, and late activation cannot
consume its full day. A single promotion sets that extension once; repeated calls cannot reset it.
advanceRound can be called at the original deadline to assess other seats while waiting for the standby.
A juror that never committed is not charged again for failing to reveal. A failed replacement is not
replaced a second time. Honest participants are never removed or slashed just because another fails.

A standby sees public reveals after its prior commitment, but cannot change that committed vote.
It can still strategically withhold; neither anonymity nor complete bribery resistance is claimed.
If all active seats have valid reveals, their odd-sized majority gives VALID or INVALID. Standby votes
never enlarge the majority threshold. Early completion is allowed once all active seats have revealed.

Capacity with one standby is 4 + 6 + 8 = 18 distinct selected jurors across all levels, including all
possible replacements; no replacement draws additional names. Without standbys, the active total is
15. Thirty registered addresses therefore leave 12 potential spares under ideal eligibility, but are
not a guarantee against exclusions, concurrent reservations, lack of funding or unavailable keys.
Two failed seats in the same level exceed the MVP replacement capacity and trigger fallback.

## Appeals, fallback and settlement

A complete Level 1/2 ruling is provisional until appealPeriod ends. Only the party adversely affected
by it may appeal. Level 2 uses 5 new active seats and Level 3 uses 7. Earlier voting and evidence
records remain stored. Level 3 is immediately final; it has no further appeal. Bounty reward rights
are not established during an appeal window or an active appeal.

Selection, funding and evidence timeouts, an unavailable provider, an absent standby, multiple missing
active seats or an exhausted replacement all terminate the failing level:

- No previous valid ruling (Level 1): AbortedNoRuling (the ABORTED_NO_RULING administrative state). No INVALID ruling/event is fabricated.
- Failed Level 2: finalize the last valid Level 1 ruling.
- Failed Level 3: finalize the last valid Level 2 ruling.

A previous winner can benefit from sabotaging an appeal. This fallback incentive is accepted as an
MVP limitation and must be discussed before use with meaningful value.

At finality, economic accounting occurs once, selected locks are released after penalties are recorded,
and all obligations become pull credits. deliverRuling separately calls onRuling for actual rulings
or onArbitrationAborted for administrative closure. A failed callback leaves delivered=false, can be
retried by anyone, and cannot repeat economic accounting. openDispute never synchronously calls back
into Submissions' guarded transaction. Correctly linked real contracts are tested end to end.

There is no arbitrary administrator ruling/payment override. A permanently mislinked or buggy immutable
recipient still needs a future explicitly agreed recovery design; retry handles temporary failure,
not arbitrary permanent bugs. Finality and timeout execution also require someone to send transactions.
There is no claim of automatic execution without keepers/users or of progress while the chain is down.

## Reputation and accepted limits

faultCount starts at zero and increases once for each objectively missed commit or required reveal.
At configured faultThreshold, temporary suspension lasts suspensionPeriod; repeated faults can extend
it. Expiry restores eligibility, not history. There is no majority-based fault, permanent ban, reputation
selection weight or complex recovery economy. Existing duties remain enforceable during suspension.

Other accepted limits:

- Open address registration is not Sybil-resistant; use an operationally vetted demo cohort.
- Random selection prevents direct party nomination, not post-selection bribery or collusion.
- A winning applicant and faulty juror can recycle the penalty inside their coalition; random selection
  and faults do not make that strategy economically impossible. Testnet ETH does not prove deterrence.
- Candidate scanning/reservation is linear in registered pool size, suitable for the small demo pool;
  unrestricted registry growth can make requestPanel impractical. Timeout still refunds case funds.
- Up to 18 selected people can learn a report; learned plaintext cannot be revoked on appeal.
- The relay, key derivation and delivery signer retain the upstream documented trust/availability limits.
- Production testnet addresses, subscription funding, confirmations, callback gas and live VRF behavior
  have not been verified by the local coordinator-stub tests.

## Running and reviewing

- npm test: Solidity unit/fuzz, real-contract integration, and viem deployment/payout test.
- npx tsc --noEmit: root TypeScript check after compilation.
- npm run demo:arbitration: isolated local real-contract Level 1 flow; refuses a non-31337 chain.
  The demo mocks randomness and acknowledges synthetic evidence: it does not execute a PoC or prove
  encrypted report delivery. It asserts deployment fits EIP-170 and shows reward entitlement/claim.
- npm run test:relay: the upstream relay tests.
- In frontend/: npm run typecheck, npm test, npm run build.

The normal integration uses actual BountyEscrow, Submissions, Arbitration and KeyRegistry, not their
settlement mocks. Tests also cover all appeal sizes, single-seat replacement, full replacement time,
missing commits/reveals, minority protection, per-level compensation, independent collateral,
suspension, access control, entropy replay, callback retry and accounting conservation after faults.
The frontend messaging UI is retained; an Arbitration juror/appeal dashboard is not implemented here.

## Local verification on 2026-12-13

| Check | Result |
| --- | --- |
| Immediately after Git integration | 94 root tests passed; root TypeScript check passed |
| Final root suite | 131 passed: 128 Solidity cases (including 256-run fuzz cases), 3 node:test cases |
| Root TypeScript | npx tsc --noEmit passed |
| Existing frontend | TypeScript passed; 22 Vitest tests passed; production build passed |
| Existing relay | 7 node:test cases passed with localhost access |
| Local real-contract demo | Passed: no early reward, final 1 ETH entitlement, successful claim |
| Arbitration deployed runtime | 22,730 bytes, below the 24,576-byte EIP-170 limit |
| Original local work preservation | All 10 backup-manifest files match commit 788f34e |

Initial sandbox cache/network restrictions required rerunning permitted checks with access. Frontend
packages were installed from its existing lockfile; dependency versions were not changed. Its existing
npm audit warnings and Vite chunk-size warning were not treated as an Arbitration implementation fix.
An intermediate concurrent-case test incorrectly committed after its deadline; the corrected concurrent
schedule now passes. No final test failure remains. Live testnet/VRF, real encrypted PoC delivery and
an independent security audit have not been performed. These local results do not assert otherwise.
