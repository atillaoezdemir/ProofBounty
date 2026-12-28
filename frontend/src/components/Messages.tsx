import { useQuery } from "@tanstack/react-query";
import { type FormEvent, useEffect, useState } from "react";
import { type Address, type Hex, isAddress, isAddressEqual, keccak256, toHex } from "viem";
import { useConnection, useReadContract, useSignTypedData } from "wagmi";
import { RELAY_URL } from "../contracts";
import { useDeployment } from "../data/DeploymentProvider";
import { shortAddress } from "../format";
import { decrypt } from "../messaging/encryption";
import type { KeyPair } from "../messaging/keys";
import { createRelayTransport } from "../messaging/relay";
import { composeMessage, verifyThread } from "../messaging/thread";
import { forgetMessagingKeys, useMessagingKey } from "../messaging/useMessagingKey";
import { appChain } from "../wagmi";
import "./Messages.css";

const transport = createRelayTransport(RELAY_URL);

/** Prototype of the encrypted, signed off-chain messages (issue #11). */
export function Messages() {
  const { address, chainId, isDisconnected } = useConnection();
  const { deployment } = useDeployment();
  useEffect(() => { forgetMessagingKeys(); }, [deployment?.instanceId]);
  useEffect(() => {
    if (isDisconnected) forgetMessagingKeys();
  }, [isDisconnected]);

  if (!address || chainId !== appChain.id || !deployment) return null;
  return <MessagesPanel key={`${deployment.instanceId}:${address}`} address={address} />;
}

function MessagesPanel({ address }: { address: Address }) {
  const key = useMessagingKey(address);
  const registry = useDeployment().deployment!.contracts.KeyRegistry;
  const peerStorageKey = `proofbounty:peer:${address.toLowerCase()}`;
  const [peer, setPeerState] = useState(() => localStorage.getItem(peerStorageKey) ?? "");

  function setPeer(value: string) {
    setPeerState(value);
    if (isAddress(value)) localStorage.setItem(peerStorageKey, value);
  }

  let body;
  if (key.registryError) {
    body = (
      <p className="messages-error">
        No key registry at {shortAddress(registry.address)}. Deploy it with{" "}
        <code>npm run deploy:local</code>.
      </p>
    );
  } else if (!key.keys) {
    body = (
      <div className="messages-unlock">
        <p>
          {key.registeredKey
            ? "Sign with your wallet to unlock your messaging key."
            : "Create your messaging key: sign with your wallet, then register the public key on-chain."}
        </p>
        <button className="primary" disabled={key.busy || key.isLoading} onClick={key.unlock}>
          {key.registeredKey ? "Unlock messages" : "Create messaging key"}
        </button>
        {key.error && <p className="messages-error">{key.error}</p>}
      </div>
    );
  } else {
    const validPeer = isAddress(peer) && !isAddressEqual(peer, address) ? peer : undefined;
    body = (
      <>
        <div className="field">
          <label htmlFor="peer">Conversation with (address)</label>
          <input id="peer" value={peer} onChange={(event) => setPeer(event.target.value.trim())} placeholder="0x…" />
        </div>
        {validPeer && <Thread key={validPeer} me={address} peer={validPeer} keys={key.keys} />}
      </>
    );
  }

  return (
    <section className="messages">
      <h2>Messages</h2>
      {body}
    </section>
  );
}

function Thread({ me, peer, keys }: { me: Address; peer: Address; keys: KeyPair }) {
  const deployment = useDeployment().deployment!;
  const registry = deployment.contracts.KeyRegistry;
  const thread = `local:${keccak256(toHex([deployment.instanceId, ...[me, peer].map((a) => a.toLowerCase()).sort()].join(":")))}`;
  const signTypedData = useSignTypedData();
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [sendError, setSendError] = useState("");

  const peerKey = useReadContract({
    address: registry.address,
    abi: registry.abi,
    functionName: "keyOf",
    args: [peer],
    scopeKey: deployment.instanceId,
  });
  const peerPublicKey: Hex | undefined = peerKey.data && peerKey.data !== "0x" ? peerKey.data as Hex : undefined;

  const messages = useQuery({
    queryKey: ["thread", thread],
    queryFn: () => transport.load(thread),
    refetchInterval: 3_000,
  });

  const view = useQuery({
    queryKey: ["thread-view", thread, messages.data?.map((m) => m.hash), peerPublicKey],
    enabled: messages.data !== undefined && peerPublicKey !== undefined,
    queryFn: async () => {
      const list = messages.data!;
      const result = await verifyThread(list, { chainId: appChain.id, thread, participants: [me, peer] });
      const texts = list.map((message) => {
        try {
          return decrypt(message, keys.privateKey, peerPublicKey!, thread);
        } catch {
          return undefined;
        }
      });
      return { result, texts };
    },
  });

  async function send(event: FormEvent) {
    event.preventDefault();
    if (!peerPublicKey || !messages.data || text.trim() === "") return;
    setSending(true);
    setSendError("");
    try {
      const fresh = await transport.load(thread);
      const message = await composeMessage({
        chainId: appChain.id,
        thread,
        previous: fresh.at(-1),
        from: me,
        to: peer,
        plaintext: text.trim(),
        privateKey: keys.privateKey,
        peerPublicKey,
        sign: (data) => signTypedData.mutateAsync(data),
      });
      await transport.append(message);
      setText("");
      await messages.refetch();
    } catch (cause) {
      setSendError(cause instanceof Error ? cause.message.split("\n")[0] : String(cause));
    } finally {
      setSending(false);
    }
  }

  if (peerKey.isPending) return null;
  if (!peerPublicKey) {
    return <p className="messages-hint">{shortAddress(peer)} has not created a messaging key yet.</p>;
  }
  if (messages.isError) {
    return <p className="messages-error">Relay not reachable at {RELAY_URL}. Start it with <code>npm run relay</code>.</p>;
  }

  const list = messages.data ?? [];
  const result = view.data?.result;
  return (
    <div className="thread">
      {result && list.length > 0 && (
        <p className={result.ok ? "thread-status thread-ok" : "thread-status thread-bad"} role="status">
          {result.ok
            ? `${list.length} ${list.length === 1 ? "message" : "messages"} verified: signed by their senders and linked in order.`
            : `Message ${result.index + 1} failed verification: ${result.reason}.`}
        </p>
      )}

      <ol className="thread-messages">
        {list.map((message, i) => (
          <li key={message.hash} className={isAddressEqual(message.from, me) ? "mine" : ""}>
            <span className="thread-meta">
              {isAddressEqual(message.from, me) ? "You" : shortAddress(message.from)} ·{" "}
              {new Date(Number(message.sentAt) * 1000).toLocaleString()}
            </span>
            <span>{view.data?.texts[i] ?? <em>cannot be decrypted</em>}</span>
          </li>
        ))}
      </ol>
      {list.length === 0 && <p className="messages-hint">No messages yet.</p>}
      {list.length > 0 && (
        <p className="thread-hash" title="The hash anchored on-chain with reveal, reject or dispute (D-22)">
          Conversation hash: <code>{list.at(-1)!.hash}</code>
        </p>
      )}

      <form className="thread-compose" onSubmit={send}>
        <textarea
          rows={2}
          value={text}
          onChange={(event) => setText(event.target.value)}
          placeholder="Encrypted for the recipient, signed with your wallet"
          aria-label="Message"
        />
        <button type="submit" className="primary" disabled={sending || text.trim() === ""}>
          Send
        </button>
      </form>
      {sendError && <p className="messages-error">{sendError}</p>}
    </div>
  );
}
