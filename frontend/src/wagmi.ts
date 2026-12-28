import { createConfig, http } from "wagmi";
import { hardhat } from "wagmi/chains";
import { injected } from "wagmi/connectors";
import { RPC_URL } from "./contracts";

/** The chain the dApp runs on. The demo testnet is added here once it is chosen. */
export const appChain = { ...hardhat, rpcUrls: { default: { http: [RPC_URL] } } };

export const config = createConfig({
  chains: [appChain],
  connectors: [injected()],
  transports: {
    [appChain.id]: http(RPC_URL),
  },
});

declare module "wagmi" {
  interface Register {
    config: typeof config;
  }
}
