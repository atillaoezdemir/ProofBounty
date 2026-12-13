// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {KeyRegistry} from "../contracts/KeyRegistry.sol";
import {IKeyRegistry} from "../contracts/interfaces/IKeyRegistry.sol";
import {Test} from "forge-std/Test.sol";

contract KeyRegistryTest is Test {
  KeyRegistry registry;

  address alice = address(0xA11CE);
  address bob = address(0xB0B);
  bytes key1 = abi.encodePacked(keccak256("key 1"));
  bytes key2 = abi.encodePacked(keccak256("key 2"));

  function setUp() public {
    registry = new KeyRegistry();
  }

  function test_UnsetKeyIsEmpty() public view {
    assertEq(registry.keyOf(alice).length, 0);
  }

  function test_SetKey() public {
    vm.expectEmit(address(registry));
    emit IKeyRegistry.KeySet(alice, key1);
    vm.prank(alice);
    registry.setKey(key1);
    assertEq(registry.keyOf(alice), key1);
    assertEq(registry.keyOf(bob).length, 0);
  }

  function test_ReplaceKey() public {
    vm.startPrank(alice);
    registry.setKey(key1);
    registry.setKey(key2);
    vm.stopPrank();
    assertEq(registry.keyOf(alice), key2);
  }

  function test_UsersHaveSeparateKeys() public {
    vm.prank(alice);
    registry.setKey(key1);
    vm.prank(bob);
    registry.setKey(key2);
    assertEq(registry.keyOf(alice), key1);
    assertEq(registry.keyOf(bob), key2);
  }

  function test_RejectsEmptyKey() public {
    vm.expectRevert(KeyRegistry.InvalidKeyLength.selector);
    registry.setKey("");
  }

  function testFuzz_RejectsWrongLength(bytes calldata publicKey) public {
    vm.assume(publicKey.length != 32);
    vm.expectRevert(KeyRegistry.InvalidKeyLength.selector);
    registry.setKey(publicKey);
  }

  function testFuzz_StoresAnyKeyOfRightLength(bytes32 publicKey) public {
    vm.prank(alice);
    registry.setKey(abi.encodePacked(publicKey));
    assertEq(registry.keyOf(alice), abi.encodePacked(publicKey));
  }
}
