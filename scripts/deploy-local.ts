import { mkdir, rename, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { network, artifacts } from "hardhat";
import { keccak256, toHex } from "viem";
import LocalPlatformModule, { localBountyMetadata } from "../ignition/modules/LocalPlatform.js";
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
if (available.length < 30) throw new Error("Start the local node with --network hardhatMainnet (33 accounts required).");
const buildId = await buildFingerprint();
// A new chain instance or build gets a separate journal; retries resume the same deployment.
const deploymentId = `local-${metadata.instanceId}-${buildId}`;
const { arbitration, escrow, keyRegistry: keys, submissions, randomness } = await connection.ignition.deploy(
  LocalPlatformModule,
  { deploymentId, parameters: { PlatformModule: { deliverySigner: deliverySigner.account.address } } },
);
const { title, scope } = localBountyMetadata;
const scopeHash = keccak256(toHex(scope));
// Ignition can seed before the last juror transaction. Keep event discovery anchored
// to the seed itself, including when a later invocation resumes an existing journal.
const [seededBounty] = await client.getContractEvents({
  address: escrow.address, abi: escrow.abi, eventName: "BountyCreated",
  args: { bountyId: 1n }, fromBlock: 0n, toBlock: "latest",
});
if (!seededBounty) throw new Error("Ignition deployment did not create the local seed bounty.");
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
  schemaVersion: 1, chainId: 31337, instanceId: metadata.instanceId, buildId,
  deploymentBlockNumber: seededBounty.blockNumber.toString(), contracts,
  accounts: { company: company.account.address, whitehat: whitehat.account.address,
    deliverySigner: deliverySigner.account.address, jurors: available.slice(0, 30).map((wallet) => wallet.account.address) },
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
  seededBountyId: "1", jurorsRegistered: 30 }, null, 2));
