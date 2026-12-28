# Frontend

Existing React/Vite UI, now connected to the deployed local ProofBounty contracts.

Start everything from the repository root:

```sh
docker compose up --build -d
```

Open **http://localhost:3000**. The read-only bounty list uses real Escrow events/state without a
wallet. Connect a local test wallet (chain 31337, RPC http://127.0.0.1:8545) to create a bounty through
an actual transaction, or to register messaging keys and use encrypted relay conversations.

[Local development instructions](../docs/local-development.md) document full deployment, wallet
accounts, generated addresses/ABIs, reset detection, ports, mock mode, relay scope and tests.
There is no hardcoded default KeyRegistry address. The runtime manifest is generated automatically.

Standalone environment variables:

| Variable | Default |
| --- | --- |
| VITE_RPC_URL | http://127.0.0.1:8545 |
| VITE_RELAY_URL | http://127.0.0.1:8787 |
| VITE_DATA_MODE | chain; set mock explicitly for nontransactional sample bounties |

```sh
npm run dev          # port 3000, source hot reload
npm run typecheck
npm test             # existing cryptography/messaging unit tests
npm run build
npm run preview
npm run test:browser  # Playwright; requires running local services and installed Chromium
```

Juror assignments/voting/appeals and report-specific PoC delivery screens remain future work.
No commit salt is generated or stored by the current UI. Title/scope text is local public metadata,
while bounty amounts, hashes, owner and state come from the chain.
