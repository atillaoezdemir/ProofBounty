import { createContext, useContext, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { DATA_MODE } from "../contracts";
import { loadDeployment, type Deployment } from "./deployment";
const Context = createContext<{ deployment?: Deployment; error?: string; loading: boolean }>({ loading: true });
export function DeploymentProvider({ children }: { children: ReactNode }) {
  const query = useQuery({ queryKey: ["local-deployment"], queryFn: loadDeployment,
    enabled: DATA_MODE === "chain", refetchInterval: 4000, retry: false });
  return <Context.Provider value={{ deployment: query.isError ? undefined : query.data,
    error: query.error?.message, loading: DATA_MODE === "chain" && query.isPending }}>{children}</Context.Provider>;
}
export function useDeployment() { return useContext(Context); }
