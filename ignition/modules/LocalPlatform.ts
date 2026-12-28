import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";
import { keccak256, parseEther, toHex } from "viem";
import PlatformModule from "./Platform.js";

export const localBountyMetadata = {
  title: "Local demo bounty",
  scope: "Local demo API: inspect the committed example version only.",
};

// LOCAL FIXTURE ONLY. Mock randomness and illustrative economics are not deployment policy.
export default buildModule("LocalPlatformModule", (m) => {
  const platform = m.useModule(PlatformModule);
  const { arbitration, escrow, keyRegistry } = platform;
  const randomness = m.contract("MockRandomnessProvider");
  const company = m.getAccount(0);
  m.call(arbitration, "configure", [{
    minimumStake: parseEther("0.1"), caseCollateral: parseEther("0.1"),
    jurorFee: parseEther("0.001"), standbyFee: parseEther("0.0005"), appealBond: parseEther("0.02"),
    selectionPeriod: 3600n, evidencePeriod: 3600n, commitPeriod: 3600n, revealPeriod: 3600n,
    appealPeriod: 86400n, suspensionPeriod: 604800n, faultThreshold: 2,
    losingCompensationBps: 2500, abortedCompensationBps: 0,
    penaltyRemainderRecipient: company, forfeitedBondRecipient: company,
  }, randomness, keyRegistry]);

  // Keep the existing 33-account demo layout; encryption keys come from the wallet flow.
  for (let i = 3; i < 33; i++) {
    const from = m.getAccount(i);
    const registration = m.call(arbitration, "registerJuror", [], { from, id: `RegisterJuror${i}` });
    m.call(arbitration, "stake", [], {
      from, id: `StakeJuror${i}`, value: parseEther("1"), after: [registration],
    });
  }

  m.call(escrow, "createBounty", [{
    reward: parseEther("1"), scopeHash: keccak256(toHex(localBountyMetadata.scope)),
    versionHashes: [keccak256(toHex("local-demo-v1"))], knownIssuesHash: keccak256(toHex("none")),
    submissionBond: parseEther("0.01"), rejectionBond: parseEther("0.02"), disputeBond: parseEther("0.03"),
    revealPeriod: 86400n, decisionPeriod: 86400n, appealPeriod: 86400n, noticePeriod: 86400n,
  }], { from: company, value: parseEther("1") });

  return { ...platform, randomness };
});
