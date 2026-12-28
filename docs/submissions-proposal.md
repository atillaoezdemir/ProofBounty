# Submission lifecycle proposal for issues #4–#6

This draft reflects the original implementation in !4. **D-13** now replaces
the review and payout order in the table below. Rejection immediately opens the next reveal
window. Earlier appeals continue independently, and only the earliest valid report can receive
the reward once priority is settled. See [architecture, Section 4.5](architecture.md#45-report-review-and-reward-priority)
and issue #6 for the updated requirements.

## Original state transitions in !4

| Trigger | Who can call | Result |
| --- | --- | --- |
| Accept the bounty and lock 1% of the reward as the submission bond | Whitehat | Allow messages to the Company and one commit. An unused bond can be reclaimed via reclaimAcceptanceBond and claimBonds once the bounty is closed or paid. |
| Commit the hash of the complete report package using the locked bond | Whitehat | Enter the bounty's queue in on-chain transaction order. The first entry becomes the head immediately. |
| Open the reveal window on entry to the head | Submissions contract | Give the head the full listing-defined reveal period. Other entries have no active deadline. |
| Register signed proof of encrypted delivery during the reveal window | Head Whitehat | Anchor the delivery, then start the listing-defined company decision period. |
| Accept during the decision period | Company | Settle the one reward to the head and close the bounty. Any waiting Whitehat can recover their submission bond via finalize and claimBonds. |
| Reject with a reason and the rejection bond during the decision period | Company | Open the head's listing-defined appeal window. |
| Appeal the rejection with a dispute bond | Head Whitehat | Forward the rejection and dispute bonds to Arbitration. Keep this submission at the head. |
| Finalize after the Company decision period expires | Anyone | Open arbitration with zero rejection and dispute bonds. Keep the reward locked and the report at the head. |
| Finalize an expired reveal or unappealed rejection | Anyone | Close that submission and give the next Whitehat a full reveal window. |
| Return the panel's valid or invalid ruling | Arbitration contract | On valid, settle the reward and close the bounty. On invalid, close this submission and activate the next. |

The deadline belongs to the current stage. Its action is allowed through the recorded timestamp.
Expiry can be finalized from the following timestamp. Finalization needs a transaction, which
anyone can submit. Bounty terms can vary by listing. The same listing terms apply to each head.

## Delivery receipt and commitment

The client hashes the exact bytes of a single report package that includes the report and its
attachments. Commit to `Commitments.report(keccak256(packageBytes), salt, whitehat)` with a
fresh random salt. Save the original package and salt for private disclosure. Repacking or
changing the bytes requires a new commitment and queue position.

When its reveal window opens, the Whitehat delivers the encrypted package and commitment
opening to the company via the secure messaging channel. The delivery service attests that the
ciphertext has been made available to the intended recipient. It uses its own signing key and
must verify the destination and delivery conditions before signing. It has no need for the
plaintext or salt. The company or jury recomputes the commitment after obtaining the package
and verifies the contents against the listing scope before accepting it.

The receipt is EIP-712 typed data. Domain fields are `name = "ProofBounty"`,
`version = "1"`, `chainId` and `verifyingContract` (the Submissions address).
The primary type is
`DeliveryReceipt(uint256 submissionId,bytes32 commitment,bytes32 conversationHash,bytes32 ciphertextHash)`.
Sign the exact latest conversation hash and hash of the delivered ciphertext. The contract
accepts a 65-byte ECDSA signature from the configured delivery signer and anchors only hashes.
The signer can attest delivery without a company acknowledgment. Receipt availability depends on
that signer. Content integrity is checked privately from the commitment opening. The receipt alone
does not establish validity, successful decryption or confidentiality.

## Integration points for review

- **Messaging and dApp (#11/#12):** agree on the report package, routing, ciphertext hash
  and signer operation. Surface the reveal, decision and appeal deadlines, and only release
  the package for a head. The existing Contract constructor now takes a configured delivery signer.
- **Escrow (#1/#2):** payout closes a listing even when later submissions are still pending.
  Those entries are settled individually after payout, so clearPending must also work on a
  closed listing. A payout should safely establish the winner's entitlement even if its address
  cannot receive ETH directly.
- **Arbitration (#8/#9):** openDispute must accept zero party bonds for a company timeout.
  `reasonHash` in the submission distinguishes a rejection from silence. Settle the jury
  and any forwarded bonds in Arbitration, and call `onRuling` once after a final verdict.
  Agree on jury funding for silence, the jury deadline and the backup-panel policy. A failed
  openDispute transaction leaves the original phase retryable. Once a panel opens, the
  submission stays disputed until Arbitration reports a final verdict.
- **Bond policy:** the draft credits the submission bond back on payout or when a later
  submission is skipped. It credits the Company with forfeited submission bonds after a
  missed reveal, an unappealed rejection or an invalid jury ruling. It returns an unappealed
  rejection bond to the Company. Confirm these allocations against docs/open-questions.md.
- **Deployment (#14):** configure an independent delivery signing address and pass it to
  the Submissions constructor alongside Escrow and Arbitration.

The draft covers the single full reward path. Partial rewards remain a separate open design
question. The Solidity tests use escrow and jury test doubles because their on-chain settlement
functions are still stubs in this baseline.