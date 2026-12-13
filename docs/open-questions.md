# ProofBounty — Open Questions

Unresolved design items. When one is resolved: remove it here, add an entry to
[decisions.md](decisions.md) with date and rationale, and update
[architecture.md](architecture.md) — all in the same change.

Who works on what is tracked in GitLab, not here.

## Partial rewards

Decided (D-16): a whitehat whose hint (an incomplete lead) or partial solution is accepted can
receive a part of the reward. The team member who takes up this topic works out the mechanism.

- How are hints and partial solutions submitted, and how do they differ from a full report?
- Who accepts them, and can a rejection be disputed?
- How is a contribution linked to the final report, and how is its benefit proven?
- How large is the part, who sets it, and is it fixed when the bounty is posted?
- Does it come out of the fixed reward? If so, what does the final reporter receive?
- When is it paid, and what happens if no full report follows or several contributions exist?
- What happens to it when the company stays silent or goes to arbitration, where a ruling is
  valid / invalid (D-33)?
- How is splitting one finding into several contributions prevented?
- Interface impact: `payout` currently pays the whole reward and closes the bounty.

## Metadata protection

How do we keep per-submission information from signaling that an unpatched vulnerability exists?
(Background: architecture.md Section 5.)

Ideas under evaluation:

- **Uniform submissions** — every submission looks the same on-chain (commitment hash + the same
  fixed bond).
- **Delayed payout** — pay after the company's "fix deployed" signal or after a maximum fix
  window, whichever comes first.

Known gaps:

- Delayed payout makes whitehats wait for their money.
- The company's "fix deployed" signal is itself a visible signal.
- The timing of accept / reject transactions can leak information.
- A well-known whitehat address submitting to a bounty is a signal on its own (reputation vs.
  privacy trade-off).

## Network

- Exact demo testnet (or L2 testnet).

## Parameters

- Concrete durations: decision period, appeal period, withdrawal notice period, maximum fix window.
- Bond amounts: submission bond, rejection bond, dispute bond.

## Arbitration deployment policy and remaining work

Implemented design and accepted limitations: [arbitration-mvp.md](arbitration-mvp.md).

- Choose minimumStake, per-case collateral and economic penalty exposure before public use.
- Choose jurorFee, standbyFee, appealBond and who sponsors initial arbitration, especially the
  zero-party-bond Company-timeout path. Participation-completion fees currently have no live defaults.
- Choose losingCompensationBps and penaltyRemainderRecipient. Choose administrative no-ruling
  compensation separately (abortedCompensationBps); do not silently treat an abort as a loss.
- Choose forfeitedBondRecipient, and confirm the D-34 integration with Submissions' submission bond.
- Choose selection/evidence/commit/reveal/appeal durations, faultThreshold and suspensionPeriod.
  The additional standby reveal extension is already 24 hours; one simultaneous wave with up to 3/5/7 promotions is the MVP bound (D-53).
- Review the additive onArbitrationAborted callback and completed Escrow implementation with owners
  before merge. Agree on any recovery for permanent misdeployment/immutable callback bugs; current
  delivery retries handle temporary failure and preserve exactly-once economic accounting.
- Pick the public testnet and verify/fund the VRF v2.5 coordinator/subscription, confirmations and
  callback gas there. Adapter stub tests are not live service/proof-verifier validation.
- Agree on a vetted demo cohort, off-chain conflicts and competence checks. Open registration is not
  Sybil-resistant; no address-based mechanism proves real-world independence.
- Complete juror-facing evidence delivery, key-history retention and an Arbitration/appeal UI. Current
  manifest acknowledgments do not prove decryption/availability, and a withheld acknowledgment causes
  bounded fallback without a commit/reveal penalty. D-02 enforcement for unreachable/wrong environments
  remains a juror/evidence protocol question, not an implemented external reachability oracle.
- Document operator/keeper responsibility for advancing phases. Linear candidate scanning is an MVP
  tradeoff for a small pool; larger or adversarial registration requires further bounded processing.
- Retain the accepted collusion and previous-winner sabotage limitations; do not market the MVP as
  anonymous or economically attack-proof merely because selection is random.

## Off-chain and frontend

- Frontend scope for the demo.

## Reproduction environment and target versions

Details of D-02, D-11, and D-27. Not yet discussed by the team.

- **Form and access:** what is a reproduction environment concretely (hosted staging instance,
  container image, ...), and how do the jurors get access to it?
- **Binding to the version hash:** who checks that the provided environment really is the committed
  version, and how — especially for closed-source systems, where nobody else can rebuild it?
- **Deadline:** how long does the company have to provide the environment, and what exactly counts
  as "not provided" (unreachable, incomplete, wrong version)?
- **What whitehats test against:** the company's live system, or an environment the company
  provides up front? How does the bounty state what testing is authorized?
- **Juror competence:** jurors must be able to run a PoC against arbitrary kinds of systems. Is
  that realistic for a staked, randomly drawn panel?
- **Demo target:** which example system (and reproduction environment) do we use for the demo?

## Raised during repository setup (not yet discussed by the team)

Gaps noticed while writing the docs. They are listed here so nobody fills them in silently.

- **Where do forfeited bonds go?** A lost submission bond (invalid report, no dispute) — to the
  company, a platform treasury, or burned? And is the company's rejection bond returned in full
  if the whitehat does not dispute?
- **Who decides that a submission bond is lost?** If the company's rejection alone forfeits it,
  the whitehat's only remedy is a dispute; confirm this is intended.

## Raised while writing the interfaces (not yet discussed by the team)

- **Silence (D-14).** Who is paid when the company stays silent on several reports? How is an invalid
  report kept from collecting the reward this way?
- **Reveal deadline.** A whitehat who commits and never delivers would block the withdrawal. The
  interface has a `revealPeriod` for this; confirm it and decide what happens to the bond.
- **Other pending submissions.** What happens to them, and to their bonds, once the bounty has paid?
- **Order of payouts.** Can a later report be paid while an earlier one is still open or in dispute?

## Raised while setting up the dApp (not yet discussed by the team)

- **Bounty texts.** The contract stores hashes only. Where do the bounty title, scope and
  target version identifiers live so that whitehats can read them?
- **Encoding of the bounty hashes.** How are scope, target versions and known issues turned into
  hashes? The mock form uses keccak256 of the UTF-8 text.
- **Known-issues secrecy.** The hash of a short known-issues list can be guessed by trial hashing.
  Does it need a salt?

## Raised while building the messaging prototype (not yet discussed by the team)

- **Withheld messages.** The relay can hold back messages. Messages after the last anchored
  conversation hash can be dropped without anyone noticing. Who runs the relay in the demo?
- **Blocked threads.** The relay checks no signatures, so anyone can append a message to a thread
  and block it for the participants. Should the relay verify signatures and participants?
- **Key derivation.** The derived key depends on deterministic wallet signatures, and a site that
  gets a user to sign the same message learns the key. Is this acceptable for the demo?

## Integration policy discrepancies (2026-12-13)

- Current Submissions implements a head-of-queue workflow, while D-13 specifies parallel report handling. The implementation and `submissions-proposal.md` are preserved pending team agreement; Arbitration integration does not approve a change to D-13.
- Current Submissions opens a zero-party-bond dispute on Company silence, while D-14 specifies automatic payout. Agree on the policy and jury funding before public deployment; this integration preserves both the existing decision and the other owner's implementation.
- The local voting foundation entry was renumbered from S-08 to S-10 during integration: upstream S-08 (frontend tests) and S-09 (Ignition deployment) retain their IDs and content.

## Local preview follow-up

- Juror/dispute/commit/reveal/appeal screens are not implemented. Future commitment UI must retain
  a cryptographically random salt, vote and full chain/contract/round/juror context in a recoverable,
  encrypted user-controlled record BEFORE sending commit. Losing that record prevents reveal.
- The frontend now reads/creates real local bounties; title/scope text remains local manifest/browser
  metadata checked against the on-chain scope hash, not a new shared metadata-storage decision.
- Docker uses mock randomness and illustrative economic inputs only. The runtime manifest contains
  public deployment information, never wallet keys or production access credentials.
