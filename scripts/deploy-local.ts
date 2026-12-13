import { mkdir, rename, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { network, artifacts } from "hardhat";
import { keccak256, parseEther, toHex } from "viem";
import { buildFingerprint } from "./lib/deployment-state.mjs";

// LOCAL FIXTURE ONLY. No real key is read, written or embedded; signing uses node-owned test accounts.
const connection = await network.create();
const { viem } = connection;
const client = await viem.getPublicClient();
const metadata = await connection.provider.request({ method: "hardhat_metadata" }) as { instanceId: string; chainId: number };
if (await client.getChainId() !== 31337 || metadata.chainId !== 31337 || !metadata.instanceId) {
  throw new Error("Local mock deployment requires a Hardhat instance on chain 31337.");
}
const [company, whitehat, deliverySigner, ...available] = await viem.getWalletClients();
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
  selectionPeriod: 3600n, evidencePeriod: 3600n, commitPeriod: 3600n, revealPeriod: 3600n,
  appealPeriod: 86400n, suspensionPeriod: 604800n, faultThreshold: 2,
  losingCompensationBps: 2500, abortedCompensationBps: 0,
  penaltyRemainderRecipient: company.account.address, forfeitedBondRecipient: company.account.address,
}, randomness.address, keys.address]);
// Leave messaging keys to the real wallet flow; do not seed fabricated encryption keys.
for (const juror of available) {
  await arbitration.write.registerJuror({ account: juror.account });
  await arbitration.write.stake({ account: juror.account, value: parseEther("1") });
}
const title = "Local demo bounty";
const scope = "Local demo API: inspect the committed example version only.";
const scopeHash = keccak256(toHex(scope));
await escrow.write.createBounty([{
  reward: parseEther("1"), scopeHash, versionHashes: [keccak256(toHex("local-demo-v1"))], knownIssuesHash: keccak256(toHex("none")),
  submissionBond: parseEther("0.01"), rejectionBond: parseEther("0.02"), disputeBond: parseEther("0.03"),
  revealPeriod: 86400n, decisionPeriod: 86400n, appealPeriod: 86400n, noticePeriod: 86400n,
}], { account: company.account, value: parseEther("1") });
const block = await client.getBlock();
const deployed = { Arbitration: arbitration, BountyEscrow: escrow, KeyRegistry: keys, Submissions: submissions, MockRandomnessProvider: randomness };
const contracts: Record<string, unknown> = {};
for (const [name, contract] of Object.entries(deployed)) {
  const artifact = await artifacts.readArtifact(name);
  const code = await client.getCode({ address: contract.address });
  if (!code || code === "0x") throw new Error(`Missing deployed code: ${name}`);
  contracts[name] = { address: contract.address, abi: artifact.abi, codeHash: keccak256(code) };
}
const current = await connection.provider.request({ method: "hardhat_metadata" }) as { instanceId: string };
if (current.instanceId !== metadata.instanceId) throw new Error("Chain reset during deployment; retry on the fresh instance.");
const manifest = {
  schemaVersion: 1, chainId: 31337, instanceId: metadata.instanceId, buildId: await buildFingerprint(),
  deploymentBlockNumber: block.number.toString(), contracts,
  accounts: { company: company.account.address, whitehat: whitehat.account.address,
    deliverySigner: deliverySigner.account.address, jurors: available.map((wallet) => wallet.account.address) },
  bountyMetadata: { "1": { title, scope, scopeHash } },
  localOnly: true, randomness: "INSECURE_LOCAL_MOCK", economicPolicy: "ILLUSTRATIVE_FIXTURE_NOT_TEAM_DECISION",
};
const output = resolve(process.env.DEPLOYMENT_DIR ?? "frontend/public/runtime");
await mkdir(output, { recursive: true });
await writeFile(`${output}/deployment.json.tmp`, JSON.stringify(manifest, null, 2));
await rename(`${output}/deployment.json.tmp`, `${output}/deployment.json`);
console.log(`Local contracts deployed and verified; browser manifest published to ${output}/deployment.json`);
console.log(JSON.stringify({ chainId: manifest.chainId, instanceId: manifest.instanceId,
  contracts: Object.fromEntries(Object.entries(deployed).map(([name, contract]) => [name, contract.address])),
  seededBountyId: "1", jurorsRegistered: available.length }, null, 2));
