import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";
import KeyRegistryModule from "./KeyRegistry.js";

export default buildModule("PlatformModule", (m) => {
  const { keyRegistry } = m.useModule(KeyRegistryModule);
  const deliverySigner = m.getParameter<string>("deliverySigner");
  const arbitration = m.contract("Arbitration");
  const escrow = m.contract("BountyEscrow");
  const submissions = m.contract("Submissions", [escrow, arbitration, deliverySigner]);

  m.call(escrow, "linkSubmissions", [submissions]);
  m.call(arbitration, "linkSubmissions", [submissions]);

  return { arbitration, escrow, keyRegistry, submissions };
});
