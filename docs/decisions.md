# ProofBounty — Decision Log

Every project decision is recorded here with date and rationale. The design itself is described in
[architecture.md](architecture.md).

**Rules**

- Decisions listed here are final until the team agrees to change them.
- To change a decision: do not edit the old entry. Add a new entry that references it, and mark the
  old one `Superseded by D-xx`. Update architecture.md and open-questions.md in the same change.
- New entries get the next free ID and the date the decision was made.

The entries dated 2026-11-15 are the initial set, recorded when the repository was set up. A
rationale of "—" means the team has not written one down yet.

## Scope and tooling

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-01 | 2026-11-15 | Targets are any system a company puts in scope (websites, APIs, applications, databases, infrastructure, smart contracts). The blockchain is used for the listing, escrow, commitments, payout rules, and arbitration. | Companies post bounties on the dApp and whitehats work on them; the platform contracts enforce the rules. |
| D-02 | 2026-11-15 | In a dispute, the company must provide a reproduction environment for the committed version of the target (D-11). If it does not, it loses the dispute. | Closed systems cannot be recreated by anyone else, so the burden lies with the party that controls the system. |
| D-03 | 2026-11-15 | Tooling is Hardhat 3 (TypeScript + Foundry-compatible Solidity tests). | One tool for contracts, tests, and frontend; Foundry-style PoCs from whitehats can still run. |
| D-04 | 2026-11-15 | Local Hardhat network for development; a public testnet for the demo. | Exact testnet is still open (see open-questions.md). |
| D-05 | 2026-11-15 | Documentation, code, and comments are in English. | — |

## Roles

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-06 | 2026-11-15 | Role names are **Company**, **Whitehat**, **Juror**, and **Platform contracts**, used consistently in docs and code. | Consistent vocabulary across four people and several AI tools. |
| D-07 | 2026-11-15 | ProofBounty's own contracts are always called "the platform contracts". | One fixed name for the contracts in docs and code. |
| D-08 | 2026-11-15 | Spam is prevented by a submission bond of 1% of the reward. The whitehat locks it by accepting the bounty on-chain, before messaging the company or committing a report. The commit uses this bond; it is lost if the report is invalid. A bond that was never used for a commit can be reclaimed once the bounty is closed or paid. The company does its own report screening. | Makes spam reports and unsolicited messages cost money without adding a screening party. A fixed share scales the bond with the reward. |

## Core mechanisms

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-09 | 2026-11-15 | Escrow: the company locks the full reward when posting. No withdrawal while submissions are pending, plus a notice period. | Prevents emptying the escrow right after receiving a report. |
| D-10 | 2026-11-15 | Commit-reveal for reports: the whitehat commits `hash(report + salt + whitehatAddress)` on-chain before disclosing anything. | Proves priority and content integrity. The salt prevents guessing; the address prevents front-running. |
| D-11 | 2026-11-15 | Version commitment: the bounty records a version hash for each target in scope (e.g. a source commit hash or a build / container image digest). Disputes are verified against exactly that version. | Later patches do not matter. |
| D-12 | 2026-11-15 | Known-issues commitment: the hash of the company's known-issues list is stored at bounty creation. | A "we already knew this" claim is only valid if backed by an earlier on-chain commitment. |
| D-13 | 2026-12-13 | Review reports in on-chain commit order. Each on-chain rejection opens the Whitehat's appeal window and immediately lets the next Whitehat reveal. Review continues during earlier appeals and arbitration. A later acceptance does not reopen an expired appeal. Keep the single reward in escrow until no earlier report can still win. The earliest valid report wins exactly once. A runnable PoC remains required. | Waiting for every dispute before reviewing the next report would add all dispute durations together. Separating review from payment preserves priority even when rulings arrive out of order. |
| D-14 | 2026-11-15 | Timeouts: if the company does not respond within the decision period, the reward is released to the whitehat automatically. | The company cannot stall after receiving the information. |
| D-15 | 2026-11-15 | Bonds: rejecting requires the company to post a bond and a reason; disputing requires the whitehat to post a bond. The losing side loses its bond. | Makes bad-faith rejections and bad-faith disputes cost money. |
| D-16 | 2026-11-25 | Each bounty has one fixed reward. A whitehat whose hint or partial solution is accepted can receive a part of it. | Keeps rulings and payouts simple while incomplete contributions still pay off. The mechanism is open (see open-questions.md). |
| D-17 | 2026-11-15 | KYC applies to every whitehat and is shown only as a placeholder in the dApp (buttons and information, no real check). The platform contracts store and check nothing about KYC. Privacy-preserving KYC (zero-knowledge credentials) is Future Work. | In a real deployment external services handle KYC; they are outside the scope of this project. |

## Metadata protection

Nothing is decided in this area yet. Uniform submissions and delayed payout are ideas under
evaluation (see open-questions.md).

## On-chain / off-chain

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-19 | 2026-11-15 | On-chain / off-chain split as listed in architecture.md Section 6. The report and PoC are never stored in plaintext on-chain. | Plaintext on a public chain would be a public zero-day disclosure. |
| D-20 | 2026-11-15 | Off-chain messages are encrypted with the recipient's public key and signed with the sender's wallet key. | The channel does not need to be trusted; signatures give non-repudiation. |
| D-21 | 2026-11-15 | Every message includes the hash of the previous message (hash chain). | Proves order and that nothing was removed. |
| D-22 | 2026-11-15 | The latest conversation hash is anchored on-chain as an extra field in state-transition transactions that happen anyway (reveal, reject, dispute). | Almost no extra cost. |
| D-38 | 2026-12-01 | For the demo, off-chain messages are delivered through a small relay server in the repository. It stores and returns the encrypted, signed messages of each conversation; clients verify them. | The channel does not need to be trusted (D-20, D-21). It runs with one command, without accounts or an external network, and sits behind an interface so that IPFS can replace it. |
| D-39 | 2026-12-01 | Each user derives an X25519 encryption key pair from a wallet signature of a fixed message; the key registry stores the 32-byte public key. Messages are encrypted with X25519 and XChaCha20-Poly1305 and signed as EIP-712 typed data; the EIP-712 digest is the message hash. | Wallets offer no usable encryption API. The derived key is the same on every device and needs no storage, and the message hash can be anchored on-chain as is (D-22). |

## Lifecycle and arbitration

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-23 | 2026-11-15 | Submission lifecycle: post + lock → acceptance (+ bond) → first message → commit → off-chain delivery + reveal → decision period (accept / reject / silence = auto-payout) → appeal period → arbitration → ruling executed, loser forfeits bond. | Information cannot be taken back, but money can be held: escrow + timeouts + bonds solve the fair exchange problem. |
| D-24 | 2026-11-15 | The arbitration system is built and tested as part of this project — not a mock, not an external service. Initial design inspired by Kleros and the UMA Optimistic Oracle. | It is the oracle for "is this vulnerability valid?" and the core of replacing the central authority. |
| D-25 | 2026-11-15 | Jurors register and stake tokens. A small odd-numbered panel is drawn per dispute, weighted by stake. **Superseded by D-40.** | Odd size avoids ties; stake gives jurors something to lose. |
| D-26 | 2026-11-15 | Evidence: the whitehat reveals report and PoC to the selected jurors (encrypted to their keys). Both parties can submit evidence and their signed message chain. | The on-chain hash proves it is the same report the company received. |
| D-27 | 2026-11-15 | Jurors verify by running the PoC in the reproduction environment provided by the company (D-02). | The PoC is checked against exactly the committed version. |
| D-28 | 2026-11-15 | Juror voting uses commit-reveal. | Jurors cannot copy each other. |
| D-29 | 2026-11-15 | Incentives (Schelling point): majority voters are rewarded from the losing party's bond and the arbitration fee; minority voters and non-revealing jurors lose part of their stake. **Superseded by D-41.** | Honest voting is the most profitable strategy. |
| D-30 | 2026-11-15 | To limit exposure of vulnerability details, disputes may be heard after the fix window. | Fewer people see an unpatched vulnerability. |
| D-31 | 2026-11-15 | Arbitration contracts are covered with unit, fuzz, and scenario tests (honest majority, colluding minority, non-revealing jurors, company never responding, etc.). | — |

## Contract interfaces

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-32 | 2026-11-24 | The contracts call each other through the interfaces in `contracts/interfaces/`. Interface changes are agreed with the owners of the calling contracts. | The four work areas can progress in parallel. |
| D-33 | 2026-11-25 | A ruling is a yes/no answer: the report is valid or invalid. | One clear question for the jurors. |
| D-34 | 2026-11-24 | In a dispute, both bonds move to the arbitration contract, which returns the winner's bond and pays the jurors. | One place distributes bonds and juror rewards (D-29). |
| D-35 | 2026-11-24 | Rewards, bonds, and juror stakes are paid in testnet ETH. | One asset, no token contract needed. |
| D-36 | 2026-11-24 | The report commitment is `keccak256(abi.encode(reportHash, salt, whitehat))` as in `contracts/shared/Commitments.sol`. | Contracts and dApp compute identical hashes. |
| D-37 | 2026-11-24 | Public encryption keys are published in an on-chain key registry. | A wallet address alone is not enough to encrypt to its owner. |

## Repository setup choices

Small, easily reversible choices made during repository setup. Not team decisions; change them
freely if the team prefers otherwise.

| ID | Date | Choice | Rationale |
| --- | --- | --- | --- |
| S-01 | 2026-11-15 | Hardhat template: `node:test` + viem (not Mocha + ethers). | Hardhat 3's default; viem is also the usual base for a modern dApp frontend. |
| S-02 | 2026-11-15 | Solidity 0.8.34, as set by the template. | Current compiler at setup time. |
| S-03 | 2026-11-24 | Contracts start as skeletons whose functions revert with `NotImplemented`; the owner of each contract fills them in. | Everything compiles from day one. |
| S-04 | 2026-11-15 | The template's Hardhat Ignition sample module was removed; `scripts/` is empty. Whether deployment uses Ignition modules or plain scripts is decided when deployment is first needed. | The agreed layout has `/scripts` for deployment. |
| S-05 | 2026-11-15 | The `sepolia` network entry in `hardhat.config.ts` is a template placeholder, not a testnet decision. | The demo testnet is an open question. |
| S-06 | 2026-11-25 | The dApp in `frontend/` uses React, Vite and TypeScript, with viem and wagmi for wallet and network access. It has its own `package.json`. | A static client-side app needs no server; viem is already used by the tests (S-01) and wagmi adds its React hooks. |
| S-07 | 2026-12-02 | Juror registration persists after full unstaking. Stakes use ETH (D-35); deposits and withdrawals must be nonzero. The registration pool is indexed, and stake locks are tracked per dispute and juror. The whole stake, including top-ups, remains locked until all active panel locks are released. Lock/unlock hooks are internal to `Arbitration`. | Keeps the staking foundation for #7 small and reusable by panel selection (#8) and settlement (#9 and later incentives). Persistent registration prevents duplicate pool entries; per-dispute locks prevent one panel from releasing another panel's stake. No external account gets lock/unlock authority. |
| S-08 | 2026-12-01 | The dApp is tested with Vitest (`npm test` in `frontend/`). | Vitest uses the Vite configuration of the dApp, so the tests need no separate build setup. |
| S-09 | 2026-12-01 | Contracts are deployed with Hardhat Ignition modules in `ignition/modules/` (`npm run deploy:local` deploys the key registry to the local node). | Ignition is already part of the template dependencies and records deployed addresses. |
| S-10 | 2026-12-04 | Prepare only the commit/reveal and test foundation of #9 while #8 and ruling policies await team discussion. Internal `_startVoting` accepts a selected odd panel and absolute deadlines, validates and locks the panel once. Commits are immutable and nonzero; phases are `[start, commitDeadline)` and `[commitDeadline, revealDeadline)`. Vote commitments encode `(chainId, arbitrationAddress, disputeId, juror, valid, salt)` with `abi.encode`. Store raw per-ballot reveal counts and records; keep stake locks until future settlement. | Allows independent testing without selecting a randomness method, fixed panel size, duration, quorum, missing-reveal or tie policy. Domain binding prevents copied vote preimages from working for another juror, dispute, contract or chain. The test harness alone exposes initialization; no existing cross-contract call signature changes. This is partial implementation of D-28, not completion of #9 or a team decision on rulings. |

## Arbitration MVP decisions

The following design inputs were explicitly accepted by the Arbitration owner on 2026-12-13.
They do not resolve the separate Submissions policy proposal or choose numerical economic inputs.
Cross-contract additions remain subject to the affected owners' review before merging (D-32).

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-40 | 2026-12-13 | Supersedes D-25: retain registration, testnet ETH staking and odd panels, but draw eligible jurors uniformly without replacement. Stake never weights selection. | Stake secures participation; selection power does not grow with stake. |
| D-41 | 2026-12-13 | Supersedes D-29: no stake or reputation penalty for vote direction, minority status or reversal by an upper level. Only missed commits/required reveals incur participation penalties, once per assignment. Completion fees are independent of vote direction; economic rates remain open. | Disagreement is not proof of misconduct; observable participation is enforceable. |
| D-42 | 2026-12-13 | Target an initial 30-person pool that can grow. Thirty registrations are not a prerequisite: the current panel needs enough eligible, collateralized jurors. Parties cannot judge their own case. | Registration count is not actual capacity. |
| D-43 | 2026-12-13 | Use three decision levels with 3/5/7 active seats. Levels 1/2 may be appealed; Level 3 has no further appeal. Preserve all earlier rulings. | Bounded escalation and independently reviewable history. |
| D-44 | 2026-12-13 | Replace only a nonparticipating active juror, preserving other commitments/reveals. Use precommitted standby participation and an additional 24-hour reveal window, with a finite replacement bound. | Avoid full-panel waste without allowing a new voter to choose after seeing reveals. |
| D-45 | 2026-12-13 | A selected juror or standby cannot be selected into another round of the same dispute, including appeals. Activation of that round's preselected standby is allowed. | Preserve independence across panels and prevent repeated influence. |
| D-46 | 2026-12-13 | Retain D-28 commit-reveal. All active seats must have valid votes before their majority produces a VALID/INVALID substantive ruling (D-33). | Missing participation is not a validity finding. |
| D-47 | 2026-12-13 | On bounded-process failure, Level 1 without a ruling closes administratively as ABORTED_NO_RULING; failed Levels 2/3 finalize the preceding valid ruling. Never translate administrative abort into INVALID. | Finite closure; prior-winner sabotage incentives are an accepted MVP limitation. |
| D-48 | 2026-12-13 | Supplement S-07 with independent per-dispute collateral reservations. One ETH amount cannot fully back multiple obligations. Preserve existing registration and withdrawal-lock behavior. | Prevent one penalty from consuming another case's collateral. |
| D-49 | 2026-12-13 | Escrow participation penalties separately by level/applicant until finality. A final winner receives the full relevant penalty; a loser receives a fraction. The fraction, residual recipient and no-ruling allocation remain open. | Conditional compensation without irreversible payments on provisional results. |
| D-50 | 2026-12-13 | Track objective participation faults and, if configured, temporary suspension. Reputation affects eligibility only; minority votes never count as faults. | Simple, auditable reliability without another voting-weight system. |
| D-51 | 2026-12-13 | Only finality permits economic settlement and bounty payout. Account each dispute once; retry failed ruling delivery separately. Keep D-34 party bonds separate from stake, fees, penalties and reward. | Prevent premature payout, duplicate settlement and callback-induced duplication. |
| D-52 | 2026-12-13 | Use an asynchronous authenticated randomness boundary, with local mocks clearly identified and a verifiable provider path for testnet. Freeze candidates before entropy and never reroll the same selection. | Reduce party control over panels without claiming juror anonymity or complete collusion resistance. |

## Arbitration implementation choices

| ID | Date | Choice | Rationale |
| --- | --- | --- | --- |
| S-11 | 2026-12-13 | **Superseded by D-53.** MVP replacement bound is one standby/promotion per level. Draw it together with active seats if an extra eligible juror exists; do not require a standby to form the ordinary panel. All selected addresses commit before reveals. | Small and testable bound; at most 18 selected people across all levels rather than 30 for full-panel retries. Two missing seats or a failed replacement use D-47. |
| S-12 | 2026-12-13 | Policy is deployer-configured once before disputes. No live defaults are supplied for collateral, fees, bond allocation recipients, compensation percentages, suspension or timings. Local tests/demo use explicitly illustrative inputs. | Implement independent foundations without silently settling open economic decisions or holding live funds awaiting a later choice. |
| S-13 | 2026-12-13 | BountyEscrow payout records a pull entitlement; claimReward transfers it. Preserve its existing public signatures and add the abort callback through a separate interface. New pending submissions invalidate an existing withdrawal notice. | Small real-contract integration; rejecting ETH must not prevent finality, and abort must not forfeit a bond as an invalidity finding. Affected owners review these additions before merge. |
| S-14 | 2026-12-13 | Use globally unique round IDs as the existing vote-commitment context; document voting API identifiers explicitly. Split reusable voting/staking and accounting into abstract source modules. Enable the Solidity optimizer in the local profile and assert deployed runtime is within EIP-170. | Preserve the working hash primitive and regression tests while supporting multiple panels without enlarging the deployed-contract graph unnecessarily. |

## Multiple replacement and local preview

| ID | Date | Decision | Rationale |
| --- | --- | --- | --- |
| D-53 | 2026-12-13 | Supersedes the single-reserve limit in S-11 and refines D-44: support up to 3/5/7 distinct precommitted reserves at Levels 1/2/3. Replace all missing original seats in one simultaneous wave; each promoted juror gets 24 hours. Collect commit and reveal gaps at original reveal expiry, preserving every valid prior vote. No second wave; failed replacements or insufficient reserves use D-47. | Owner explicitly requested multiple replacements without exposing new commitments to public reveal information. Full cohorts require up to 30 distinct jurors; registration count does not guarantee eligibility. |
| S-15 | 2026-12-13 | Use four Compose services: Hardhat, deployment watcher, Vite frontend on the existing port 3000, and relay. Local node has 33 public test accounts. Deploy/seed actual contracts and atomically publish addresses and compiled ABIs; verify Hardhat instance and deployed code before browser reads/writes. | One-command, reset-safe local preview without a new application backend, database or copied private keys. |

## Merge integration on 2026-12-28

| ID | Date | Choice | Rationale |
| --- | --- | --- | --- |
| S-16 | 2026-12-28 | Integrate !6, !8, !9 and !10 into !7, treating the accepted D-08/D-23 corrections and revised D-13 as the integration baseline. Acceptance locks `reward / 100`; commit consumes it without ETH. A valid reward candidate blocks new acceptances and permits reclaiming unused acceptance bonds. Retain !6 withdrawal controls, S-13 pull reward settlement and notice invalidation on a new pending report. | Reconcile the owners' existing implementations without changing commit priority or letting rejecting recipients block arbitration delivery. Keep the legacy listing `submissionBond` field for ABI compatibility pending the separate owner decision; it does not determine the acceptance charge. |
