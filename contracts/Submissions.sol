// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {ISubmissions} from "./interfaces/ISubmissions.sol";
import {IArbitration} from "./interfaces/IArbitration.sol";
import {IBountyEscrow} from "./interfaces/IBountyEscrow.sol";
import {IArbitrationAbortReceiver} from "./interfaces/IArbitrationAbortReceiver.sol";

contract Submissions is ISubmissions, IArbitrationAbortReceiver {
  bytes32 private constant DOMAIN_TYPEHASH =
    keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
  bytes32 private constant RECEIPT_TYPEHASH = keccak256(
    "DeliveryReceipt(uint256 submissionId,bytes32 commitment,bytes32 conversationHash,bytes32 ciphertextHash)"
  );
  uint256 private constant MAX_SIGNATURE_S =
    0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0;

  struct Queue {
    // Review moves on at rejection. Priority moves on only when an earlier claim closes.
    uint256 head; // Current reveal/decision, or a Company timeout awaiting arbitration.
    uint256 first; // Earliest unresolved submission in commit order.
    uint256 tail;
    uint256 candidate; // Earliest accepted or finally valid report, if any.
    bool paid;
  }

  IBountyEscrow public immutable escrow;
  IArbitration public immutable arbitration;
  address public immutable deliverySigner;

  uint256 private nextSubmissionId = 1;
  bool private entered;
  mapping(uint256 submissionId => Submission submission) private submissions;
  mapping(uint256 bountyId => Queue queue) private queues;
  mapping(uint256 submissionId => uint256 nextId) private nextInQueue;
  mapping(uint256 submissionId => uint256 previousId) private previousInQueue;
  mapping(uint256 submissionId => uint256 bond) private submissionBonds;
  mapping(uint256 submissionId => uint256 bond) private rejectionBonds;
  mapping(uint256 bountyId => mapping(address whitehat => uint256 bond)) private acceptedBonds;
  mapping(address account => uint256 amount) public claimableBonds;

  uint256 public constant ACCEPTANCE_BOND_DIVISOR = 100; // 1% of reward

  error BountyNotOpen();
  error BountyStillOpen();
  error AlreadyAccepted();
  error BountyNotAccepted();
  error NoAcceptedBond();
  error ZeroBond();
  error IncorrectBond();
  error EmptyHash();
  error UnknownSubmission();
  error NotWhitehat();
  error NotCompany();
  error NotArbitration();
  error NotQueueHead();
  error InvalidStatus(Status actual);
  error DeadlinePassed();
  error DeadlineNotPassed();
  error InvalidPeriod();
  error InvalidDeliverySigner();
  error InvalidDeliveryReceipt();
  error NoBondsToClaim();
  error BondTransferFailed();
  error ReentrantCall();

  event ArbitrationAborted(uint256 indexed submissionId);

  modifier nonReentrant() {
    require(!entered, ReentrantCall());
    entered = true;
    _;
    entered = false;
  }

  constructor(IBountyEscrow escrow_, IArbitration arbitration_, address deliverySigner_) {
    require(deliverySigner_ != address(0), InvalidDeliverySigner());
    escrow = escrow_;
    arbitration = arbitration_;
    deliverySigner = deliverySigner_;
  }

  function acceptBounty(uint256 bountyId) external payable nonReentrant {
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(bountyId);
    Queue storage queue = queues[bountyId];
    require(bounty.open && queue.candidate == 0, BountyNotOpen());
    require(bounty.company != deliverySigner, InvalidDeliverySigner());
    require(acceptedBonds[bountyId][msg.sender] == 0, AlreadyAccepted());

    uint256 requiredBond = bounty.params.reward / ACCEPTANCE_BOND_DIVISOR;
    require(requiredBond != 0, ZeroBond());
    require(msg.value == requiredBond, IncorrectBond());

    acceptedBonds[bountyId][msg.sender] = msg.value;
    emit BountyAccepted(bountyId, msg.sender, msg.value);
  }

  function reclaimAcceptanceBond(uint256 bountyId) external nonReentrant {
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(bountyId);
    require(!bounty.open || queues[bountyId].candidate != 0, BountyStillOpen());

    uint256 bond = acceptedBonds[bountyId][msg.sender];
    require(bond != 0, NoAcceptedBond());
    delete acceptedBonds[bountyId][msg.sender];

    claimableBonds[msg.sender] += bond;
    emit AcceptanceBondReclaimed(bountyId, msg.sender, bond);
  }

  function acceptedBondOf(uint256 bountyId, address whitehat) external view returns (uint256) {
    return acceptedBonds[bountyId][whitehat];
  }

  function commit(uint256 bountyId, bytes32 commitment) external nonReentrant returns (uint256) {
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(bountyId);
    Queue storage queue = queues[bountyId];
    require(bounty.open && queue.candidate == 0, BountyNotOpen());
    require(bounty.company != deliverySigner, InvalidDeliverySigner());
    require(commitment != bytes32(0), EmptyHash());

    uint256 bond = acceptedBonds[bountyId][msg.sender];
    require(bond != 0, BountyNotAccepted());
    delete acceptedBonds[bountyId][msg.sender];

    uint256 submissionId = nextSubmissionId++;
    Submission storage submission = submissions[submissionId];
    submission.bountyId = bountyId;
    submission.whitehat = msg.sender;
    submission.status = Status.Submitted;
    submission.commitment = commitment;
    submissionBonds[submissionId] = bond;

    uint256 previousTail = queue.tail;
    queue.tail = submissionId;
    emit Committed(submissionId, bountyId, msg.sender, commitment);
    if (previousTail == 0) {
      queue.first = submissionId;
    } else {
      nextInQueue[previousTail] = submissionId;
      previousInQueue[submissionId] = previousTail;
    }
    // A prior rejection may still be appealable even when nobody is waiting to reveal.
    if (queue.head == 0) _activate(queue, submissionId, bounty.params.revealPeriod);

    escrow.registerPending(bountyId);
    return submissionId;
  }

  function markRevealed(
    uint256 submissionId,
    bytes32 conversationHash,
    bytes32 ciphertextHash,
    bytes calldata signature
  ) external nonReentrant {
    Submission storage submission = _activeSubmission(submissionId, Status.Submitted);
    require(msg.sender == submission.whitehat, NotWhitehat());
    require(block.timestamp <= submission.deadline, DeadlinePassed());
    require(conversationHash != bytes32(0) && ciphertextHash != bytes32(0), EmptyHash());

    bytes32 digest = deliveryReceiptDigest(submissionId, conversationHash, ciphertextHash);
    require(_signedByDeliverySigner(digest, signature), InvalidDeliveryReceipt());

    IBountyEscrow.Bounty memory bounty = escrow.getBounty(submission.bountyId);
    submission.status = Status.Revealed;
    submission.deadline = _deadlineFromNow(bounty.params.decisionPeriod);
    submission.conversationHash = conversationHash;
    emit Revealed(submissionId, conversationHash, ciphertextHash);
  }

  function accept(uint256 submissionId) external nonReentrant {
    Submission storage submission = _activeSubmission(submissionId, Status.Revealed);
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(submission.bountyId);
    require(msg.sender == bounty.company, NotCompany());
    require(block.timestamp <= submission.deadline, DeadlinePassed());
    emit Accepted(submissionId);
    _recordValid(submissionId, submission);
  }

  function reject(
    uint256 submissionId,
    bytes32 reasonHash,
    bytes32 conversationHash
  ) external payable nonReentrant {
    Submission storage submission = _activeSubmission(submissionId, Status.Revealed);
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(submission.bountyId);
    require(msg.sender == bounty.company, NotCompany());
    require(block.timestamp <= submission.deadline, DeadlinePassed());
    require(msg.value == bounty.params.rejectionBond, IncorrectBond());
    require(reasonHash != bytes32(0) && conversationHash != bytes32(0), EmptyHash());

    rejectionBonds[submissionId] = msg.value;
    submission.status = Status.Rejected;
    submission.deadline = _deadlineFromNow(bounty.params.appealPeriod);
    submission.reasonHash = reasonHash;
    submission.conversationHash = conversationHash;
    emit Rejected(submissionId, reasonHash, conversationHash);
    _activate(queues[submission.bountyId], nextInQueue[submissionId], bounty.params.revealPeriod);
  }

  function dispute(uint256 submissionId, bytes32 conversationHash) external payable nonReentrant {
    Submission storage submission = _activeSubmission(submissionId, Status.Rejected);
    require(msg.sender == submission.whitehat, NotWhitehat());
    require(block.timestamp <= submission.deadline, DeadlinePassed());
    require(conversationHash != bytes32(0), EmptyHash());

    IBountyEscrow.Bounty memory bounty = escrow.getBounty(submission.bountyId);
    require(msg.value == bounty.params.disputeBond, IncorrectBond());
    uint256 rejectionBond = rejectionBonds[submissionId];
    delete rejectionBonds[submissionId];
    submission.conversationHash = conversationHash;
    _openDispute(submissionId, submission, bounty.company, rejectionBond, msg.value, false);
  }

  function finalize(uint256 submissionId) external nonReentrant {
    Submission storage submission = _getSubmission(submissionId);
    Queue storage queue = queues[submission.bountyId];
    Status status = submission.status;
    if (queue.paid && (status == Status.Submitted || status == Status.Revealed)) {
      // An earlier ruling may win while a later report is already under review.
      _close(submissionId, submission, submission.whitehat);
      _unlink(submissionId, queue);
      return;
    }

    require(
      status == Status.Submitted || status == Status.Revealed || status == Status.Rejected,
      InvalidStatus(status)
    );
    if (status != Status.Rejected) require(queue.head == submissionId, NotQueueHead());
    require(block.timestamp > submission.deadline, DeadlineNotPassed());
    IBountyEscrow.Bounty memory bounty = escrow.getBounty(submission.bountyId);
    if (status == Status.Revealed) {
      _openDispute(submissionId, submission, bounty.company, 0, 0, true);
      return;
    }

    claimableBonds[bounty.company] += rejectionBonds[submissionId];
    delete rejectionBonds[submissionId];
    _close(submissionId, submission, bounty.company);
    _advance(submissionId, queue, bounty.params.revealPeriod);
  }

  function onRuling(uint256 submissionId, bool valid) external nonReentrant {
    require(msg.sender == address(arbitration), NotArbitration());
    Submission storage submission = _activeSubmission(submissionId, Status.Disputed);
    if (valid) {
      _recordValid(submissionId, submission);
    } else {
      uint256 bountyId = submission.bountyId;
      IBountyEscrow.Bounty memory bounty = escrow.getBounty(bountyId);
      _close(submissionId, submission, bounty.company);
      _advance(submissionId, queues[bountyId], bounty.params.revealPeriod);
    }
  }

  function claimBonds() external nonReentrant {
    uint256 amount = claimableBonds[msg.sender];
    require(amount != 0, NoBondsToClaim());
    delete claimableBonds[msg.sender];
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, BondTransferFailed());
  }

  /// @notice Additive MVP callback: no invalidity finding and no submission-bond forfeiture.
  function onArbitrationAborted(uint256 submissionId) external nonReentrant {
    require(msg.sender == address(arbitration), NotArbitration());
    Submission storage submission = _activeSubmission(submissionId, Status.Disputed);
    uint256 bountyId = submission.bountyId;
    uint64 revealPeriod = escrow.getBounty(bountyId).params.revealPeriod;
    _close(submissionId, submission, submission.whitehat);
    _advance(submissionId, queues[bountyId], revealPeriod);
    emit ArbitrationAborted(submissionId);
  }

  function getSubmission(uint256 submissionId) external view returns (Submission memory) {
    return _getSubmission(submissionId);
  }

  function queueHead(uint256 bountyId) external view returns (uint256) {
    return queues[bountyId].head;
  }

  function deliveryReceiptDigest(
    uint256 submissionId,
    bytes32 conversationHash,
    bytes32 ciphertextHash
  ) public view returns (bytes32) {
    bytes32 domain = keccak256(
      abi.encode(DOMAIN_TYPEHASH, keccak256("ProofBounty"), keccak256("1"), block.chainid, address(this))
    );
    bytes32 receipt = keccak256(
      abi.encode(
        RECEIPT_TYPEHASH, submissionId, _getSubmission(submissionId).commitment, conversationHash, ciphertextHash
      )
    );
    return keccak256(abi.encodePacked(hex"1901", domain, receipt));
  }

  function _signedByDeliverySigner(bytes32 digest, bytes calldata signature) private view returns (bool) {
    if (signature.length != 65) return false;
    bytes32 r;
    bytes32 s;
    uint8 v;
    assembly ("memory-safe") {
      r := calldataload(signature.offset)
      s := calldataload(add(signature.offset, 32))
      v := byte(0, calldataload(add(signature.offset, 64)))
    }
    return uint256(s) <= MAX_SIGNATURE_S && ecrecover(digest, v, r, s) == deliverySigner;
  }

  function _openDispute(
    uint256 submissionId,
    Submission storage submission,
    address company,
    uint256 rejectionBond,
    uint256 disputeBond,
    bool companyTimedOut
  ) private {
    submission.status = Status.Disputed;
    submission.deadline = 0;
    uint256 disputeId = arbitration.openDispute{value: rejectionBond + disputeBond}(
      submissionId, company, submission.whitehat, rejectionBond, disputeBond
    );
    emit Disputed(submissionId, disputeId, submission.conversationHash);
    if (companyTimedOut) emit CompanyTimedOut(submissionId, disputeId);
  }

  function _close(uint256 submissionId, Submission storage submission, address bondRecipient) private {
    submission.status = Status.Closed;
    submission.deadline = 0;
    _creditSubmissionBond(submissionId, bondRecipient);
    escrow.clearPending(submission.bountyId);
    emit Finalized(submissionId, Status.Closed);
  }

  function _recordValid(uint256 submissionId, Submission storage submission) private {
    Queue storage queue = queues[submission.bountyId];
    uint256 candidate = queue.candidate;
    // IDs increase in commit order. A valid but later report gets its bond back.
    if (candidate != 0 && candidate < submissionId) {
      _close(submissionId, submission, submission.whitehat);
      _unlink(submissionId, queue);
      return;
    }
    if (candidate != 0) {
      Submission storage displaced = submissions[candidate];
      _close(candidate, displaced, displaced.whitehat);
      _unlink(candidate, queue);
    }

    queue.head = 0;
    queue.candidate = submissionId;
    submission.status = Status.Accepted;
    submission.deadline = 0;
    _payIfReady(queue);
  }

  function _payIfReady(Queue storage queue) private {
    uint256 submissionId = queue.candidate;
    if (submissionId == 0 || queue.paid || queue.first != submissionId) return;

    Submission storage submission = submissions[submissionId];
    queue.paid = true;
    submission.status = Status.Paid;
    _creditSubmissionBond(submissionId, submission.whitehat);

    escrow.clearPending(submission.bountyId);
    escrow.payout(submission.bountyId, submission.whitehat);
    emit Finalized(submissionId, Status.Paid);
  }

  function _creditSubmissionBond(uint256 submissionId, address recipient) private {
    claimableBonds[recipient] += submissionBonds[submissionId];
    delete submissionBonds[submissionId];
  }

  function _advance(uint256 submissionId, Queue storage queue, uint64 revealPeriod) private {
    // A rejection already advanced review. Only an expired reveal or a Company
    // timeout ruling can still own the review turn when the submission closes.
    if (queue.head == submissionId) _activate(queue, nextInQueue[submissionId], revealPeriod);
    _unlink(submissionId, queue);
    _payIfReady(queue);
  }

  // Remove a closed report in constant gas, even when rulings arrive out of order.
  function _unlink(uint256 submissionId, Queue storage queue) private {
    uint256 previous = previousInQueue[submissionId];
    uint256 next = nextInQueue[submissionId];
    if (previous == 0) queue.first = next;
    else nextInQueue[previous] = next;
    if (next == 0) queue.tail = previous;
    else previousInQueue[next] = previous;
    delete previousInQueue[submissionId];
    delete nextInQueue[submissionId];
  }

  function _activate(Queue storage queue, uint256 submissionId, uint64 revealPeriod) private {
    queue.head = submissionId;
    if (submissionId == 0) return;
    uint64 deadline = _deadlineFromNow(revealPeriod);
    submissions[submissionId].deadline = deadline;
    emit RevealWindowOpened(submissionId, deadline);
  }

  function _activeSubmission(uint256 id, Status expected) private view returns (Submission storage submission) {
    submission = _getSubmission(id);
    require(submission.status == expected, InvalidStatus(submission.status));
    // Appeals and rulings belong to the individual submission, independent of review.
    if (expected == Status.Submitted || expected == Status.Revealed) {
      require(queues[submission.bountyId].head == id, NotQueueHead());
    }
  }

  function _getSubmission(uint256 id) private view returns (Submission storage submission) {
    submission = submissions[id];
    require(submission.status != Status.None, UnknownSubmission());
  }

  function _deadlineFromNow(uint64 period) private view returns (uint64) {
    require(period != 0 && block.timestamp <= type(uint64).max - period, InvalidPeriod());
    return uint64(block.timestamp + period);
  }
}
