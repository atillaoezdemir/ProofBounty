import { type Abi, type Address, type Hash, createPublicClient, http, isAddress, keccak256 } from "viem";
import { hardhat } from "viem/chains";
import { RPC_URL } from "../contracts";

export interface DeployedContract { address: Address; abi: Abi; codeHash: Hash }
export interface Deployment {
  schemaVersion: 1;
  chainId: 31337;
  instanceId: string;
  deploymentBlockNumber: string;
  contracts: Record<"BountyEscrow" | "KeyRegistry" | "Arbitration" | "Submissions" | "MockRandomnessProvider", DeployedContract>;
  bountyMetadata: Record<string, { title: string; scope: string; scopeHash: Hash }>;
}
export const localClient = createPublicClient({ chain: hardhat, transport: http(RPC_URL) });

export async function loadDeployment(): Promise<Deployment> {
  const response = await fetch("/runtime/deployment.json", { cache: "no-store" });
  if (!response.ok) throw new Error("Local contracts are not ready. Start the development environment.");
  const deployment = await response.json() as Deployment & { status?: string };
  if (deployment.status === "deploying") throw new Error("Preparing local contracts. Please wait…");
  if (deployment.schemaVersion !== 1 || deployment.chainId !== 31337 || !deployment.instanceId || !deployment.contracts) {
    throw new Error("Local deployment configuration is invalid.");
  }
  const metadataResponse = await fetch(RPC_URL, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hardhat_metadata", params: [] }),
  });
  const metadata = await metadataResponse.json();
  if (metadata.result?.chainId !== 31337 || metadata.result?.instanceId !== deployment.instanceId) {
    throw new Error("The local chain restarted. Waiting for fresh contract deployment.");
  }
  for (const name of ["BountyEscrow", "KeyRegistry", "Arbitration", "Submissions", "MockRandomnessProvider"] as const) {
    const contract = deployment.contracts[name];
    if (!contract || !isAddress(contract.address) || !Array.isArray(contract.abi)) throw new Error(`Missing local contract: ${name}`);
    const code = await localClient.getCode({ address: contract.address });
    if (!code || code === "0x" || keccak256(code) !== contract.codeHash) throw new Error("Local contracts changed. Waiting for fresh deployment.");
  }
  return deployment;
}
