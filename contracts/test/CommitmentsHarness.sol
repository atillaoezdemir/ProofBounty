// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Commitments} from "../shared/Commitments.sol";

/// @dev Exposes the library for TypeScript tests.
contract CommitmentsHarness {
  function vote(
    uint256 chainId,
    address arbitration,
    uint256 disputeId,
    address juror,
    bool valid,
    bytes32 salt
  ) external pure returns (bytes32) {
    return Commitments.vote(chainId, arbitration, disputeId, juror, valid, salt);
  }

  function report(bytes32 reportHash, bytes32 salt, address whitehat) external pure returns (bytes32) {
    return Commitments.report(reportHash, salt, whitehat);
  }
}
