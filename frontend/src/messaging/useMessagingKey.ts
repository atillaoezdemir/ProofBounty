import { useState } from "react";
import type { Address, Hex } from "viem";
import { useConfig, useReadContract, useSignMessage, useWriteContract } from "wagmi";
import { waitForTransactionReceipt } from "wagmi/actions";
import { useDeployment } from "../data/DeploymentProvider";
import { loadDeployment } from "../data/deployment";
import { type KeyPair, deriveKeyPair, keyDerivationMessage } from "./keys";

/**
 * Unlocked keys per account, in memory only: they are gone when the tab closes or reloads, and
 * switching between accounts does not ask for the signature again.
 */
const unlockedKeys = new Map<string, KeyPair>();

/** Forgets all unlocked keys, e.g. when the wallet disconnects. */
export function forgetMessagingKeys() {
  unlockedKeys.clear();
}

/** The wallet's messaging key: derived on request, kept in memory, registered on-chain (D-39). */
export function useMessagingKey(address: Address) {
  const config = useConfig();
  const { deployment } = useDeployment();
  const registry = deployment!.contracts.KeyRegistry;
  const signMessage = useSignMessage();
  const writeContract = useWriteContract();
  const [, setUnlocked] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const registered = useReadContract({
    address: registry.address,
    abi: registry.abi,
    functionName: "keyOf",
    args: [address],
    scopeKey: deployment!.instanceId,
  });

  const registeredKey = registered.data && registered.data !== "0x" ? registered.data as Hex : undefined;
  // A cached key counts only while it is the registered one.
  const cached = unlockedKeys.get(address.toLowerCase());
  const keys = cached && cached.publicKey === registeredKey ? cached : undefined;

  /** Signs the derivation message and registers the key if the registry holds another one. */
  async function unlock() {
    setBusy(true);
    setError("");
    try {
      const fresh = await loadDeployment();
      if (fresh.instanceId !== deployment!.instanceId) throw new Error("Local chain restarted. Wait for fresh deployment.");
      const signature = await signMessage.mutateAsync({ message: keyDerivationMessage(address) });
      const derived = deriveKeyPair(signature);
      if (registeredKey !== derived.publicKey) {
        const hash = await writeContract.mutateAsync({
          address: registry.address,
          abi: registry.abi,
          functionName: "setKey",
          args: [derived.publicKey],
        });
        await waitForTransactionReceipt(config, { hash });
        await registered.refetch();
      }
      unlockedKeys.set(address.toLowerCase(), derived);
      setUnlocked((n) => n + 1);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message.split("\n")[0] : String(cause));
    } finally {
      setBusy(false);
    }
  }

  return {
    keys,
    registeredKey,
    registryError: registered.error,
    isLoading: registered.isPending,
    unlock,
    busy,
    error,
  };
}
