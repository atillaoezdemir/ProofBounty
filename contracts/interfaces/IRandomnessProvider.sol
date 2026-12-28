// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

/// @notice Asynchronous provider. The provider must authenticate and verify its entropy source.
interface IRandomnessProvider {
  function requestRandomness() external returns (uint256 requestId);
}

interface IRandomnessReceiver {
  function receiveRandomness(uint256 requestId, uint256 seed) external;
}
