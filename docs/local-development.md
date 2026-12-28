# Local development with Docker Compose

This is a local-only, disposable ETH environment. It uses actual ProofBounty contracts and an
explicitly insecure randomness mock. Economic fixture inputs are not team deployment decisions.
No database or new application backend is introduced. Existing React pages/styles are preserved.

## Start and stop

Requirements: Docker Engine and Docker Compose, a browser and optionally an injected wallet.
From the repository root:

```sh
docker compose config
docker compose up --build -d
docker compose ps
npm run verify:local
```

Open **http://localhost:3000**. Read-only bounty browsing works without a wallet. `verify:local`
needs root npm dependencies if run on the host; Compose itself does not need host Node/npm.

```sh
docker compose stop          # stop the four services
# Later:
docker compose up -d
# Remove containers/network, keeping relay history and runtime volume:
docker compose down
```

Hardhat state is in memory. It persists across browser reloads and deployment/frontend restarts
while the node process lives, but NOT across a node process restart. The deployment watcher detects
the new Hardhat instance, redeploys, relinks, configures and reseeds automatically. You do not need
to copy contract addresses. For a fresh demo chain, use `docker compose restart hardhat` and wait
until deployment is healthy again. This resets local ETH transactions/bounties. Relay ciphertext
history is separate and retained; thread IDs include the chain instance so old threads do not mix.

A full cleanup with `docker compose down -v` additionally deletes local relay history and generated
runtime information. Do not run that if you want to retain those development messages.

## Services and networking

| Service | Internal address | Browser/host address |
| --- | --- | --- |
| Hardhat | http://hardhat:8545 | http://127.0.0.1:8545 |
| Deployment watcher | no public HTTP server | publishes /runtime/deployment.json through Vite |
| React/Vite | http://frontend:3000 | http://localhost:3000 |
| Existing relay | http://relay:8787 | http://127.0.0.1:8787 |

Only loopback host ports are published. Browser RPC/wallet and relay settings use host addresses,
never `hardhat`, `frontend` or `relay` Docker DNS names. Compose dependencies wait for RPC, deployment
and relay health before starting the frontend. The frontend source is mounted read-only for Vite HMR.
Dependency/config changes require rebuilding the relevant image.

If a port is already in use, Docker reports a bind/allocated-port error. Copy `.env.example` to `.env`
and choose free ports, for example:

```dotenv
FRONTEND_PORT=3001
RPC_PORT=8546
RELAY_PORT=8788
```

Then rerun `docker compose up --build -d` and open http://localhost:3001. Compose supplies matching
browser RPC/relay URLs. Add the custom RPC port to your wallet as well. Ports are not production
credentials. Keep any unrelated API keys or real wallet secrets out of these files and Docker images.

## Deployment and reset protection

The image compiles the current Solidity code. `scripts/deploy-local.ts` uses ONLY the local node's
unlocked test accounts and rejects a non-Hardhat or non-31337 target. It deploys through Ignition's
`LocalPlatformModule`, which uses `PlatformModule` to deploy Arbitration, BountyEscrow, Submissions
and the existing KeyRegistry module, then links Submissions to both vaults. The local module adds
MockRandomnessProvider, the explicitly illustrative policy, 30 registered/staked jurors and one
open 1-ETH bounty. The script requires the documented 33-account node.

The reusable `ignition/modules/Platform.ts` takes an explicit `PlatformModule.deliverySigner`
parameter and makes no economic, randomness or seeding choices. The local script supplies account #2.
All deployments, links and seed transactions are journaled by Ignition. The local deployment ID includes
the Hardhat instance and a fingerprint of compiled contracts, modules and the publishing script.
Rerunning on the same instance/build resumes without relinking, restaking or creating another bounty;
a node reset or changed build gets a fresh deployment. Local journals under `ignition/deployments/local-*`
are ignored by Git. Neither a manual journal reset nor copying addresses is required.

The 33 accounts are: account #0 Company/deployer, #1 Whitehat, #2 delivery signer, #3–#32 jurors.
Juror encryption keys are NOT fabricated by the seed: publish a real key through the existing wallet
messaging flow before that juror becomes eligible. There is no seeded dispute or claim of actual PoC
execution in this preview.

The watcher compares the Hardhat instance and deployment fingerprint. It atomically publishes
fresh addresses, complete compiled ABIs, code hashes, deployment block and public seed metadata into
a shared volume. During deployment it publishes a not-ready marker. The frontend fetches this file at
runtime, verifies the live instance and every contract's code, and disables contract UI if stale.
Writes recheck the deployment immediately before asking the wallet. There is no guessed-address
fallback. Reloading after a reset must not show old bounties or submit transactions to an old address.

Generated manifests, artifacts, browser traces, local data and environment files are ignored by Git.
The manifest contains public addresses/ABIs only. The frontend displays current chain data and queries
BountyCreated events followed by getBounty; createBounty sends reward ETH and waits for confirmation.
Seed titles/scope text are public manifest metadata; newly created titles/scope text are saved only in
that browser, scoped to the instance/contract and checked against scopeHash. Another browser can still
read the bounty with a fallback title and the scope commitment. Shared metadata storage remains open.

## Wallet setup

Use a separate test wallet/browser profile. The node's printed test-account keys are public and have
no real value. Do not reuse a real account/seed phrase, send real ETH, or copy production credentials.

```sh
docker compose logs hardhat
```

Import only a test key printed for an account above, e.g. account #0 to create bounties. The keys are
intentionally NOT copied into this repository, frontend or `.env.example`.

| Wallet field | Value |
| --- | --- |
| Network name | ProofBounty local / Hardhat |
| RPC URL | http://127.0.0.1:8545 |
| Chain ID | 31337 |
| Currency | ETH |

Click **Connect wallet**. The existing injected-wallet flow requests accounts and, if necessary,
adds/switches to the configured local network. After a node reset, clear the wallet's local activity/
nonce history if it reports stale pending transactions. Confirm the deployment is ready first.
Automated browser tests use an EIP-1193 test bridge to unlocked local accounts, not a real MetaMask
extension or any imported secret; manual extension approval dialogs remain a user-side check.

## What the UI actually does

| Feature | Status |
| --- | --- |
| Home, network block status, connect/disconnect and network switch | Existing UI retained, live RPC |
| Bounty list/details | Real deployed Escrow reads, no wallet required |
| Create bounty | Real wallet transaction; final list survives page reload |
| Title/scope text | Local public metadata, not on-chain text storage |
| Messaging key registration/unlock | Real KeyRegistry transaction and wallet signature |
| Encrypted/signed conversation | Existing real relay; client encryption/signature/hash-chain checks |
| Submission/rejection/dispute/settlement screens | Not implemented; real flows exist in scripts/tests |
| Juror dashboard, assignments, roundId/deadlines, voting and appeal controls | Not implemented, separate next task |
| Simulated KYC information | Placeholder only, as in upstream |

To try messaging, use two test accounts that each create/register their messaging key. Enter the peer
address and send a message. The relay is running and integrated for generic encrypted conversations;
that is NOT the completed report-package, delivery-receipt or panel PoC evidence workflow.

Mock bounties remain an explicit standalone option: `VITE_DATA_MODE=mock npm run dev --prefix frontend`.
The UI labels that mode as demo data and sends no bounty transaction. A missing deployment NEVER
silently falls back to mocks. For standalone real mode, deploy first; the manifest is written into
ignored `frontend/public/runtime/` and served by Vite.

Future juror UI must obtain current roundId, distinguish original and replacement deadlines, and
save a fresh random salt/vote with full chain/contract/round/juror context BEFORE commit. It must offer
user-controlled encrypted recovery/export. A commitment hash cannot recover a lost salt; plaintext
localStorage or an unsaved in-memory salt is not a sufficient recovery design. This feature is not
implemented or claimed safe by the current preview.

## Host commands and tests

```sh
npm ci
npm ci --prefix frontend
npx hardhat node --network hardhatMainnet     # keep running in its own terminal
npm run deploy:local                        # Ignition deployment + seed + frontend manifest
npm run watch:deployment                    # optional restart watcher on the host
npm run relay
npm run dev --prefix frontend               # port 3000
```

`test/Deployment.ts` deploys the actual Ignition modules and checks bytecode, constructor addresses,
both Submissions links, the delivery signer, juror stakes and the seeded bounty.

The key-only Ignition command remains available as `npm run deploy:keys:local`. It does NOT
publish a complete application manifest. `npm run demo:arbitration` is unchanged: it creates an
isolated temporary Hardhat connection, runs an entire dispute and exits. It neither seeds nor reuses
the Compose node and does not change bounties visible in this browser preview.

```sh
npm test
npx tsc --noEmit
npm run demo:arbitration
npm run test:relay
npm run typecheck --prefix frontend
npm test --prefix frontend
npm run build --prefix frontend
npx --prefix frontend playwright install chromium
npm run test:browser --prefix frontend       # requires the running Compose environment
npm run verify:local
```

Browser checks cover loading a real seed bounty, wallet-backed creation/readback/reload, rejecting a
stale instance manifest, and actual KeyRegistry + encrypted signed relay messaging. Custom test ports
can be supplied with FRONTEND_URL, BROWSER_RPC_URL and BROWSER_RELAY_URL environment variables.
Browser traces/screenshots stay ignored. This is local verification, not a testnet VRF or security audit.

## Verification recorded for this change

- `docker compose config`, `docker compose up --build -d`, `docker compose ps`: passed; all four
  services healthy, with frontend/RPC/relay bound to the documented loopback ports.
- `verify:local`: frontend HTTP, chain 31337, matching live instance, all five deployed code hashes,
  both Submissions links, seeded 1-ETH bounty and 30 registered jurors verified.
- A real Hardhat-container restart changed the instance; the watcher republished the deployment and
  seed without manual address copying. A stale-manifest browser test independently refuses writes.
- Root suite: 140 passing (137 Solidity, including fuzz cases; 3 node:test), root typecheck passed.
- Frontend: 22 unit tests, typecheck and production build passed. Existing relay: 7 tests passed.
- Chromium: 4 browser tests passed, including a real bounty transaction/reload and real signed,
  encrypted relay messages. No application console error on the home smoke test.
- Isolated arbitration demo still produces no early reward, a final 1-ETH entitlement and successful
  claim; deployed Arbitration runtime is 23,051 bytes, under EIP-170.
- Dependency-audit and Vite chunk-size warnings from the existing dependency tree are not a completed
  dependency-security remediation. No testnet VRF, real PoC evidence delivery or independent audit is claimed.
