// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

/// @notice Optional additive callback. An administrative closure is NOT an INVALID ruling.
interface IArbitrationAbortReceiver {
  function onArbitrationAborted(uint256 submissionId) external;
}
