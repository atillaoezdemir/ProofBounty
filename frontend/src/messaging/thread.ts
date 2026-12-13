import {
  type Address,
  type Hash,
  type Hex,
  type TypedDataDomain,
  hashTypedData,
  isAddressEqual,
  recoverTypedDataAddress,
  zeroHash,
} from "viem";
import { type Sealed, encrypt } from "./encryption";

/** The signed content of a message (D-20, D-21). */
export interface MessageFields extends Sealed {
  thread: string;
  index: bigint;
  prevHash: Hash; // hash of the previous message, zero for the first
  from: Address;
  to: Address;
  sentAt: bigint; // unix seconds
}

/** A message as stored by the relay. */
export interface Message extends MessageFields {
  hash: Hash; // EIP-712 digest of the fields; anchored on-chain as the conversation hash (D-22)
  signature: Hex;
}

export const MESSAGE_TYPES = {
  Message: [
    { name: "thread", type: "string" },
    { name: "index", type: "uint256" },
    { name: "prevHash", type: "bytes32" },
    { name: "from", type: "address" },
    { name: "to", type: "address" },
    { name: "sentAt", type: "uint64" },
    { name: "nonce", type: "bytes" },
    { name: "ciphertext", type: "bytes" },
  ],
} as const;

export function messageDomain(chainId: number): TypedDataDomain {
  return { name: "ProofBounty", version: "1", chainId };
}

function typedData(fields: MessageFields, chainId: number) {
  const { thread, index, prevHash, from, to, sentAt, nonce, ciphertext } = fields;
  return {
    domain: messageDomain(chainId),
    types: MESSAGE_TYPES,
    primaryType: "Message" as const,
    message: { thread, index, prevHash, from, to, sentAt, nonce, ciphertext },
  };
}

export function hashMessage(fields: MessageFields, chainId: number): Hash {
  return hashTypedData(typedData(fields, chainId));
}

/** Signs EIP-712 typed data with the wallet, e.g. wagmi's signTypedData. */
export type SignTypedData = (data: ReturnType<typeof typedData>) => Promise<Hex>;

export interface ComposeInput {
  chainId: number;
  thread: string;
  previous: Message | undefined; // the last message of the thread
  from: Address;
  to: Address;
  plaintext: string;
  privateKey: Uint8Array; // sender's X25519 key
  peerPublicKey: Hex; // recipient's key from the key registry
  sign: SignTypedData;
  now?: () => bigint;
}

/** Encrypts, links and signs the next message of a thread. */
export async function composeMessage(input: ComposeInput): Promise<Message> {
  const now = input.now ?? (() => BigInt(Math.floor(Date.now() / 1000)));
  const fields: MessageFields = {
    thread: input.thread,
    index: input.previous ? input.previous.index + 1n : 0n,
    prevHash: input.previous ? input.previous.hash : zeroHash,
    from: input.from,
    to: input.to,
    sentAt: now(),
    ...encrypt(input.plaintext, input.privateKey, input.peerPublicKey, input.thread),
  };
  return {
    ...fields,
    hash: hashMessage(fields, input.chainId),
    signature: await input.sign(typedData(fields, input.chainId)),
  };
}

export interface VerifyOptions {
  chainId: number;
  thread: string;
  participants: [Address, Address];
  /** The latest conversation hash anchored on-chain, if any. It must be part of the thread. */
  anchoredHash?: Hash;
}

export type VerifyResult = { ok: true } | { ok: false; index: number; reason: string };

/**
 * Checks a thread as returned by the relay: every message is signed by its sender, unchanged and
 * linked to the one before it, so tampered, removed, inserted and reordered messages are found.
 * Messages after the last anchored hash can still be withheld without notice.
 */
export async function verifyThread(
  messages: Message[],
  options: VerifyOptions,
): Promise<VerifyResult> {
  const isParticipant = (address: Address) =>
    options.participants.some((participant) => isAddressEqual(participant, address));

  for (const [i, message] of messages.entries()) {
    const fail = (reason: string): VerifyResult => ({ ok: false, index: i, reason });

    if (message.thread !== options.thread) return fail("belongs to another thread");
    if (message.index !== BigInt(i)) return fail("out of order, or a message is missing");
    const expectedPrev = i === 0 ? zeroHash : messages[i - 1].hash;
    if (message.prevHash !== expectedPrev) return fail("does not link to the previous message");
    if (!isParticipant(message.from) || !isParticipant(message.to) || isAddressEqual(message.from, message.to)) {
      return fail("sender or recipient is not a participant");
    }
    if (message.hash !== hashMessage(message, options.chainId)) return fail("content was changed");

    let signer: Address;
    try {
      signer = await recoverTypedDataAddress({
        ...typedData(message, options.chainId),
        signature: message.signature,
      });
    } catch {
      return fail("signature is malformed");
    }
    if (!isAddressEqual(signer, message.from)) return fail("not signed by its sender");
  }

  if (options.anchoredHash && !messages.some((message) => message.hash === options.anchoredHash)) {
    return { ok: false, index: messages.length, reason: "the anchored message is missing" };
  }
  return { ok: true };
}
