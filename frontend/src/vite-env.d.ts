/// <reference types="vite/client" />

interface ImportMetaEnv {
  readonly VITE_RPC_URL?: string;
  readonly VITE_DATA_MODE?: "chain" | "mock";
  readonly VITE_RELAY_URL?: string;
}
