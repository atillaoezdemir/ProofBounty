import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

export default buildModule("KeyRegistryModule", (m) => {
  const keyRegistry = m.contract("KeyRegistry");
  return { keyRegistry };
});
