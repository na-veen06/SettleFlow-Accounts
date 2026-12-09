// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";

import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";

import {_packValidationData} from "account-abstraction/core/Helpers.sol";

import {UserOperationLib} from "account-abstraction/core/UserOperationLib.sol";

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

interface IInvoicePayment {
    function createInvoice(uint256 amount, uint256 dueDate) external returns (uint256 invoiceId);
}

/// @title SettleFlowAccount
/// @notice Merchant-owned ERC-4337 smart account.
contract SettleFlowAccount is BaseAccount {
    using MessageHashUtils for bytes32;
    using UserOperationLib for PackedUserOperation;

    IEntryPoint private immutable _entryPoint;

    address public immutable owner;

    /// @notice Permissions and remaining issuance limits
    /// for an authorized session key.
    struct SessionKey {
        address invoiceContract;
        uint48 validAfter;
        uint48 validUntil;
        uint256 maxInvoiceAmount;
        uint256 remainingInvoiceValue;
        uint256 remainingInvoiceCount;
        uint256 maxGasCostPerOperation;
        uint256 remainingGasBudget;
        bool active;
    }

    /// @notice Session configuration indexed by signer address.
    mapping(address => SessionKey) public sessionKeys;

    /// @notice Authorization generation used to invalidate
    /// approvals from previous session configurations.
    mapping(address => uint256) public sessionVersions;

    /// @notice An exact invoice authorized by the merchant.
    struct InvoiceApproval {
        address sessionKey;
        uint256 sessionVersion;
        uint256 amount;
        uint256 dueDate;
        bool approved;
        bool consumed;
    }

    /// @notice Input used for batch invoice approval.
    struct InvoiceApprovalInput {
        bytes32 approvalId;
        uint256 amount;
        uint256 dueDate;
    }

    /// @notice Merchant-approved invoice records.
    mapping(bytes32 => InvoiceApproval) public invoiceApprovals;

    error InvalidOwner();
    error InvalidEntryPoint();
    error Unauthorized();
    error InvalidTarget();
    error InvalidSessionKey();
    error InvalidSessionConfiguration();
    error SessionNotActive();
    error SessionNotYetValid();
    error SessionExpired();
    error SessionInvoiceAmountExceeded();
    error SessionInvoiceValueExceeded();
    error SessionInvoiceCountExceeded();
    error InvalidApprovalId();
    error InvalidApproval();
    error ApprovalAlreadyExists();
    error ApprovalAlreadyConsumed();
    error ApprovalMismatch();
    error EmptyApprovalBatch();
    error InvalidSessionVersion();

    /// @notice Emitted when the owner authorizes a session key.
    event SessionKeyAuthorized(
        address indexed sessionKey,
        address indexed invoiceContract,
        uint256 indexed version,
        uint48 validAfter,
        uint48 validUntil,
        uint256 maxInvoiceAmount,
        uint256 maxInvoiceValue,
        uint256 maxInvoiceCount,
        uint256 maxGasCostPerOperation,
        uint256 gasBudget
    );

    /// @notice Emitted when the owner revokes a session key.
    event SessionKeyRevoked(address indexed sessionKey, uint256 indexed version);

    event InvoiceApproved(
        bytes32 indexed approvalId,
        address indexed sessionKey,
        uint256 indexed sessionVersion,
        uint256 amount,
        uint256 dueDate
    );

    event InvoiceApprovalRevoked(bytes32 indexed approvalId);

    event ApprovedInvoiceExecuted(
        bytes32 indexed approvalId, address indexed sessionKey, uint256 indexed invoiceId, uint256 amount
    );

    event SessionGasReserved(
        address indexed sessionKey, bytes32 indexed userOpHash, uint256 reservedGasCost, uint256 remainingGasBudget
    );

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
        if (target == address(0)) revert InvalidTarget();

        (bool success, bytes memory result) = target.call{value: value}(data);

        if (!success) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
    }

    /// @notice Authorizes a session key with restricted invoice
    /// issuance permissions and native-token gas limits.
    function authorizeSessionKey(
        address sessionKey,
        address invoiceContract,
        uint48 validAfter,
        uint48 validUntil,
        uint256 maxInvoiceAmount,
        uint256 maxInvoiceValue,
        uint256 maxInvoiceCount,
        uint256 maxGasCostPerOperation,
        uint256 gasBudget
    ) external onlyOwner {
        if (
            sessionKey == address(0) || sessionKey == owner || sessionKey == address(this)
                || sessionKey == address(_entryPoint)
        ) {
            revert InvalidSessionKey();
        }

        if (
            invoiceContract == address(0) || invoiceContract == address(this) || invoiceContract == address(_entryPoint)
                || invoiceContract.code.length == 0 || validUntil <= validAfter || validUntil <= block.timestamp
                || maxInvoiceAmount == 0 || maxInvoiceValue == 0 || maxInvoiceCount == 0
                || maxInvoiceAmount > maxInvoiceValue || maxGasCostPerOperation == 0 || gasBudget == 0
                || maxGasCostPerOperation > gasBudget
        ) {
            revert InvalidSessionConfiguration();
        }

        uint256 version = ++sessionVersions[sessionKey];

        sessionKeys[sessionKey] = SessionKey({
            invoiceContract: invoiceContract,
            validAfter: validAfter,
            validUntil: validUntil,
            maxInvoiceAmount: maxInvoiceAmount,
            remainingInvoiceValue: maxInvoiceValue,
            remainingInvoiceCount: maxInvoiceCount,
            maxGasCostPerOperation: maxGasCostPerOperation,
            remainingGasBudget: gasBudget,
            active: true
        });

        emit SessionKeyAuthorized(
            sessionKey,
            invoiceContract,
            version,
            validAfter,
            validUntil,
            maxInvoiceAmount,
            maxInvoiceValue,
            maxInvoiceCount,
            maxGasCostPerOperation,
            gasBudget
        );
    }

    /// @notice Revokes an authorized session key.
    /// @dev Invalidates approvals associated with the current session.
    function revokeSessionKey(address sessionKey) external onlyOwner {
        SessionKey storage session = sessionKeys[sessionKey];

        if (!session.active) {
            revert SessionNotActive();
        }

        session.active = false;

        uint256 version = ++sessionVersions[sessionKey];

        emit SessionKeyRevoked(sessionKey, version);
    }

    /// @notice Approves multiple exact invoice records.
    /// @dev Only the merchant owner can approve invoices.
    function approveInvoices(address sessionKey, InvoiceApprovalInput[] calldata approvals) external onlyOwner {
        SessionKey storage session = sessionKeys[sessionKey];

        if (!session.active) {
            revert SessionNotActive();
        }

        if (block.timestamp > session.validUntil) {
            revert SessionExpired();
        }

        if (approvals.length == 0) {
            revert EmptyApprovalBatch();
        }

        uint256 version = sessionVersions[sessionKey];

        for (uint256 i = 0; i < approvals.length; i++) {
            InvoiceApprovalInput calldata item = approvals[i];

            if (item.approvalId == bytes32(0)) {
                revert InvalidApprovalId();
            }

            InvoiceApproval storage existing = invoiceApprovals[item.approvalId];

            if (existing.sessionKey != address(0)) {
                revert ApprovalAlreadyExists();
            }

            if (item.amount == 0 || item.amount > session.maxInvoiceAmount) {
                revert InvalidApproval();
            }

            if (item.dueDate != 0 && item.dueDate <= block.timestamp) {
                revert InvalidApproval();
            }

            invoiceApprovals[item.approvalId] = InvoiceApproval({
                sessionKey: sessionKey,
                sessionVersion: version,
                amount: item.amount,
                dueDate: item.dueDate,
                approved: true,
                consumed: false
            });

            emit InvoiceApproved(item.approvalId, sessionKey, version, item.amount, item.dueDate);
        }
    }

    /// @notice Revokes an unused invoice approval.
    function revokeInvoiceApproval(bytes32 approvalId) external onlyOwner {
        InvoiceApproval storage approval = invoiceApprovals[approvalId];

        if (!approval.approved) {
            revert InvalidApproval();
        }

        if (approval.consumed) {
            revert ApprovalAlreadyConsumed();
        }

        approval.approved = false;

        emit InvoiceApprovalRevoked(approvalId);
    }

    /// @notice Executes an exact merchant-approved invoice.
    /// @dev Session signatures must be validated by EntryPoint.
    function executeSessionInvoice(
        address sessionKey,
        uint256 sessionVersion,
        bytes32 approvalId,
        uint256 amount,
        uint256 dueDate
    ) external {
        if (msg.sender != address(_entryPoint)) {
            revert Unauthorized();
        }

        SessionKey storage session = sessionKeys[sessionKey];

        if (!session.active) {
            revert SessionNotActive();
        }

        if (sessionVersion != sessionVersions[sessionKey]) {
            revert InvalidSessionVersion();
        }

        if (block.timestamp < session.validAfter) {
            revert SessionNotYetValid();
        }

        if (block.timestamp > session.validUntil) {
            revert SessionExpired();
        }

        InvoiceApproval storage approval = invoiceApprovals[approvalId];

        if (!approval.approved) {
            revert InvalidApproval();
        }

        if (approval.consumed) {
            revert ApprovalAlreadyConsumed();
        }

        if (
            approval.sessionKey != sessionKey || approval.sessionVersion != sessionVersion || approval.amount != amount
                || approval.dueDate != dueDate
        ) {
            revert ApprovalMismatch();
        }

        if (amount == 0 || amount > session.maxInvoiceAmount) {
            revert SessionInvoiceAmountExceeded();
        }

        if (amount > session.remainingInvoiceValue) {
            revert SessionInvoiceValueExceeded();
        }

        if (session.remainingInvoiceCount == 0) {
            revert SessionInvoiceCountExceeded();
        }

        // Consume authorization before external interaction.
        approval.consumed = true;

        session.remainingInvoiceValue -= amount;
        session.remainingInvoiceCount -= 1;

        uint256 invoiceId = IInvoicePayment(session.invoiceContract).createInvoice(amount, dueDate);

        emit ApprovedInvoiceExecuted(approvalId, sessionKey, invoiceId, amount);
    }

    /// @notice Validates owner or restricted session signatures.
    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        override
        returns (uint256)
    {
        bytes32 digest = userOpHash.toEthSignedMessageHash();

        (address recovered, ECDSA.RecoverError error,) = ECDSA.tryRecover(digest, userOp.signature);

        if (error != ECDSA.RecoverError.NoError) {
            return 1;
        }

        // Owner retains unrestricted authorization.
        if (recovered == owner) {
            return 0;
        }

        // Validate restricted session authorization.
        return _validateSessionSignature(userOp, userOpHash, recovered);
    }

    /// @notice Validates a restricted session-signed UserOperation
    /// and reserves its maximum gas cost.
    function _validateSessionSignature(PackedUserOperation calldata userOp, bytes32 userOpHash, address signer)
        internal
        returns (uint256)
    {
        SessionKey storage session = sessionKeys[signer];

        if (!session.active) {
            return 1;
        }

        // Only support deployed accounts without paymasters.
        if (userOp.initCode.length != 0 || userOp.paymasterAndData.length != 0) {
            return 1;
        }

        // Four-byte selector plus five static ABI arguments.
        if (userOp.callData.length != 164) {
            return 1;
        }

        // Session keys cannot access unrestricted execute().
        if (bytes4(userOp.callData[:4]) != this.executeSessionInvoice.selector) {
            return 1;
        }

        // Reject noncanonical ABI address encodings before decoding.
        if (uint256(bytes32(userOp.callData[4:36])) > type(uint160).max) {
            return 1;
        }

        (address sessionKey, uint256 sessionVersion, bytes32 approvalId, uint256 amount, uint256 dueDate) =
            abi.decode(userOp.callData[4:], (address, uint256, bytes32, uint256, uint256));

        // Bind the requested session to the recovered signer.
        if (sessionKey != signer || sessionVersion != sessionVersions[signer]) {
            return 1;
        }

        // Enforce exact merchant approval.
        InvoiceApproval storage approval = invoiceApprovals[approvalId];

        if (
            !approval.approved || approval.consumed || approval.sessionKey != signer
                || approval.sessionVersion != sessionVersion || approval.amount != amount || approval.dueDate != dueDate
        ) {
            return 1;
        }

        // Enforce session invoice issuance limits.
        if (
            amount == 0 || amount > session.maxInvoiceAmount || amount > session.remainingInvoiceValue
                || session.remainingInvoiceCount == 0
        ) {
            return 1;
        }

        // Bound numeric fields before calculating maximum cost.
        if (
            userOp.preVerificationGas > type(uint120).max || userOp.unpackCallGasLimit() > type(uint120).max
                || userOp.unpackVerificationGasLimit() > type(uint120).max
                || userOp.unpackMaxFeePerGas() > type(uint120).max
                || userOp.unpackMaxPriorityFeePerGas() > userOp.unpackMaxFeePerGas()
        ) {
            return 1;
        }

        uint256 maxGasCost = _calculateMaxGasCost(userOp);

        // Enforce native-token gas limits.
        if (maxGasCost == 0 || maxGasCost > session.maxGasCostPerOperation || maxGasCost > session.remainingGasBudget) {
            return 1;
        }

        // Reserve the maximum cost during validation.
        session.remainingGasBudget -= maxGasCost;

        emit SessionGasReserved(signer, userOpHash, maxGasCost, session.remainingGasBudget);

        return _packValidationData(false, session.validUntil, session.validAfter);
    }

    /// @notice Calculates the maximum prefund for a UserOperation.
    /// @dev Supports deployed accounts without paymasters.
    function _calculateMaxGasCost(PackedUserOperation calldata userOp) internal pure returns (uint256) {
        uint256 callGasLimit = userOp.unpackCallGasLimit();

        uint256 verificationGasLimit = userOp.unpackVerificationGasLimit();

        uint256 maxFeePerGas = userOp.unpackMaxFeePerGas();

        uint256 totalGas = callGasLimit + verificationGasLimit + userOp.preVerificationGas;

        return totalGas * maxFeePerGas;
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
