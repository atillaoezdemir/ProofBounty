# ProofBounty

A decentralized bug bounty platform. Companies post bounties for their systems on-chain and
lock the reward in escrow; whitehats are paid by transparent rules instead of one party's decision.

> We do not eliminate the intermediary entirely; we replace one party's arbitrary decision with a
> mechanism whose rules are visible to everyone.

Student project for the course "Blockchain und Smart Contracts".

**Status:** interfaces and contract skeletons are in place; the contract logic is being implemented.

## Documentation

- [docs/architecture.md](docs/architecture.md) — vision, scope, roles, mechanisms, lifecycle,
  arbitration
- [docs/decisions.md](docs/decisions.md) — decision log with dates and rationale
- [docs/open-questions.md](docs/open-questions.md) — unresolved items
- [AGENTS.md](AGENTS.md) — entry point and working rules for AI coding tools
- [Pitch deck](https://claude.ai/artifact/J7aFZxpPjfZP4AtQpxwcfP) — the 5-minute project pitch

Tasks are tracked in GitLab issues and boards.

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
