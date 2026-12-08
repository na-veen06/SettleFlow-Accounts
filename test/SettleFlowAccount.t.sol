// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";

import {SettleFlowAccount} from "../src/SettleFlowAccount.sol";

import {EntryPoint} from "account-abstraction/core/EntryPoint.sol";

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";

import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";

import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

contract MockTarget {
    uint256 public number;

    error MockError();

    function setNumber(uint256 value) external {
        number = value;
    }

    function fail() external pure {
        revert MockError();
    }

    receive() external payable {}
}

contract SettleFlowAccountTest is Test {
    using MessageHashUtils for bytes32;

    SettleFlowAccount public account;
    EntryPoint public entryPoint;
    MockTarget public target;

    address public owner;
    uint256 public ownerKey;

    address public attacker;

    function setUp() public {
        (owner, ownerKey) = makeAddrAndKey("owner");
        attacker = makeAddr("attacker");

        entryPoint = new EntryPoint();
        account = new SettleFlowAccount(entryPoint, owner);
        target = new MockTarget();

        vm.deal(owner, 10 ether);
        vm.deal(address(account), 1 ether);
    }

    function _buildUserOp(bytes memory callData) internal view returns (PackedUserOperation memory userOp) {
        userOp.sender = address(account);

        userOp.nonce = entryPoint.getNonce(address(account), 0);

        userOp.initCode = hex"";

        userOp.callData = callData;

        userOp.accountGasLimits = bytes32((uint256(200_000) << 128) | uint256(100_000));

        userOp.preVerificationGas = 50_000;

        userOp.gasFees = bytes32((uint256(1 gwei) << 128) | uint256(1 gwei));

        userOp.paymasterAndData = hex"";

        userOp.signature = hex"";
    }

    function _signUserOp(PackedUserOperation memory userOp, uint256 privateKey)
        internal
        view
        returns (PackedUserOperation memory)
    {
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, userOpHash.toEthSignedMessageHash());

        userOp.signature = abi.encodePacked(r, s, v);

        return userOp;
    }

    // ==========================================
    // Constructor tests
    // ==========================================

    function test_OwnerIsCorrect() public view {
        assertEq(account.owner(), owner);
    }

    function test_EntryPointIsCorrect() public view {
        assertEq(address(account.entryPoint()), address(entryPoint));
    }

    function test_RevertWhenOwnerIsZero() public {
        vm.expectRevert(SettleFlowAccount.InvalidOwner.selector);

        new SettleFlowAccount(entryPoint, address(0));
    }

    function test_RevertWhenEntryPointIsZero() public {
        vm.expectRevert(SettleFlowAccount.InvalidEntryPoint.selector);

        new SettleFlowAccount(EntryPoint(payable(address(0))), owner);
    }

    // ==========================================
    // Execution tests
    // ==========================================

    function test_OwnerCanExecute() public {
        vm.prank(owner);

        account.execute(address(target), 0, abi.encodeCall(MockTarget.setNumber, (42)));

        assertEq(target.number(), 42);
    }

    function test_EntryPointCanExecute() public {
        vm.prank(address(entryPoint));

        account.execute(address(target), 0, abi.encodeCall(MockTarget.setNumber, (100)));

        assertEq(target.number(), 100);
    }

    function test_RevertWhenAttackerExecutes() public {
        vm.prank(attacker);

        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        account.execute(address(target), 0, abi.encodeCall(MockTarget.setNumber, (99)));
    }

    function test_RevertWhenTargetIsZero() public {
        vm.prank(owner);

        vm.expectRevert(SettleFlowAccount.InvalidTarget.selector);

        account.execute(address(0), 0, "");
    }

    function test_ExecutionBubblesUpRevert() public {
        vm.prank(owner);

        vm.expectRevert(MockTarget.MockError.selector);

        account.execute(address(target), 0, abi.encodeCall(MockTarget.fail, ()));
    }

    function test_OwnerCanTransferNativeToken() public {
        vm.prank(owner);

        account.execute(address(target), 0.5 ether, "");

        assertEq(address(target).balance, 0.5 ether);
        assertEq(address(account).balance, 0.5 ether);
    }

    // ==========================================
    // Deposit tests
    // ==========================================

    function test_AddDeposit() public {
        vm.prank(owner);
        account.addDeposit{value: 1 ether}();

        assertEq(account.getDeposit(), 1 ether);
    }

    function test_OwnerCanWithdrawDeposit() public {
        vm.prank(owner);
        account.addDeposit{value: 1 ether}();

        uint256 balanceBefore = owner.balance;

        vm.prank(owner);
        account.withdrawDepositTo(payable(owner), 0.5 ether);

        assertEq(account.getDeposit(), 0.5 ether);
        assertEq(owner.balance, balanceBefore + 0.5 ether);
    }

    function test_RevertWhenAttackerWithdraws() public {
        vm.prank(owner);
        account.addDeposit{value: 1 ether}();

        vm.prank(attacker);

        vm.expectRevert(SettleFlowAccount.Unauthorized.selector);

        account.withdrawDepositTo(payable(attacker), 1 ether);
    }

    function test_AccountCanReceiveNativeToken() public {
        vm.prank(owner);

        (bool success,) = address(account).call{value: 1 ether}("");

        assertTrue(success);
        assertEq(address(account).balance, 2 ether);
    }

    // ==========================================
    // Signature validation tests
    // ==========================================

    function test_ValidOwnerSignature() public {
        PackedUserOperation memory userOp;
        userOp.sender = address(account);

        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ownerKey, userOpHash.toEthSignedMessageHash());

        userOp.signature = abi.encodePacked(r, s, v);

        vm.prank(address(entryPoint));

        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);

        assertEq(validationData, 0);
    }

    function test_InvalidSignerSignature() public {
        (, uint256 attackerKey) = makeAddrAndKey("invalidSigner");

        PackedUserOperation memory userOp;
        userOp.sender = address(account);

        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(attackerKey, userOpHash.toEthSignedMessageHash());

        userOp.signature = abi.encodePacked(r, s, v);

        vm.prank(address(entryPoint));

        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);

        assertEq(validationData, 1);
    }

    function test_MalformedSignature() public {
        PackedUserOperation memory userOp;
        userOp.sender = address(account);
        userOp.signature = hex"1234";

        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        vm.prank(address(entryPoint));

        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);

        assertEq(validationData, 1);
    }

    function test_RevertWhenNonEntryPointValidates() public {
        PackedUserOperation memory userOp;
        userOp.sender = address(account);

        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        vm.prank(attacker);
        vm.expectRevert();

        account.validateUserOp(userOp, userOpHash, 0);
    }

    // ==========================================
    // HandleOps tests
    // ==========================================

    function test_HandleOpsWithValidOwnerSignature() public {
        address beneficiary = makeAddr("beneficiary");

        bytes memory targetData = abi.encodeCall(MockTarget.setNumber, (42));

        bytes memory accountData = abi.encodeCall(SettleFlowAccount.execute, (address(target), 0, targetData));

        PackedUserOperation memory userOp = _buildUserOp(accountData);

        userOp = _signUserOp(userOp, ownerKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);

        ops[0] = userOp;

        uint256 nonceBefore = entryPoint.getNonce(address(account), 0);

        uint256 beneficiaryBalanceBefore = beneficiary.balance;

        entryPoint.handleOps(ops, payable(beneficiary));

        assertEq(target.number(), 42);

        assertEq(entryPoint.getNonce(address(account), 0), nonceBefore + 1);

        assertGt(beneficiary.balance, beneficiaryBalanceBefore);
    }

    function test_HandleOpsRejectsInvalidSigner() public {
        (, uint256 attackerKey) = makeAddrAndKey("unauthorizedSigner");

        bytes memory accountData =
            abi.encodeCall(SettleFlowAccount.execute, (address(target), 0, abi.encodeCall(MockTarget.setNumber, (99))));

        PackedUserOperation memory userOp = _buildUserOp(accountData);

        userOp = _signUserOp(userOp, attackerKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);

        ops[0] = userOp;

        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));

        entryPoint.handleOps(ops, payable(makeAddr("beneficiary")));

        assertEq(target.number(), 0);

        assertEq(entryPoint.getNonce(address(account), 0), 0);
    }

    function test_HandleOpsRejectsReplay() public {
        address beneficiary = makeAddr("beneficiary");

        bytes memory accountData =
            abi.encodeCall(SettleFlowAccount.execute, (address(target), 0, abi.encodeCall(MockTarget.setNumber, (42))));

        PackedUserOperation memory userOp = _buildUserOp(accountData);

        userOp = _signUserOp(userOp, ownerKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);

        ops[0] = userOp;

        // First submission succeeds.
        entryPoint.handleOps(ops, payable(beneficiary));

        assertEq(entryPoint.getNonce(address(account), 0), 1);

        // Submit the exact same signed operation again.
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA25 invalid account nonce"));

        entryPoint.handleOps(ops, payable(beneficiary));

        assertEq(target.number(), 42);

        assertEq(entryPoint.getNonce(address(account), 0), 1);
    }

    function test_HandleOpsExecutionFailure() public {
        address beneficiary = makeAddr("beneficiary");

        bytes memory accountData =
            abi.encodeCall(SettleFlowAccount.execute, (address(target), 0, abi.encodeCall(MockTarget.fail, ())));

        PackedUserOperation memory userOp = _buildUserOp(accountData);

        userOp = _signUserOp(userOp, ownerKey);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);

        ops[0] = userOp;

        uint256 beneficiaryBalanceBefore = beneficiary.balance;

        vm.expectEmit(true, true, true, false, address(entryPoint));

        emit IEntryPoint.UserOperationEvent(
            entryPoint.getUserOpHash(userOp), address(account), address(0), userOp.nonce, false, 0, 0
        );

        entryPoint.handleOps(ops, payable(beneficiary));

        assertEq(entryPoint.getNonce(address(account), 0), 1);

        assertGt(beneficiary.balance, beneficiaryBalanceBefore);

        assertEq(target.number(), 0);
    }
}
