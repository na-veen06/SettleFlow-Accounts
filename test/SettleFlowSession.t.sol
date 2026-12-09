// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

import {SettleFlowAccount} from "../src/SettleFlowAccount.sol";

import {MockInvoicePayment} from "./mocks/MockInvoicePayment.sol";

import {EntryPoint} from "account-abstraction/core/EntryPoint.sol";

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";

import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";

import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

contract SettleFlowSessionTest is Test {
    using MessageHashUtils for bytes32;

    SettleFlowAccount public account;
    EntryPoint public entryPoint;
    MockInvoicePayment public invoicePayment;

    address public owner;
    address public agent;
    address public attacker;
    address public beneficiary;

    uint256 public ownerKey;
    uint256 public agentKey;
    uint256 public attackerKey;

    uint48 public validAfter;
    uint48 public validUntil;

    uint256 public constant MAX_INVOICE_AMOUNT = 500e6;
    uint256 public constant MAX_INVOICE_VALUE = 5000e6;
    uint256 public constant MAX_INVOICE_COUNT = 50;

    uint256 public constant MAX_GAS_COST = 0.001 ether;
    uint256 public constant GAS_BUDGET = 0.01 ether;

    uint256 public constant CALL_GAS_LIMIT = 250_000;
    uint256 public constant VERIFICATION_GAS_LIMIT = 250_000;
    uint256 public constant PRE_VERIFICATION_GAS = 50_000;
    uint256 public constant MAX_FEE = 1 gwei;

    uint256 public constant RESERVED_GAS_COST =
        (CALL_GAS_LIMIT + VERIFICATION_GAS_LIMIT + PRE_VERIFICATION_GAS) *
            MAX_FEE;

    bytes32 public constant APPROVAL_ID = keccak256("invoice-001");

    uint256 public constant AMOUNT = 250e6;

    uint256 public dueDate;

    function setUp() public {
        vm.warp(1_800_000_000);

        (owner, ownerKey) = makeAddrAndKey("owner");
        (agent, agentKey) = makeAddrAndKey("agent");
        (attacker, attackerKey) = makeAddrAndKey("attacker");

        beneficiary = makeAddr("beneficiary");

        entryPoint = new EntryPoint();
        account = new SettleFlowAccount(entryPoint, owner);
        invoicePayment = new MockInvoicePayment();

        vm.deal(owner, 10 ether);
        vm.deal(address(account), 1 ether);

        validAfter = uint48(block.timestamp);
        validUntil = uint48(block.timestamp + 1 days);

        dueDate = block.timestamp + 30 days;

        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );
    }

    // ==========================================
    // Helpers
    // ==========================================

    function _authorize(
        uint256 maxAmount,
        uint256 maxValue,
        uint256 maxCount,
        uint256 maxGasCost,
        uint256 gasBudget
    ) internal {
        vm.prank(owner);

        account.authorizeSessionKey(
            agent,
            address(invoicePayment),
            validAfter,
            validUntil,
            maxAmount,
            maxValue,
            maxCount,
            maxGasCost,
            gasBudget
        );
    }

    function _approve(
        bytes32 approvalId,
        uint256 amount,
        uint256 invoiceDueDate
    ) internal {
        SettleFlowAccount.InvoiceApprovalInput[]
            memory approvals = new SettleFlowAccount.InvoiceApprovalInput[](1);

        approvals[0] = SettleFlowAccount.InvoiceApprovalInput({
            approvalId: approvalId,
            amount: amount,
            dueDate: invoiceDueDate
        });

        vm.prank(owner);

        account.approveInvoices(agent, approvals);
    }

    function _sessionCall(
        address sessionKey,
        uint256 version,
        bytes32 approvalId,
        uint256 amount,
        uint256 invoiceDueDate
    ) internal pure returns (bytes memory) {
        return
            abi.encodeCall(
                SettleFlowAccount.executeSessionInvoice,
                (sessionKey, version, approvalId, amount, invoiceDueDate)
            );
    }

    function _invoiceCall(
        bytes32 approvalId,
        uint256 amount
    ) internal view returns (bytes memory) {
        return
            _sessionCall(
                agent,
                account.sessionVersions(agent),
                approvalId,
                amount,
                dueDate
            );
    }

    function _buildUserOp(
        bytes memory callData
    ) internal view returns (PackedUserOperation memory userOp) {
        userOp.sender = address(account);

        userOp.nonce = entryPoint.getNonce(address(account), 0);

        userOp.initCode = hex"";

        userOp.callData = callData;

        userOp.accountGasLimits = bytes32(
            (VERIFICATION_GAS_LIMIT << 128) | CALL_GAS_LIMIT
        );

        userOp.preVerificationGas = PRE_VERIFICATION_GAS;

        userOp.gasFees = bytes32((MAX_FEE << 128) | MAX_FEE);

        userOp.paymasterAndData = hex"";
        userOp.signature = hex"";
    }

    function _signUserOp(
        PackedUserOperation memory userOp,
        uint256 privateKey
    ) internal view returns (PackedUserOperation memory) {
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            privateKey,
            userOpHash.toEthSignedMessageHash()
        );

        userOp.signature = abi.encodePacked(r, s, v);

        return userOp;
    }

    function _submit(PackedUserOperation memory userOp) internal {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);

        ops[0] = userOp;

        entryPoint.handleOps(ops, payable(beneficiary));
    }

    function _executeInvoice(bytes32 approvalId, uint256 amount) internal {
        PackedUserOperation memory userOp = _buildUserOp(
            _invoiceCall(approvalId, amount)
        );

        userOp = _signUserOp(userOp, agentKey);

        _submit(userOp);
    }

    function _expectSignatureFailure(
        PackedUserOperation memory userOp
    ) internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                IEntryPoint.FailedOp.selector,
                0,
                "AA24 signature error"
            )
        );

        _submit(userOp);
    }

    function _remainingLimits()
        internal
        view
        returns (
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 remainingGas
        )
    {
        (, , , , remainingValue, remainingCount, , remainingGas, ) = account
            .sessionKeys(agent);
    }

    function _isConsumed(
        bytes32 approvalId
    ) internal view returns (bool consumed) {
        (, , , , , consumed) = account.invoiceApprovals(approvalId);
    }

    // ==========================================
    // Session authorization tests
    // ==========================================

    function test_SessionConfiguration() public view {
        (
            address target,
            uint48 start,
            uint48 expiry,
            uint256 maxAmount,
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 maxGas,
            uint256 remainingGas,
            bool active
        ) = account.sessionKeys(agent);

        assertEq(target, address(invoicePayment));
        assertEq(start, validAfter);
        assertEq(expiry, validUntil);
        assertEq(maxAmount, MAX_INVOICE_AMOUNT);
        assertEq(remainingValue, MAX_INVOICE_VALUE);
        assertEq(remainingCount, MAX_INVOICE_COUNT);
        assertEq(maxGas, MAX_GAS_COST);
        assertEq(remainingGas, GAS_BUDGET);
        assertTrue(active);

        assertEq(account.sessionVersions(agent), 1);
    }

    function test_AttackerCannotAuthorizeSession() public {
        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        vm.prank(attacker);

        account.authorizeSessionKey(
            attacker,
            address(invoicePayment),
            validAfter,
            validUntil,
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );
    }

    function test_RejectZeroSessionKey() public {
        vm.expectRevert(SettleFlowAccount.InvalidSessionKey.selector);

        vm.prank(owner);

        account.authorizeSessionKey(
            address(0),
            address(invoicePayment),
            validAfter,
            validUntil,
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );
    }

    function test_RejectInvalidGasConfiguration() public {
        vm.expectRevert(SettleFlowAccount.InvalidSessionConfiguration.selector);

        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            1 ether,
            0.01 ether
        );
    }

    function test_RejectInvalidInvoiceConfiguration() public {
        vm.expectRevert(SettleFlowAccount.InvalidSessionConfiguration.selector);

        _authorize(1000e6, 500e6, MAX_INVOICE_COUNT, MAX_GAS_COST, GAS_BUDGET);
    }

    function test_AttackerCannotRevokeSession() public {
        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        vm.prank(attacker);

        account.revokeSessionKey(agent);
    }

    // ==========================================
    // Merchant approval tests
    // ==========================================

    function test_MerchantCanApproveInvoice() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        (
            address signer,
            uint256 version,
            uint256 amount,
            uint256 expiry,
            bool approved,
            bool consumed
        ) = account.invoiceApprovals(APPROVAL_ID);

        assertEq(signer, agent);
        assertEq(version, 1);
        assertEq(amount, AMOUNT);
        assertEq(expiry, dueDate);
        assertTrue(approved);
        assertFalse(consumed);
    }

    function test_MerchantCanApproveBatch() public {
        bytes32 secondId = keccak256("invoice-002");

        SettleFlowAccount.InvoiceApprovalInput[]
            memory approvals = new SettleFlowAccount.InvoiceApprovalInput[](2);

        approvals[0] = SettleFlowAccount.InvoiceApprovalInput({
            approvalId: APPROVAL_ID,
            amount: AMOUNT,
            dueDate: dueDate
        });

        approvals[1] = SettleFlowAccount.InvoiceApprovalInput({
            approvalId: secondId,
            amount: 300e6,
            dueDate: dueDate
        });

        vm.prank(owner);

        account.approveInvoices(agent, approvals);

        (, , , , bool firstApproved, ) = account.invoiceApprovals(APPROVAL_ID);

        (, , , , bool secondApproved, ) = account.invoiceApprovals(secondId);

        assertTrue(firstApproved);
        assertTrue(secondApproved);
    }

    function test_AgentCannotApproveInvoice() public {
        SettleFlowAccount.InvoiceApprovalInput[]
            memory approvals = new SettleFlowAccount.InvoiceApprovalInput[](1);

        approvals[0] = SettleFlowAccount.InvoiceApprovalInput({
            approvalId: APPROVAL_ID,
            amount: AMOUNT,
            dueDate: dueDate
        });

        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        vm.prank(agent);

        account.approveInvoices(agent, approvals);
    }

    function test_RejectDuplicateApprovalId() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        vm.expectRevert(SettleFlowAccount.ApprovalAlreadyExists.selector);

        _approve(APPROVAL_ID, AMOUNT, dueDate);
    }

    function test_RejectApprovalAboveMaximumAmount() public {
        vm.expectRevert(SettleFlowAccount.InvalidApproval.selector);

        _approve(APPROVAL_ID, MAX_INVOICE_AMOUNT + 1, dueDate);
    }

    function test_RejectZeroApprovalId() public {
        vm.expectRevert(SettleFlowAccount.InvalidApprovalId.selector);

        _approve(bytes32(0), AMOUNT, dueDate);
    }

    function test_RejectPastDueDate() public {
        vm.expectRevert(SettleFlowAccount.InvalidApproval.selector);

        _approve(APPROVAL_ID, AMOUNT, block.timestamp - 1);
    }

    // ==========================================
    // Successful EntryPoint execution
    // ==========================================

    function test_AgentCanExecuteApprovedInvoice() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        uint256 beneficiaryBefore = beneficiary.balance;

        _executeInvoice(APPROVAL_ID, AMOUNT);

        assertEq(invoicePayment.invoiceCount(), 1);

        (
            address merchant,
            uint256 amount,
            uint256 invoiceDueDate
        ) = invoicePayment.invoices(1);

        assertEq(merchant, address(account));
        assertEq(amount, AMOUNT);
        assertEq(invoiceDueDate, dueDate);

        assertTrue(_isConsumed(APPROVAL_ID));

        (
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 remainingGas
        ) = _remainingLimits();

        assertEq(remainingValue, MAX_INVOICE_VALUE - AMOUNT);

        assertEq(remainingCount, MAX_INVOICE_COUNT - 1);

        assertEq(remainingGas, GAS_BUDGET - RESERVED_GAS_COST);

        assertEq(entryPoint.getNonce(address(account), 0), 1);

        assertGt(beneficiary.balance, beneficiaryBefore);
    }

    // ==========================================
    // Execution scope restrictions
    // ==========================================

    function test_AgentCannotExecuteArbitraryCall() public {
        bytes memory callData = abi.encodeCall(
            SettleFlowAccount.execute,
            (
                address(invoicePayment),
                0,
                abi.encodeCall(
                    MockInvoicePayment.createInvoice,
                    (AMOUNT, dueDate)
                )
            )
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(invoicePayment.invoiceCount(), 0);
    }

    function test_AgentCannotTransferNativeTokens() public {
        bytes memory callData = abi.encodeCall(
            SettleFlowAccount.execute,
            (attacker, 0.5 ether, bytes(""))
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(address(account).balance, 1 ether);
        assertEq(attacker.balance, 0);
    }

    function test_AgentCannotWithdrawDeposit() public {
        bytes memory callData = abi.encodeCall(
            SettleFlowAccount.withdrawDepositTo,
            (payable(agent), 1 ether)
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_AgentCannotExecuteInvoiceDirectly() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        uint256 version = account.sessionVersions(agent);

        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        vm.prank(agent);

        account.executeSessionInvoice(
            agent,
            version,
            APPROVAL_ID,
            AMOUNT,
            dueDate
        );

        assertEq(invoicePayment.invoiceCount(), 0);
        assertFalse(_isConsumed(APPROVAL_ID));
    }

    // ==========================================
    // Exact approval enforcement
    // ==========================================

    function test_RejectUnapprovedInvoice() public {
        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectModifiedInvoiceAmount() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT + 1)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertFalse(_isConsumed(APPROVAL_ID));
    }

    function test_RejectModifiedDueDate() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        bytes memory callData = _sessionCall(
            agent,
            account.sessionVersions(agent),
            APPROVAL_ID,
            AMOUNT,
            dueDate + 1 days
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectConsumedApproval() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        _executeInvoice(APPROVAL_ID, AMOUNT);

        // A fresh nonce must not allow approval replay.
        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(invoicePayment.invoiceCount(), 1);
    }

    function test_RejectRevokedApproval() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        vm.prank(owner);

        account.revokeInvoiceApproval(APPROVAL_ID);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    // ==========================================
    // Session revocation and version tests
    // ==========================================

    function test_RejectRevokedSession() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        vm.prank(owner);

        account.revokeSessionKey(agent);

        _expectSignatureFailure(userOp);

        assertEq(account.sessionVersions(agent), 2);
    }

    function test_RejectStaleSessionVersion() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        vm.prank(owner);

        account.revokeSessionKey(agent);

        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );

        assertEq(account.sessionVersions(agent), 3);

        _expectSignatureFailure(userOp);
    }

    function test_OldApprovalInvalidAfterReauthorization() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    // ==========================================
    // Session validity window
    // ==========================================

    function test_RejectExpiredSession() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        vm.warp(uint256(validUntil) + 1);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                IEntryPoint.FailedOp.selector,
                0,
                "AA22 expired or not due"
            )
        );

        _submit(userOp);

        (, , uint256 remainingGas) = _remainingLimits();

        assertEq(remainingGas, GAS_BUDGET);
    }

    function test_RejectSessionBeforeActivation() public {
        validAfter = uint48(block.timestamp + 1 hours);

        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            MAX_GAS_COST,
            GAS_BUDGET
        );

        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                IEntryPoint.FailedOp.selector,
                0,
                "AA22 expired or not due"
            )
        );

        _submit(userOp);
    }

    // ==========================================
    // Invoice budget enforcement
    // ==========================================

    function test_RejectExceededInvoiceValueBudget() public {
        _authorize(500e6, 500e6, 10, MAX_GAS_COST, GAS_BUDGET);

        bytes32 secondId = keccak256("invoice-002");

        _approve(APPROVAL_ID, 300e6, dueDate);
        _approve(secondId, 300e6, dueDate);

        _executeInvoice(APPROVAL_ID, 300e6);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(secondId, 300e6)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(invoicePayment.invoiceCount(), 1);

        (uint256 remainingValue, , ) = _remainingLimits();

        assertEq(remainingValue, 200e6);
    }

    function test_RejectExceededInvoiceCountBudget() public {
        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            1,
            MAX_GAS_COST,
            GAS_BUDGET
        );

        bytes32 secondId = keccak256("invoice-002");

        _approve(APPROVAL_ID, AMOUNT, dueDate);
        _approve(secondId, AMOUNT, dueDate);

        _executeInvoice(APPROVAL_ID, AMOUNT);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(secondId, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        (, uint256 remainingCount, ) = _remainingLimits();

        assertEq(remainingCount, 0);
    }

    // ==========================================
    // Gas budget enforcement
    // ==========================================

    function test_RejectExcessiveGasCost() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _buildUserOp(
            _invoiceCall(APPROVAL_ID, AMOUNT)
        );

        userOp.gasFees = bytes32((uint256(10 gwei) << 128) | uint256(10 gwei));

        userOp = _signUserOp(userOp, agentKey);

        _expectSignatureFailure(userOp);

        (, , uint256 remainingGas) = _remainingLimits();

        assertEq(remainingGas, GAS_BUDGET);
    }

    function test_RejectExceededCumulativeGasBudget() public {
        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            RESERVED_GAS_COST,
            RESERVED_GAS_COST
        );

        bytes32 secondId = keccak256("invoice-002");

        _approve(APPROVAL_ID, AMOUNT, dueDate);
        _approve(secondId, AMOUNT, dueDate);

        _executeInvoice(APPROVAL_ID, AMOUNT);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(secondId, AMOUNT)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        (, , uint256 remainingGas) = _remainingLimits();

        assertEq(remainingGas, 0);
    }

    function test_FailedExecutionStillConsumesGasBudget() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        invoicePayment.setShouldRevert(true);

        uint256 beneficiaryBefore = beneficiary.balance;

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            agentKey
        );

        _submit(userOp);

        assertEq(invoicePayment.invoiceCount(), 0);

        assertFalse(_isConsumed(APPROVAL_ID));

        (
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 remainingGas
        ) = _remainingLimits();

        assertEq(remainingValue, MAX_INVOICE_VALUE);
        assertEq(remainingCount, MAX_INVOICE_COUNT);

        assertEq(remainingGas, GAS_BUDGET - RESERVED_GAS_COST);

        assertGt(beneficiary.balance, beneficiaryBefore);

        assertEq(entryPoint.getNonce(address(account), 0), 1);
    }

    function test_FailedInvoiceCanBeRetried() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        invoicePayment.setShouldRevert(true);

        _executeInvoice(APPROVAL_ID, AMOUNT);

        assertFalse(_isConsumed(APPROVAL_ID));

        invoicePayment.setShouldRevert(false);

        _executeInvoice(APPROVAL_ID, AMOUNT);

        assertTrue(_isConsumed(APPROVAL_ID));

        assertEq(invoicePayment.invoiceCount(), 1);

        (
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 remainingGas
        ) = _remainingLimits();

        assertEq(remainingValue, MAX_INVOICE_VALUE - AMOUNT);

        assertEq(remainingCount, MAX_INVOICE_COUNT - 1);

        assertEq(remainingGas, GAS_BUDGET - (2 * RESERVED_GAS_COST));
    }

    // ==========================================
    // Signature and calldata security
    // ==========================================

    function test_RejectUnauthorizedSigner() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, AMOUNT)),
            attackerKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectSessionSignerMismatch() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        bytes memory callData = _sessionCall(
            attacker,
            account.sessionVersions(agent),
            APPROVAL_ID,
            AMOUNT,
            dueDate
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectMalformedSessionCalldata() public {
        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(hex"1234"),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectTrailingCalldata() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        bytes memory callData = abi.encodePacked(
            _invoiceCall(APPROVAL_ID, AMOUNT),
            bytes32(uint256(1))
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);
    }

    function test_RejectMalformedSessionSignature() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _buildUserOp(
            _invoiceCall(APPROVAL_ID, AMOUNT)
        );

        userOp.signature = hex"123456";

        _expectSignatureFailure(userOp);
    }

    // ==========================================
    // Multiple operations in one bundle
    // ==========================================

    function test_BundleCannotConsumeApprovalTwice() public {
        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory first = _buildUserOp(
            _invoiceCall(APPROVAL_ID, AMOUNT)
        );

        PackedUserOperation memory second = _buildUserOp(
            _invoiceCall(APPROVAL_ID, AMOUNT)
        );

        second.nonce = first.nonce + 1;

        first = _signUserOp(first, agentKey);
        second = _signUserOp(second, agentKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](2);

        ops[0] = first;
        ops[1] = second;

        entryPoint.handleOps(ops, payable(beneficiary));

        assertEq(invoicePayment.invoiceCount(), 1);
        assertTrue(_isConsumed(APPROVAL_ID));

        (
            uint256 remainingValue,
            uint256 remainingCount,
            uint256 remainingGas
        ) = _remainingLimits();

        assertEq(remainingValue, MAX_INVOICE_VALUE - AMOUNT);

        assertEq(remainingCount, MAX_INVOICE_COUNT - 1);

        assertEq(remainingGas, GAS_BUDGET - (2 * RESERVED_GAS_COST));
    }

    function test_BundleCannotExceedGasBudget() public {
        _authorize(
            MAX_INVOICE_AMOUNT,
            MAX_INVOICE_VALUE,
            MAX_INVOICE_COUNT,
            RESERVED_GAS_COST,
            RESERVED_GAS_COST
        );

        bytes32 secondId = keccak256("invoice-002");

        _approve(APPROVAL_ID, AMOUNT, dueDate);
        _approve(secondId, AMOUNT, dueDate);

        PackedUserOperation memory first = _buildUserOp(
            _invoiceCall(APPROVAL_ID, AMOUNT)
        );

        PackedUserOperation memory second = _buildUserOp(
            _invoiceCall(secondId, AMOUNT)
        );

        second.nonce = first.nonce + 1;

        first = _signUserOp(first, agentKey);
        second = _signUserOp(second, agentKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](2);

        ops[0] = first;
        ops[1] = second;

        vm.expectRevert(
            abi.encodeWithSelector(
                IEntryPoint.FailedOp.selector,
                1,
                "AA24 signature error"
            )
        );

        entryPoint.handleOps(ops, payable(beneficiary));

        // Entire bundle reverts during validation.
        assertEq(invoicePayment.invoiceCount(), 0);

        (, , uint256 remainingGas) = _remainingLimits();

        assertEq(remainingGas, RESERVED_GAS_COST);
    }

    // ==========================================
    // Fuzz testing
    // ==========================================

    function testFuzz_RejectModifiedApprovedAmount(
        uint256 modifiedAmount
    ) public {
        vm.assume(modifiedAmount != AMOUNT);

        _approve(APPROVAL_ID, AMOUNT, dueDate);

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(_invoiceCall(APPROVAL_ID, modifiedAmount)),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(invoicePayment.invoiceCount(), 0);
        assertFalse(_isConsumed(APPROVAL_ID));
    }

    function testFuzz_RejectModifiedApprovedDueDate(
        uint256 modifiedDueDate
    ) public {
        vm.assume(modifiedDueDate != dueDate);

        _approve(APPROVAL_ID, AMOUNT, dueDate);

        bytes memory callData = _sessionCall(
            agent,
            account.sessionVersions(agent),
            APPROVAL_ID,
            AMOUNT,
            modifiedDueDate
        );

        PackedUserOperation memory userOp = _signUserOp(
            _buildUserOp(callData),
            agentKey
        );

        _expectSignatureFailure(userOp);

        assertEq(invoicePayment.invoiceCount(), 0);
    }
}
