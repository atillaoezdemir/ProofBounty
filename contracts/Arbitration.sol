// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {IArbitration} from "./interfaces/IArbitration.sol";
import {Linked} from "./shared/Linked.sol";
import {NotImplemented} from "./shared/NotImplemented.sol";

contract Arbitration is IArbitration, Linked {
  mapping(address => Juror) private jurors;
  address[] private jurorPool;
  mapping(uint256 => mapping(address => bool)) private jurorStakeLocks;

  function registerJuror() external {
    require(!jurors[msg.sender].registered, JurorAlreadyRegistered());
    jurors[msg.sender].registered = true;
    jurorPool.push(msg.sender);
    emit JurorRegistered(msg.sender);
  }

  function stake() external payable {
    Juror storage juror = jurors[msg.sender];
    require(juror.registered, JurorNotRegistered());
    require(msg.value != 0, InvalidStakeAmount());
    juror.stake += msg.value;
    emit JurorStaked(msg.sender, msg.value);
  }

  function unstake(uint256 amount) external {
    Juror storage juror = jurors[msg.sender];
    require(juror.registered, JurorNotRegistered());
    require(amount != 0, InvalidStakeAmount());
    require(juror.activePanels == 0, StakeLocked());
    require(amount <= juror.stake, InsufficientStake());

    // Update before calling the recipient, so callbacks cannot withdraw the same stake twice.
    juror.stake -= amount;
    (bool sent, ) = payable(msg.sender).call{value: amount}("");
    require(sent, StakeTransferFailed());
    emit JurorUnstaked(msg.sender, amount);
  }

  function getJuror(address juror) external view returns (Juror memory) {
    return jurors[juror];
  }

  function getJurorCount() external view returns (uint256) {
    return jurorPool.length;
  }

  function getJurorAt(uint256 index) external view returns (address) {
    return jurorPool[index];
  }

  function isJurorStakeLocked(uint256 disputeId, address juror) external view returns (bool) {
    return jurorStakeLocks[disputeId][juror];
  }

  /// @dev Called by panel selection in this contract. No external caller may create a lock.
  /// The full stake, including later deposits, stays locked until every panel releases it.
  function _lockJurorStake(uint256 disputeId, address jurorAddress) internal {
    Juror storage juror = jurors[jurorAddress];
    require(juror.registered, JurorNotRegistered());
    require(juror.stake != 0, InvalidStakeAmount());
    require(!jurorStakeLocks[disputeId][jurorAddress], JurorAlreadyOnPanel());
    jurorStakeLocks[disputeId][jurorAddress] = true;
    juror.activePanels += 1;
    emit JurorStakeLocked(disputeId, jurorAddress);
  }

  /// @dev Called by dispute settlement after rewards and penalties have been applied.
  /// Each dispute releases only its own lock; other panels keep the stake locked.
  function _unlockJurorStake(uint256 disputeId, address jurorAddress) internal {
    require(jurorStakeLocks[disputeId][jurorAddress], JurorNotOnPanel());
    delete jurorStakeLocks[disputeId][jurorAddress];
    jurors[jurorAddress].activePanels -= 1;
    emit JurorStakeUnlocked(disputeId, jurorAddress);
  }

  function openDispute(
    uint256,
    address,
    address,
    uint256,
    uint256
  ) external payable onlySubmissions returns (uint256) {
    revert NotImplemented();
  }
}
