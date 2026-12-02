// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Arbitration} from "../Arbitration.sol";

/// @dev Test-only access to the hooks that panel selection and settlement will use.
contract ArbitrationHarness is Arbitration {
  function lockJurorStake(uint256 disputeId, address juror) external {
    _lockJurorStake(disputeId, juror);
  }

  function unlockJurorStake(uint256 disputeId, address juror) external {
    _unlockJurorStake(disputeId, juror);
  }
}
