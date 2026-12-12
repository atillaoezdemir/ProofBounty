# Frontend

The ProofBounty dApp: React, Vite and TypeScript, with viem and wagmi for wallet and network access.

## Requirements

- Node.js 22.12 or newer
- A browser wallet such as MetaMask

## Setup

Install the dependencies of the contracts and of the dApp, from the repository root:

```shell
npm install
npm install --prefix frontend
```

Start the local Hardhat network (chain id 31337, `http://127.0.0.1:8545`) and keep it running:

```shell
npx hardhat node
```

In a second terminal, deploy the key registry and start the message relay
(`http://127.0.0.1:8787`):

```shell
npm run deploy:local
npm run relay
```

Start the dApp in a third terminal and open http://localhost:3000:

```shell
npm run dev --prefix frontend
```

The header shows the current block when the node is reachable. After restarting the node, run
`npm run deploy:local` again. If the node fails to start with "Failed to parse build info", run
`npx hardhat clean`.

## Wallet

1. Import one of the test accounts printed by `npx hardhat node` into the wallet, preferably in a
   separate browser profile. Their private keys are public: use them on the local network only.
2. Click **Connect wallet**. The wallet asks for the account. If it is on another network, a
   second request adds and switches to Hardhat.

To add the network by hand:

| Field | Value |
| --- | --- |
| Name | Hardhat |
| RPC URL | `http://127.0.0.1:8545` |
| Chain ID | 31337 |
| Currency | ETH |

## Messages

The **Messages** section is the prototype of the off-chain messages (D-20, D-21, D-38, D-39).

1. Click **Create messaging key**. The wallet signs a fixed message, the dApp derives an X25519
   key pair from the signature and registers the public key in the key registry (one
   transaction). After a reload, **Unlock messages** asks for the signature again; the key is kept in memory
   only, per account, until the tab closes or the wallet disconnects.
2. Enter the address of another account that has created its key. The dApp remembers it per
   account. Both accounts share one
   conversation in the prototype.
3. Messages are encrypted for both participants, signed as EIP-712 typed data and linked by the
   hash of the previous message. The dApp verifies the whole conversation on every load and shows
   the conversation hash that is anchored on-chain with reveal, reject and dispute (D-22).

To try it alone, import two test accounts into the wallet and switch between them. The relay keeps
messages in `relay/data/messages.jsonl`; delete the file to start over.

## Configuration

Optional variables in `frontend/.env.local`:

| Variable | Default |
| --- | --- |
| `VITE_KEY_REGISTRY_ADDRESS` | `0x5FbDB2315678afecb367f032d93F642f64180aa3`, the first contract deployed on a fresh node |
| `VITE_RELAY_URL` | `http://127.0.0.1:8787` |

## Commands

Run in `frontend/`:

```
npm run dev          # development server on port 3000
npm test             # Vitest tests
npm run typecheck    # type check only
npm run build        # type check and production build in dist/
npm run preview      # serve the production build
```

## Layout

```
src/wagmi.ts         chain and wallet configuration
src/bounty.ts        types mirroring IBountyEscrow
src/bountyForm.ts    form values to createBounty parameters
src/hashes.ts        hashing of the bounty texts
src/contracts.ts     contract addresses and ABIs, relay URL
src/data/            useBounties hook and mock data
src/messaging/       messaging keys, encryption, hash chain, relay client, tests
src/components/      wallet, network status, bounty list, create form, messages
```

## Mock data

Until `BountyEscrow` is implemented (issue #1), bounties come from `src/data/mockBounties.ts`.
Created bounties are kept in memory, no transaction is sent, and a page reload resets the list.
To switch to the contract, change `src/data/useBounties.ts`. The contract returns no title and scope
text; where these are stored is open (see [../docs/open-questions.md](../docs/open-questions.md)).
