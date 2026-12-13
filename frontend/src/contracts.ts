import { type Address, parseAbi } from "viem";

/**
 * Contract addresses on the local Hardhat network. The default is where the first contract
 * deployed by test account #0 on a fresh node lands; set VITE_KEY_REGISTRY_ADDRESS otherwise.
 */
export const KEY_REGISTRY_ADDRESS = (import.meta.env.VITE_KEY_REGISTRY_ADDRESS ??
  "0x5FbDB2315678afecb367f032d93F642f64180aa3") as Address;

export const keyRegistryAbi = parseAbi([
  "function setKey(bytes publicKey)",
  "function keyOf(address user) view returns (bytes)",
  "error InvalidKeyLength()",
]);

export const RELAY_URL: string = import.meta.env.VITE_RELAY_URL ?? "http://127.0.0.1:8787";
