import { network } from "hardhat";
import { encodeAbiParameters, keccak256, parseAbiParameters, parseEther, toHex } from "viem";

/** Local integration fixture only. These values are NOT deployment-policy decisions. */
export async function runArbitrationDemo() {
  const { viem, networkHelpers } = await network.create();
  const client = await viem.getPublicClient();
  const chainId = await client.getChainId();
  if (chainId !== 31337) throw new Error("This fixture uses mock randomness and must run locally.");
  const [company, whitehat, deliverySigner, ...wallets] = await viem.getWalletClients();
  const jurors = wallets.slice(0, 4);
  const arbitration = await viem.deployContract("Arbitration");
  const escrow = await viem.deployContract("BountyEscrow");
  const keys = await viem.deployContract("KeyRegistry");
  const randomness = await viem.deployContract("MockRandomnessProvider");
  const submissions = await viem.deployContract("Submissions", [escrow.address, arbitration.address, deliverySigner.account.address]);
  await arbitration.write.linkSubmissions([submissions.address]);
  await escrow.write.linkSubmissions([submissions.address]);
  await arbitration.write.configure([{
    minimumStake: parseEther("0.1"), caseCollateral: parseEther("0.1"),
    jurorFee: parseEther("0.001"), standbyFee: parseEther("0.0005"), appealBond: parseEther("0.02"),
    selectionPeriod: 3600n, evidencePeriod: 3600n, commitPeriod: 3600n,
    revealPeriod: 3600n, appealPeriod: 86400n, suspensionPeriod: 604800n,
    faultThreshold: 2, losingCompensationBps: 2500, abortedCompensationBps: 0,
    penaltyRemainderRecipient: company.account.address, forfeitedBondRecipient: company.account.address,
  }, randomness.address, keys.address]);
  for (const juror of jurors) {
    await arbitration.write.registerJuror({ account: juror.account });
    await arbitration.write.stake({ account: juror.account, value: parseEther("1") });
    // Synthetic public-key fixture and signed acknowledgements stand in for off-chain delivery.
    await keys.write.setKey([keccak256(toHex(juror.account.address))], { account: juror.account });
  }
  const report = keccak256(toHex("local report package"));
  const salt = keccak256(toHex("local fixture salt"));
  const commitment = keccak256(encodeAbiParameters(parseAbiParameters("bytes32, bytes32, address"), [report, salt, whitehat.account.address]));
  await escrow.write.createBounty([{
    reward: parseEther("1"), scopeHash: report, versionHashes: [report], knownIssuesHash: report,
    submissionBond: parseEther("0.01"), rejectionBond: parseEther("0.02"), disputeBond: parseEther("0.03"),
    revealPeriod: 86400n, decisionPeriod: 86400n, appealPeriod: 86400n, noticePeriod: 86400n,
  }], { account: company.account, value: parseEther("1") });
  await submissions.write.acceptBounty([1n], { account: whitehat.account, value: parseEther("0.01") });
  await submissions.write.commit([1n, commitment], { account: whitehat.account });
  const signature = await deliverySigner.signTypedData({
    account: deliverySigner.account,
    domain: { name: "ProofBounty", version: "1", chainId, verifyingContract: submissions.address },
    types: { DeliveryReceipt: [
      { name: "submissionId", type: "uint256" }, { name: "commitment", type: "bytes32" },
      { name: "conversationHash", type: "bytes32" }, { name: "ciphertextHash", type: "bytes32" },
    ] },
    primaryType: "DeliveryReceipt", message: { submissionId: 1n, commitment, conversationHash: report, ciphertextHash: report },
  });
  await submissions.write.markRevealed([1n, report, report, signature], { account: whitehat.account });
  await submissions.write.reject([1n, report, report], { account: company.account, value: parseEther("0.02") });
  await arbitration.write.sponsorFees([1n], { value: await arbitration.read.levelFee([1]) });
  await submissions.write.dispute([1n, report], { account: whitehat.account, value: parseEther("0.03") });
  const disputeId = await arbitration.read.disputeForSubmission([1n]);
  const { roundId } = await arbitration.read.getDispute([disputeId]);
  await arbitration.write.requestPanel([roundId]);
  const { requestId } = await arbitration.read.getRound([roundId]);
  await randomness.write.fulfill([requestId, 42n]);
  await arbitration.write.selectPanel([roundId]);
  await arbitration.write.submitEvidence([roundId, report], { account: whitehat.account });
  for (const juror of jurors) await arbitration.write.acknowledgeEvidence([roundId, report], { account: juror.account });
  await arbitration.write.beginVoting([roundId]);
  for (const juror of jurors) {
    const vote = keccak256(encodeAbiParameters(parseAbiParameters("uint256, address, uint256, address, bool, bytes32"), [
      BigInt(chainId), arbitration.address, roundId, juror.account.address, true, salt,
    ]));
    await arbitration.write.commitVote([roundId, vote], { account: juror.account });
  }
  await networkHelpers.time.increaseTo(Number((await arbitration.read.getVoting([roundId])).commitDeadline));
  await arbitration.write.advanceRound([roundId]);
  const { seats } = await arbitration.read.getRound([roundId]);
  for (const address of seats) {
    const juror = jurors.find((wallet) => wallet.account.address.toLowerCase() === address.toLowerCase())!;
    await arbitration.write.revealVote([roundId, true, salt], { account: juror.account });
  }
  await arbitration.write.advanceRound([roundId]);
  const earlyReward = await escrow.read.claimableRewards([whitehat.account.address]);
  await networkHelpers.time.increaseTo(Number((await arbitration.read.getDispute([disputeId])).appealDeadline));
  await arbitration.write.finalizeDispute([disputeId]);
  await arbitration.write.deliverRuling([disputeId]);
  const reward = await escrow.read.claimableRewards([whitehat.account.address]);
  await escrow.write.claimReward({ account: whitehat.account });
  const remainingReward = await escrow.read.claimableRewards([whitehat.account.address]);
  const code = await client.getCode({ address: arbitration.address });
  return { disputeId, roundId, earlyReward, reward, remainingReward,
    status: (await submissions.read.getSubmission([1n])).status, runtimeBytes: (code!.length - 2) / 2 };
}
