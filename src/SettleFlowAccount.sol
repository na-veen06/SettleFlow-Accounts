// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";

import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

/// @title SettleFlowAccount
/// @notice Merchant-owned ERC-4337 smart account.
contract SettleFlowAccount is BaseAccount {
    using MessageHashUtils for bytes32;

    IEntryPoint private immutable _entryPoint;

    address public immutable owner;

    error InvalidOwner();
    error InvalidEntryPoint();
    error Unauthorized();
    error InvalidTarget();

    constructor(IEntryPoint entryPoint_, address owner_) {
        if (owner_ == address(0)) revert InvalidOwner();

        if (address(entryPoint_) == address(0)) {
            revert InvalidEntryPoint();
        }

        _entryPoint = entryPoint_;
        owner = owner_;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyOwnerOrEntryPoint() {
        if (msg.sender != owner && msg.sender != address(_entryPoint)) {
            revert Unauthorized();
        }
        _;
    }

    /// @notice Returns the trusted ERC-4337 EntryPoint.
    function entryPoint() public view override returns (IEntryPoint) {
        return _entryPoint;
    }

    /// @notice Executes an authorized transaction.
    function execute(address target, uint256 value, bytes calldata data) external onlyOwnerOrEntryPoint {
        (bool success, bytes memory result) = target.call{value: value}(data);

        if (target == address(0)) revert InvalidTarget();

        if (!success) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
    }

    /// @notice Validates the owner's UserOperation signature.
    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        view
        override
        returns (uint256)
    {
        bytes32 digest = userOpHash.toEthSignedMessageHash();

        (address recovered, ECDSA.RecoverError error,) = ECDSA.tryRecover(digest, userOp.signature);

        if (error != ECDSA.RecoverError.NoError || recovered != owner) {
            return 1;
        }

        return 0;
    }

    /// @notice Returns the account's EntryPoint deposit.
    function getDeposit() external view returns (uint256) {
        return _entryPoint.balanceOf(address(this));
    }

    /// @notice Adds funds to the account's EntryPoint deposit.
    function addDeposit() external payable {
        _entryPoint.depositTo{value: msg.value}(address(this));
    }

    /// @notice Allows the owner to withdraw deposited funds.
    function withdrawDepositTo(address payable recipient, uint256 amount) external onlyOwner {
        _entryPoint.withdrawTo(recipient, amount);
    }

    /// @notice Allows the account to receive native tokens.
    receive() external payable {}
}
