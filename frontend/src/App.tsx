import "./App.css";
import { DeploymentProvider, useDeployment } from "./data/DeploymentProvider";
import { DATA_MODE } from "./contracts";
import { BountyList } from "./components/BountyList";
import { ConnectWallet } from "./components/ConnectWallet";
import { CreateBounty } from "./components/CreateBounty";
import { Messages } from "./components/Messages";
import { NetworkStatus } from "./components/NetworkStatus";
import { useBounties } from "./data/useBounties";

export default function App() {
  return <DeploymentProvider><Dashboard /></DeploymentProvider>;
}

function Dashboard() {
  const { bounties, createBounty, error, loading } = useBounties();
  const deployment = useDeployment();

  return (
    <>
      <header className="header">
        <div className="container header-inner">
          <h1 className="logo">ProofBounty</h1>
          <NetworkStatus />
          <ConnectWallet />
        </div>
      </header>

      <main className="container main">
        <p role="status">{DATA_MODE === "mock" ? "Demo data — no blockchain transactions" : deployment.deployment ? "Local blockchain data — real test ETH transactions" : "Waiting for local contracts…"}</p>
        {deployment.error && <p role="alert">{deployment.error}</p>}
        {error && <p role="alert">{error}</p>}
        {loading && <p>Loading bounties…</p>}
        <CreateBounty onCreate={createBounty} ready={DATA_MODE === "mock" || !!deployment.deployment} />
        <BountyList bounties={bounties} />
        <Messages />
      </main>

      <footer className="footer">
        <div className="container">
          <p>ProofBounty: decentralized bug bounty platform</p>
        </div>
      </footer>
    </>
  );
}
