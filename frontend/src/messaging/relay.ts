import type { Message } from "./thread";

/** Where messages are stored (D-38). The relay implements it; IPFS could replace it. */
export interface MessageTransport {
  load(thread: string): Promise<Message[]>;
  append(message: Message): Promise<void>;
}

/** Someone else appended to the thread first. Load it again and resend. */
export class ThreadChangedError extends Error {}

type Wire = Omit<Message, "index" | "sentAt"> & { index: string; sentAt: string };

export function createRelayTransport(baseUrl: string): MessageTransport {
  const url = (thread: string) => `${baseUrl}/threads/${encodeURIComponent(thread)}/messages`;

  return {
    async load(thread) {
      const response = await fetch(url(thread));
      if (!response.ok) throw new Error(`Relay answered ${response.status}.`);
      const messages = (await response.json()) as Wire[];
      return messages.map((m) => ({ ...m, index: BigInt(m.index), sentAt: BigInt(m.sentAt) }));
    },

    async append(message) {
      const wire: Wire = { ...message, index: message.index.toString(), sentAt: message.sentAt.toString() };
      const response = await fetch(url(message.thread), {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(wire),
      });
      if (response.status === 409) throw new ThreadChangedError("The thread has changed. Send again.");
      if (!response.ok) throw new Error(`Relay answered ${response.status}.`);
    },
  };
}
