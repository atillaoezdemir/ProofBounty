// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IRandomnessProvider, IRandomnessReceiver} from "../interfaces/IRandomnessProvider.sol";

/// @dev VRF v2.5 coordinator ABI boundary. Proof verification is performed by that coordinator.
/// Reference: https://docs.chain.link/vrf/v2-5/subscription/get-a-random-number
interface IVrfCoordinator {
  struct Request {
    bytes32 keyHash;
    uint256 subId;
    uint16 requestConfirmations;
    uint32 callbackGasLimit;
    uint32 numWords;
    bytes extraArgs;
  }
  function requestRandomWords(Request calldata request) external returns (uint256 requestId);
}

/// @notice Fixed-coordinator VRF v2.5 adapter. Configure/fund its subscription before use.
/// Callback only stores verified entropy; anyone can deliver it to Arbitration afterwards.
contract ChainlinkVrfProvider is IRandomnessProvider {
  address public immutable owner = msg.sender;
  IVrfCoordinator public immutable coordinator;
  bytes32 public immutable keyHash;
  uint256 public immutable subscriptionId;
  uint16 public immutable confirmations;
  uint32 public immutable callbackGas;
  bool public immutable nativePayment;
  address public consumer;
  mapping(uint256 => bool) public requested;
  mapping(uint256 => bool) public fulfilled;
  mapping(uint256 => uint256) public seed;

  constructor(IVrfCoordinator coordinator_, bytes32 keyHash_, uint256 subId_, uint16 confirmations_, uint32 callbackGas_, bool nativePayment_) {
    require(address(coordinator_).code.length != 0 && keyHash_ != bytes32(0));
    require(confirmations_ != 0 && callbackGas_ != 0);
    coordinator = coordinator_;
    keyHash = keyHash_;
    subscriptionId = subId_;
    confirmations = confirmations_;
    callbackGas = callbackGas_;
    nativePayment = nativePayment_;
  }

  function setConsumer(address consumer_) external {
    require(msg.sender == owner && consumer == address(0) && consumer_.code.length != 0);
    consumer = consumer_;
  }

  function requestRandomness() external returns (uint256 id) {
    require(msg.sender == consumer);
    id = coordinator.requestRandomWords(IVrfCoordinator.Request({
      keyHash: keyHash, subId: subscriptionId, requestConfirmations: confirmations,
      callbackGasLimit: callbackGas, numWords: 1,
      extraArgs: abi.encodeWithSelector(bytes4(keccak256("VRF ExtraArgsV1")), nativePayment)
    }));
    require(id != 0 && !requested[id]);
    requested[id] = true;
  }

  function rawFulfillRandomWords(uint256 id, uint256[] calldata words) external {
    require(msg.sender == address(coordinator));
    if (!requested[id] || fulfilled[id] || words.length != 1) return;
    seed[id] = words[0];
    fulfilled[id] = true;
  }

  function deliver(uint256 id) external {
    require(fulfilled[id]);
    IRandomnessReceiver(consumer).receiveRandomness(id, seed[id]);
  }
}
