# ProofBounty

A decentralized bug bounty platform. Companies post bounties for their systems on-chain and
lock the reward in escrow; whitehats are paid by transparent rules instead of one party's decision.

> We do not eliminate the intermediary entirely; we replace one party's arbitrary decision with a
> mechanism whose rules are visible to everyone.

Student project for the course "Blockchain und Smart Contracts".

**Status:** Arbitration MVP integrates real submissions and reward escrow, with commit-reveal,
3/5/7 appeals and one precommitted replacement wave per level. Economic deployment inputs and live testnet
validation remain open; see [the implementation and limitations](docs/arbitration-mvp.md).

## Documentation

- [docs/architecture.md](docs/architecture.md) — vision, scope, roles, mechanisms, lifecycle,
  arbitration
- [docs/decisions.md](docs/decisions.md) — decision log with dates and rationale
- [docs/arbitration-mvp.md](docs/arbitration-mvp.md) — implementation, policy inputs, integration, local demo and accepted limits
- [docs/open-questions.md](docs/open-questions.md) — unresolved items
- [AGENTS.md](AGENTS.md) — entry point and working rules for AI coding tools
- [Pitch deck](https://claude.ai/artifact/J7aFZxpPjfZP4AtQpxwcfP) — the 5-minute project pitch

Tasks are tracked in GitLab issues and boards.

## Local browser preview

```sh
docker compose up --build -d
```

Open **http://localhost:3000**. Compose starts Hardhat RPC (31337 / port 8545), actual contract
setup/seed, the existing relay (8787) and Vite with hot reload. Contract addresses/ABIs update
automatically after a node reset. The bounty list and create form use real local contracts.
Stop with `docker compose stop` or remove containers with `docker compose down`.
See [local-development.md](docs/local-development.md) for wallet import, custom ports, reset behavior,
what is still a prototype, juror UI limitations and browser tests. Local account keys are public test
keys printed by the node; no real wallet secret belongs in this environment.

## Requirements

- Node.js 22.10 or newer
- npm

## Install

```shell
npm install
```

## Build

```shell
npm run compile
```

## Test

```shell
npm test                 # all tests
npm run test:solidity    # Solidity (Foundry-style) tests only
npm run test:ts          # TypeScript tests only
npm run demo:arbitration # isolated local Level 1 integration fixture (mock randomness)
npm run test:relay       # relay tests
npm test --prefix frontend  # dApp tests
```

## Repository layout

```
contracts/    Solidity sources
test/         Solidity (*.t.sol) and TypeScript (*.ts) tests
scripts/      scripts
ignition/     deployment modules
frontend/     dApp (setup: frontend/README.md)
relay/        message relay server
docs/         project documentation
```

## Contributing

- Read the docs above before changing architecture or contract logic.
- When a decision is made or changed, update `docs/decisions.md` in the same merge request.
- Documentation, code, and comments are in English.
