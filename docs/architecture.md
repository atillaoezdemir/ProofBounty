# ProofBounty — Architecture

This document describes what ProofBounty is, what it covers, and how its mechanisms work.
Decisions and their rationale are logged in [decisions.md](decisions.md); unresolved items are in
[open-questions.md](open-questions.md). Where this document says "open", the linked entry in
open-questions.md is the place to look.

Terms are explained briefly where they first appear.

## 1. Vision

Companies need security vulnerabilities in their systems found and fixed quickly. Hackathons,
bootcamps, and centralized bug bounty platforms are costly and require trusting an intermediary.
Ethical hackers, on the other side, have no guarantee that they will be paid once they have
disclosed a vulnerability.

ProofBounty connects companies directly with ethical hackers. Bounties with predefined rewards
are posted on-chain. The blockchain protects the hacker's rights and replaces a single central
authority with transparent, rule-based mechanisms. It also creates a freelance market for security
researchers.

**Core framing** (use this in docs and presentations):

> We do not eliminate the intermediary entirely; we replace one party's arbitrary decision with a
> mechanism whose rules are visible to everyone.

## 2. Scope

- **Targets: any system a company puts in scope** — websites, APIs, applications, databases,
  infrastructure, smart contracts.
- **What the blockchain is used for:** the bounty listing, the escrow, the report commitments, the
  payout rules, and the arbitration. The systems being tested are normally off-chain.
- **Verification:** a report must contain a *PoC* (proof of concept — runnable exploit code or
  exact reproducible steps that demonstrate the vulnerability). In a dispute, the PoC is run in a
  *reproduction environment* — a running copy of the target at the version committed in the
  bounty — which the company must provide (Sections 4.3 and 8).
- **Tooling:** Hardhat 3 with TypeScript and Foundry-compatible Solidity tests.
- **Network:** local Hardhat network for development; a public testnet for the demo (which one is
  open).
- **Language:** English for documentation, code, and comments.

## 3. Roles

These names are final. Use them consistently in docs and code (function, event, and variable
names).

| Role | Description |
| --- | --- |
| **Company** | The organization that posts a bounty, defines scope and reward, locks the reward in escrow, and evaluates reports. The company does its own report screening. |
| **Whitehat** | The ethical hacker / security researcher who finds a vulnerability, commits the report hash on-chain, delivers the encrypted report, and receives the reward. |
| **Juror** | A registered, staked member of the platform's own arbitration system. Only involved in disputes. Several jurors form a *panel* for each dispute. |
| **Platform contracts** | ProofBounty's own contracts: the neutral vault and rule engine that enforce everything. |

Naming rule: ProofBounty's own contracts are always called **"the platform contracts"**.

## 4. Core mechanisms

### 4.1 Escrow

*Escrow* means funds are held by a neutral party — here, the platform contracts — until predefined
conditions are met. The company locks the **full reward** when posting a bounty. Each bounty
has one fixed reward. Funds cannot be withdrawn while submissions are pending, plus a notice period.
This prevents a company from emptying the escrow right after receiving a report.

### 4.2 Commit-reveal for reports

A *hash* is a short, fixed-size fingerprint of data: the same input always gives the same hash, but
the input cannot be recovered from the hash, and any change to the input changes the hash.
*Commit-reveal* is a two-step scheme built on this: first publish only the hash of a value (commit),
later disclose the value itself (reveal); anyone can check that the revealed value matches the
earlier commitment.

Before disclosing anything, the whitehat writes on-chain:

```
hash(report + salt + whitehatAddress)
```

The exact encoding is in `contracts/shared/Commitments.sol`.

- This proves **priority** (who committed first) and **content integrity** (the report cannot be
  changed afterwards).
- The *salt* (a secret random value) prevents others from guessing the report content by trial
  hashing.
- Including the whitehat's address prevents *front-running* (someone seeing the pending transaction
  and submitting the same commitment first under their own address).

### 4.3 Version commitment

The bounty records a *version hash* for each target in scope: a hash that pins the exact version
of the system the bounty refers to (for example a source commit hash or a build / container image
digest). Disputes are verified against exactly that version, so later patches do not matter.

Because the targets are normally closed, off-chain systems, nobody but the company can recreate
that version. The company must therefore provide a reproduction environment for the committed
version when a dispute is opened. **If the company does not provide the environment, it loses the
dispute.** How the environment is delivered and how it is tied to the version hash is open.

### 4.4 Known-issues commitment

The hash of the company's known-issues list is stored at bounty creation. A "we already knew this"
claim is only valid if it is backed by this earlier on-chain commitment.

### 4.5 Report review and reward priority

The Company reviews reports in on-chain commit order (D-13). Each Whitehat
reveals only when their turn opens. A valid report must include a runnable PoC. The platform
records each rejection on-chain and starts two independent periods at that point.

- The rejected Whitehat can dispute during their appeal period, even after review has moved on.
- The next Whitehat gets their full reveal period immediately. The Company can review and
  accept that report while an earlier appeal window is open or arbitration is pending.

**The first valid report wins.** Acceptance records a valid report. The reward stays locked
while an earlier report could still win, including during its appeal window and any resulting
arbitration. Once priority is settled, the earliest valid report by commit order receives the
single reward exactly once. The order of rulings cannot change priority. A later acceptance
does not give a new appeal window to someone whose deadline expired.

For two reports A and B committed in that order, suppose the Company rejects A and accepts B.

| Status of A | Reward |
| --- | --- |
| Appeal window open or dispute unresolved | Remains in escrow |
| Timely dispute ends with a final valid ruling | A wins |
| Appeal expires without a dispute or the final ruling is invalid | B wins |

Partial rewards for hints and incomplete solutions are a separate topic (Section 4.8).

### 4.6 Timeouts

If the company does not respond within the decision period, the reward is released to the whitehat
automatically under D-14, subject to the priority rule in Section 4.5. The treatment of Company
silence in the current implementation is tracked in [open-questions.md](open-questions.md).

### 4.7 Bonds

A *bond* is a deposit that a party loses if it turns out to be wrong, and gets back otherwise. It
makes bad-faith actions cost money.

- **Submission bond:** 1% of the reward, locked by the whitehat when accepting a bounty. Acceptance
  comes before the first message to the company and before each commit. The commit uses the bond; it
  is lost if the report is invalid. A bond that was never used for a commit can be reclaimed once
  the bounty is closed or has a valid reward candidate. New acceptances stop at that point. This is the spam protection.
- **Rejection bond:** rejecting a report requires the company to post a bond and a reason.
- **Dispute bond:** disputing a rejection requires the whitehat to post a bond.
- In a dispute, both bonds move to the arbitration contract. The losing side loses its bond; the
  winner's bond is returned.

### 4.8 Partial rewards

A whitehat whose hint or partial solution is accepted can receive a part of the reward. The
mechanism is open.

### 4.9 Simulated KYC

*KYC* ("know your customer") is identity verification, typically including a sanctions check. Every
whitehat goes through it. In a real deployment, external services would do this. In this project
the dApp only shows placeholder buttons and information for it; the platform contracts store and
check nothing about KYC.

## 5. Metadata protection (open)

Publicly listed bounties are not the problem: listings are public on existing platforms too and do
not imply that a vulnerability exists. The leak is **per-submission information**. "A
report was just accepted for company X" tells attackers that a real, unpatched bug exists within a
known scope, which narrows their search.

This problem is not solved yet.

**Ideas under evaluation (open — not decided)**

- **Uniform submissions:** every submission looks the same on-chain — a commitment hash plus the
  same fixed submission bond. No category is visible at submission time. Since many
  submissions are invalid, a single submission event carries little information.
- **Delayed payout:** the payout happens after the company signals that the fix is deployed, or
  automatically after a maximum fix window — whichever comes first.

Known gaps in these ideas are listed in [open-questions.md](open-questions.md).

## 6. On-chain vs. off-chain

**On-chain**

- Bounty metadata: company address, reward, deadlines
- Scope hash
- Target version hash(es)
- Known-issues hash
- Escrowed funds
- Bounty acceptances: whitehat address and locked bond
- Report commitments with timestamps
- Submission state: submitted / revealed / accepted / rejected / disputed / paid
- Rejection reasons (as hash)
- Payments
- Arbitration data: stakes, vote commitments, rulings
- Public encryption keys
- Reputation counters

**Off-chain**

- The vulnerability report and the PoC code. These are never stored in plaintext on a public
  chain — that would be a public *zero-day* disclosure (publishing a vulnerability for which no fix
  exists yet).
- Identity data
- Large files
- Messages

### Off-chain messaging

- Reports and messages travel encrypted with the recipient's public key. The channel does not need
  to be trusted, because hashes and signatures guarantee integrity.
- Every message is signed with the sender's wallet key (*non-repudiation*: the sender cannot later
  deny having sent it).
- Every message includes the hash of the previous message. This *hash chain* proves the order of
  messages and that nothing was removed.
- The latest conversation hash is anchored on-chain as an extra field in state-transition
  transactions that happen anyway (reveal, reject, dispute) — at almost no extra cost.

- For the demo, a small relay server stores and returns the encrypted, signed messages of each
  conversation. It cannot read them, and clients detect any change it makes.
- Each user derives an X25519 encryption key pair from a wallet signature of a fixed message and
  publishes the public key in the key registry. Messages are encrypted with X25519 and
  XChaCha20-Poly1305 and signed as EIP-712 typed data.

## 7. Submission lifecycle

1. The Company posts a bounty and locks the reward. Before the first message and each commit,
   the Whitehat accepts the bounty and locks 1% of the reward. The commit consumes that bond.
   On-chain commit order determines priority.
2. When a report's turn opens, the Whitehat delivers it encrypted off-chain and registers the
   reveal on-chain. This starts the Company's decision period.
3. The Company can accept the report or reject it with a bond and a reason. Section 4.6
   covers silence.
4. Rejection starts the next report's reveal period immediately. The rejected Whitehat
   retains their own appeal deadline and may post a dispute bond to open arbitration
   (Section 8). Several disputes can proceed independently.
5. The platform applies each final ruling once and settles the dispute bonds. It releases
   the bounty reward only when the winner is known under Section 4.5.

```
Report A   reveal -> rejection -> appeal window -> dispute -> final ruling
                         |
Report B                 +------> reveal -> acceptance -> wait for A's outcome
Reward     locked --------------------------------------> one winner by priority
```

Submissions implements D-13: rejection advances review immediately while earlier appeals remain open.

**Key insight:** information cannot be taken back, but money can be held. Escrow, timeouts, and
bonds solve the *fair exchange problem* (two parties who do not trust each other each want the
other to deliver first). The arbitration system acts as the oracle for the question "is this
vulnerability valid?".

The *oracle problem*: a smart contract can only see data that is on the blockchain. It cannot know
by itself whether a statement about the outside world — here, "this report describes a real
vulnerability" — is true. An *oracle* is whatever mechanism brings that answer on-chain; the hard
part is making it trustworthy.

## 8. Arbitration

The implemented Arbitration MVP uses the platform's own registered, ETH-staked jurors. It retains
commit-reveal (D-28) and yes/no substantive rulings (D-33), but supersedes stake-weighted selection
and minority slashing. The complete implementation, policy inputs, API, limitations and local demo
are described in [arbitration-mvp.md](arbitration-mvp.md).

- **Pool and selection:** target 30 initial jurors, expandable; only enough eligible jurors for the
  current panel are required. Uniform selection without replacement uses provider-verified entropy.
  Stake controls collateral eligibility, never selection weight. Parties and all previously selected
  jurors/standbys in this dispute are excluded. Candidates and collateral are frozen before entropy.
- **Levels:** 3, 5 and 7 active seats. Levels 1 and 2 have an appeal window; Level 3 is final.
  Intermediate rulings and all earlier rounds remain readable. Only the adversely affected party
  may appeal, posting the configured next-level funding.
- **Evidence:** the Whitehat anchors a delivery-manifest hash; active jurors and the standby acknowledge
  the exact manifest before voting. Reports/PoCs stay encrypted off-chain to snapshotted keys (D-26).
  Jurors privately verify commitment identity and apply D-02/D-27 to the reproduction environment.
  Acknowledgments do not cryptographically prove delivery, decryption or environment availability.
- **Voting:** every active seat must complete one immutable commit and valid reveal. Each juror has
  one vote. A majority exists only when every active seat is filled with a valid vote.
- **Replacement:** up to 3/5/7 preselected standbys per level, committing before any active reveal.
  All faulty active seats are replaced together in one bounded wave after original reveal expiry,
  collecting both commit and reveal omissions. Valid participation stays intact; each replacement gets
  24 hours. Original jurors keep their original deadline. There is no second wave or recruitment after
  public reveals. Maximum selected cohort with reserves is 6+10+14=30.
- **Stake and penalties:** the S-07 registration and whole-balance withdrawal locks remain. Each case
  separately reserves its participation collateral; top-ups do not enlarge an old penalty. Missing
  commits/required reveals cause one behavior-based fault and move that allocation to penalty escrow.
  Minority votes and reversal on appeal never cause juror slashing or reputation faults.
- **Compensation and fees:** per-level applicants and penalties are distinct. At finality, a winning
  applicant receives the full relevant penalty; a loser receives a configured fraction. The fraction,
  abort allocation, recipients and fee amounts remain open deployment-policy choices, not defaults.
  Fees depend on completed participation, not vote direction. All fee, bond, stake, penalty and bounty
  reward ledgers remain separate. Policy is configured once before opening disputes.
- **Fallback:** an unsuccessful Level 1 with no ruling closes as AbortedNoRuling. Failed Levels 2/3
  finalize the previous valid ruling. Funding, selection and evidence have finite timeout paths.
  A bounded replacement cannot restart indefinitely. Prior-winner sabotage and juror/party collusion
  are accepted and documented MVP limitations.
- **Finality:** no reward payout during appeal windows or active appeals. Final economic accounting is
  idempotent and uses pull credits. Callback delivery is separately retryable. Administrative abort
  uses an additive Submissions callback, never onRuling(false). BountyEscrow records final claimable
  reward entitlements so rejecting ETH cannot obstruct ruling delivery.
- **Reputation:** objective missed duties increment faultCount; a configured threshold temporarily
  suspends new eligibility. Fault history does not weight selection and does not change current duties.

The local demo uses an explicitly insecure mock provider. The VRF v2.5 adapter fixes and authenticates
its coordinator and stores entropy before a separate delivery transaction. A public testnet, live
subscription and provider validation remain outstanding.

**Integration discrepancy:** Sections 4.5/4.6 and D-13/D-14 still describe the existing team decisions.
Submissions implements D-13 review priority but escalates Company silence to arbitration.
This branch preserves that implementation and records the discrepancy in open-questions.md; it does
not silently replace those team decisions.

Local services, real frontend integration and restart-safe deployment are described in
[local-development.md](local-development.md).

## 9. Future work

- **Privacy-preserving KYC** via zero-knowledge credentials (proving "I am verified" without
  revealing who you are).

## 10. Reference platforms

For research and differentiation: HackerOne and Bugcrowd (centralized bug bounty platforms for
company systems, where the platform or the company decides), and the Web3 platforms Immunefi,
Code4rena, HackenProof, and Sherlock (three-tier dispute system with UMA as the final instance).
Even the platforms that pay on-chain still rely on a central team or committee for validation —
which is the part ProofBounty replaces with a visible mechanism.
