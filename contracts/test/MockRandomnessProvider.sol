// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;
import {IRandomnessProvider, IRandomnessReceiver} from "../interfaces/IRandomnessProvider.sol";

/// @dev TEST/LOCAL ONLY. The owner chooses seeds; this contract provides no random security.
contract MockRandomnessProvider is IRandomnessProvider {
  address public immutable owner = msg.sender;
  uint256 public nextRequestId = 1;
  bool public unavailable;
  mapping(uint256 => address) public receiver;
  function setUnavailable(bool value) external { require(msg.sender == owner); unavailable = value; }
  function requestRandomness() external returns (uint256 id) {
    require(!unavailable, "provider unavailable");
    id = nextRequestId++;
    receiver[id] = msg.sender;
  }
  function fulfill(uint256 id, uint256 seed) external {
    require(msg.sender == owner);
    IRandomnessReceiver(receiver[id]).receiveRandomness(id, seed);
  }
}
