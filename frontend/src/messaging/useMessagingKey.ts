import { useState } from "react";
import type { Address } from "viem";
import { useConfig, useReadContract, useSignMessage, useWriteContract } from "wagmi";
import { waitForTransactionReceipt } from "wagmi/actions";
import { KEY_REGISTRY_ADDRESS, keyRegistryAbi } from "../contracts";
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
  const signMessage = useSignMessage();
  const writeContract = useWriteContract();
  const [, setUnlocked] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const registered = useReadContract({
    address: KEY_REGISTRY_ADDRESS,
    abi: keyRegistryAbi,
    functionName: "keyOf",
    args: [address],
  });

  const registeredKey = registered.data && registered.data !== "0x" ? registered.data : undefined;
  // A cached key counts only while it is the registered one.
  const cached = unlockedKeys.get(address.toLowerCase());
  const keys = cached && cached.publicKey === registeredKey ? cached : undefined;

  /** Signs the derivation message and registers the key if the registry holds another one. */
  async function unlock() {
    setBusy(true);
    setError("");
    try {
      const signature = await signMessage.mutateAsync({ message: keyDerivationMessage(address) });
      const derived = deriveKeyPair(signature);
      if (registeredKey !== derived.publicKey) {
        const hash = await writeContract.mutateAsync({
          address: KEY_REGISTRY_ADDRESS,
          abi: keyRegistryAbi,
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
