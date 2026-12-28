# Local development only. No private keys, RPC secrets or production configuration are baked in.
FROM node:24-bookworm-slim AS contracts
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY package.json package-lock.json ./
RUN git config --global url."https://github.com/".insteadOf ssh://git@github.com/ \
    && npm ci --ignore-scripts
COPY hardhat.config.ts tsconfig.json ./
COPY contracts ./contracts
COPY ignition/modules ./ignition/modules
COPY scripts ./scripts
COPY docker ./docker
RUN npm run compile
EXPOSE 8545
CMD ["npx", "hardhat", "node", "--network", "hardhatMainnet", "--hostname", "0.0.0.0"]

FROM node:24-bookworm-slim AS frontend
WORKDIR /app/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --ignore-scripts
COPY frontend/ ./
EXPOSE 3000
CMD ["npm", "run", "dev", "--", "--host", "0.0.0.0", "--strictPort"]

FROM node:24-bookworm-slim AS relay
WORKDIR /app
COPY relay ./relay
ENV RELAY_HOST=0.0.0.0 RELAY_PORT=8787 RELAY_DATA=/data/messages.jsonl
EXPOSE 8787
CMD ["node", "relay/server.js"]
