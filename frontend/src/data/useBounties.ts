import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { type Address, type AbiEvent, parseEventLogs } from "viem";
import { useConfig } from "wagmi";
import { waitForTransactionReceipt, writeContract } from "wagmi/actions";
import type { Bounty, BountyParams, BountyText, ListedBounty } from "../bounty";
import { DATA_MODE } from "../contracts";
import { MOCK_BOUNTIES } from "./mockBounties";
import { useDeployment } from "./DeploymentProvider";
import { loadDeployment, localClient, type Deployment } from "./deployment";

function metadataKey(deployment: Deployment, id: bigint) {
  return `proofbounty:bounty:${deployment.instanceId}:${deployment.contracts.BountyEscrow.address}:${id}`;
}
export async function readBounties(deployment: Deployment): Promise<ListedBounty[]> {
  const contract = deployment.contracts.BountyEscrow;
  const event = contract.abi.find((item) => item.type === "event" && item.name === "BountyCreated") as AbiEvent;
  const logs = await localClient.getLogs({ address: contract.address, event,
    fromBlock: BigInt(deployment.deploymentBlockNumber), toBlock: "latest" });
  return Promise.all(logs.reverse().map(async (log) => {
    const id = (log.args as { bountyId: bigint }).bountyId;
    const bounty = await localClient.readContract({ address: contract.address, abi: contract.abi,
      functionName: "getBounty", args: [id] }) as Bounty;
    let text = deployment.bountyMetadata?.[id.toString()];
    try { text = JSON.parse(localStorage.getItem(metadataKey(deployment, id)) ?? "null") ?? text; } catch {}
    const verifiedText = text?.scopeHash === bounty.params.scopeHash ? text : undefined;
    return { ...bounty, id, title: verifiedText?.title ?? `Bounty #${id}`,
      scope: verifiedText?.scope ?? `Scope commitment: ${bounty.params.scopeHash}` };
  }));
}

export function useBounties() {
  const config = useConfig();
  const { deployment } = useDeployment();
  const [mockBounties, setMockBounties] = useState<ListedBounty[]>(MOCK_BOUNTIES);
  const query = useQuery({ queryKey: ["bounties", deployment?.instanceId, deployment?.contracts.BountyEscrow.address],
    queryFn: () => readBounties(deployment!), enabled: DATA_MODE === "chain" && !!deployment,
    refetchInterval: 3000, retry: false });
  async function createBounty(company: Address, params: BountyParams, text: BountyText) {
    if (DATA_MODE === "mock") {
      setMockBounties((current) => [{ id: BigInt(current.length + 1), company, open: true, params, ...text }, ...current]);
      return;
    }
    const fresh = await loadDeployment();
    if (!deployment || fresh.instanceId !== deployment.instanceId || fresh.contracts.BountyEscrow.address !== deployment.contracts.BountyEscrow.address) {
      throw new Error("Local contracts changed. Wait for the list to refresh before submitting.");
    }
    const contract = fresh.contracts.BountyEscrow;
    const hash = await writeContract(config, { address: contract.address, abi: contract.abi,
      functionName: "createBounty", args: [params], value: params.reward, account: company, chainId: 31337 });
    const receipt = await waitForTransactionReceipt(config, { hash });
    if (receipt.status !== "success") throw new Error("Bounty transaction failed.");
    const logs = parseEventLogs({ abi: contract.abi, logs: receipt.logs, eventName: "BountyCreated" });
    const id = (logs[0]?.args as { bountyId?: bigint } | undefined)?.bountyId;
    if (id !== undefined) {
      try { localStorage.setItem(metadataKey(fresh, id), JSON.stringify({ ...text, scopeHash: params.scopeHash })); } catch {}
    }
    await query.refetch();
  }
  return { bounties: DATA_MODE === "mock" ? mockBounties : deployment ? query.data ?? [] : [],
    createBounty, error: query.error?.message, loading: !!deployment && query.isPending };
}
