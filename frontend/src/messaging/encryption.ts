import { xchacha20poly1305 } from "@noble/ciphers/chacha";
import { randomBytes } from "@noble/ciphers/webcrypto";
import { x25519 } from "@noble/curves/ed25519";
import { hkdf } from "@noble/hashes/hkdf";
import { sha256 } from "@noble/hashes/sha2";
import { type Hex, bytesToHex, bytesToString, hexToBytes, stringToBytes } from "viem";

export interface Sealed {
  nonce: Hex;
  ciphertext: Hex;
}

/**
 * The key both participants share: X25519 between one side's private key and the other side's
 * public key gives the same secret on both sides, so sender and recipient can both read the
 * conversation.
 */
function sharedKey(privateKey: Uint8Array, peerPublicKey: Hex): Uint8Array {
  const secret = x25519.getSharedSecret(privateKey, hexToBytes(peerPublicKey));
  if (secret.every((byte) => byte === 0)) throw new Error("Invalid public key.");
  return hkdf(sha256, secret, undefined, "ProofBounty message key v1", 32);
}

/** Encrypts for the peer. `context` (the thread) is authenticated, so a message cannot be moved. */
export function encrypt(
  plaintext: string,
  privateKey: Uint8Array,
  peerPublicKey: Hex,
  context: string,
): Sealed {
  const nonce = randomBytes(24);
  const cipher = xchacha20poly1305(sharedKey(privateKey, peerPublicKey), nonce, stringToBytes(context));
  return { nonce: bytesToHex(nonce), ciphertext: bytesToHex(cipher.encrypt(stringToBytes(plaintext))) };
}

/** Decrypts a message between us and the peer. Throws if the key, context or data do not match. */
export function decrypt(
  sealed: Sealed,
  privateKey: Uint8Array,
  peerPublicKey: Hex,
  context: string,
): string {
  const cipher = xchacha20poly1305(
    sharedKey(privateKey, peerPublicKey),
    hexToBytes(sealed.nonce),
    stringToBytes(context),
  );
  return bytesToString(cipher.decrypt(hexToBytes(sealed.ciphertext)));
}
