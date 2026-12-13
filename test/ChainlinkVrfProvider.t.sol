// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;
import {Test} from "forge-std/Test.sol";
import {ChainlinkVrfProvider, IVrfCoordinator} from "../contracts/randomness/ChainlinkVrfProvider.sol";
import {IRandomnessReceiver} from "../contracts/interfaces/IRandomnessProvider.sol";

contract CoordinatorStub is IVrfCoordinator {
  Request private last;
  function requestRandomWords(Request calldata request) external returns (uint256) { last = request; return 1; }
  function getRequest() external view returns (Request memory) { return last; }
  function fulfill(ChainlinkVrfProvider adapter, uint256 id, uint256 word) external {
    uint256[] memory words = new uint256[](1);
    words[0] = word;
    adapter.rawFulfillRandomWords(id, words);
  }
}

/// @dev Verifies ABI/authentication/relay only. It does NOT test Chainlink's cryptographic verifier.
contract ChainlinkVrfProviderTest is Test, IRandomnessReceiver {
  CoordinatorStub private coordinator;
  ChainlinkVrfProvider private adapter;
  uint256 private receivedId;
  uint256 private receivedSeed;

  function setUp() public {
    coordinator = new CoordinatorStub();
    adapter = new ChainlinkVrfProvider(coordinator, keccak256("key hash"), 7, 3, 150_000, true);
    adapter.setConsumer(address(this));
  }
  function receiveRandomness(uint256 id, uint256 seed) external {
    require(msg.sender == address(adapter));
    receivedId = id;
    receivedSeed = seed;
  }
  function test_CoordinatorRequestAbiAndDeferredVerifiedEntropyDelivery() public {
    uint256 id = adapter.requestRandomness();
    IVrfCoordinator.Request memory request = coordinator.getRequest();
    assertEq(request.keyHash, keccak256("key hash"));
    assertEq(request.subId, 7);
    assertEq(request.requestConfirmations, 3);
    assertEq(request.callbackGasLimit, 150_000);
    assertEq(request.numWords, 1);
    assertEq(request.extraArgs, abi.encodeWithSelector(bytes4(keccak256("VRF ExtraArgsV1")), true));
    coordinator.fulfill(adapter, id, 42);
    assertEq(receivedId, 0);
    adapter.deliver(id);
    assertEq(receivedId, id);
    assertEq(receivedSeed, 42);
  }
  function test_OnlyCoordinatorCanFulfillAndOnlyConsumerCanRequest() public {
    vm.prank(address(0xBAD));
    vm.expectRevert();
    adapter.requestRandomness();
    uint256[] memory words = new uint256[](1);
    vm.expectRevert();
    adapter.rawFulfillRandomWords(1, words);
    vm.expectRevert();
    adapter.setConsumer(address(this));
  }
  function test_ZeroSeedDuplicateAndUnknownResponses() public {
    uint256 id = adapter.requestRandomness();
    coordinator.fulfill(adapter, 999, 44);
    assertFalse(adapter.fulfilled(999));
    coordinator.fulfill(adapter, id, 0);
    assertTrue(adapter.fulfilled(id));
    coordinator.fulfill(adapter, id, 77);
    assertEq(adapter.seed(id), 0);
    vm.expectRevert();
    adapter.deliver(999);
  }
}
