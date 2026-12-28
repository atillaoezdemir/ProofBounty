/** All contract addresses and ABIs come from the verified runtime deployment manifest. */
export const RPC_URL = import.meta.env.VITE_RPC_URL ?? "http://127.0.0.1:8545";
export const RELAY_URL = import.meta.env.VITE_RELAY_URL ?? "http://127.0.0.1:8787";
export const DATA_MODE = import.meta.env.VITE_DATA_MODE === "mock" ? "mock" : "chain";
