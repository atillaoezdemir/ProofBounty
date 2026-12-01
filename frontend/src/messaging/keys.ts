import { x25519 } from "@noble/curves/ed25519";
import { hkdf } from "@noble/hashes/hkdf";
import { sha256 } from "@noble/hashes/sha2";
import { type Address, type Hex, bytesToHex, hexToBytes } from "viem";

/** An X25519 key pair (D-39). The public key goes into the key registry. */
export interface KeyPair {
  privateKey: Uint8Array;
  publicKey: Hex;
}

/**
 * The message the wallet signs to derive the key pair. Anyone who obtains this signature can
 * derive the private key, so the text tells the user to sign it on ProofBounty only.
 */
export function keyDerivationMessage(address: Address): string {
  return [
    "ProofBounty messaging key v1",
    "",
    "Signing this message creates your encryption key for ProofBounty messages.",
    "Only sign it on the ProofBounty dApp: the signature gives access to your messages.",
    "",
    `Account: ${address}`,
  ].join("\n");
}

/** Derives the key pair from the wallet's signature of keyDerivationMessage. */
export function deriveKeyPair(signature: Hex): KeyPair {
  const privateKey = hkdf(sha256, hexToBytes(signature), undefined, "ProofBounty X25519 key v1", 32);
  return { privateKey, publicKey: bytesToHex(x25519.getPublicKey(privateKey)) };
}
