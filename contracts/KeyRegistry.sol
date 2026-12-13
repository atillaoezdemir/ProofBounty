// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IKeyRegistry} from "./interfaces/IKeyRegistry.sol";

/// @notice Stores each user's X25519 public key (D-39). A user can replace their key at any time.
contract KeyRegistry is IKeyRegistry {
  uint256 public constant KEY_LENGTH = 32;

  mapping(address user => bytes publicKey) private keys;

  error InvalidKeyLength();

  function setKey(bytes calldata publicKey) external {
    require(publicKey.length == KEY_LENGTH, InvalidKeyLength());
    keys[msg.sender] = publicKey;
    emit KeySet(msg.sender, publicKey);
  }

  /// @return The key, or empty bytes if the user has not set one.
  function keyOf(address user) external view returns (bytes memory) {
    return keys[user];
  }
}
