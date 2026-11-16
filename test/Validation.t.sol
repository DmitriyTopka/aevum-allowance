// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {ValidationData, _parseValidationData} from "account-abstraction/core/Helpers.sol";
import {MockFiatToken} from "./mocks/MockFiatToken.sol";

/// What validateUserOp accepts and refuses before anything reaches the chain.
contract ValidationTest is AllowanceBase {
    uint256 private constant SIG_FAILED = 1;

    function _pack(uint48 until, uint48 after_) private pure returns (uint256) {
        return (uint256(until) << 160) | (uint256(after_) << 208);
    }

    // T07, validation half
    function test_ValidationDataCarriesTimeBounds() public {
        _grant(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), uint48(T0 - 5), validUntil);
        uint256 data = _validate(_signedOp(_payCall(agentB, payeeA, 300_000), agentBPk));
        assertEq(data, _pack(validUntil, uint48(T0 - 5)));

        ValidationData memory parsed = _parseValidationData(data);
        assertEq(parsed.aggregator, address(0));
        assertEq(parsed.validUntil, validUntil);
        assertEq(parsed.validAfter, T0 - 5);
    }

    // T08
    function test_ValidateRejectsWrongSignature() public {
        // A key that was never granted, on a pay() that names a real agent.
        assertEq(_validate(_signedOp(_payCall(agent, payeeA, 300_000), strangerPk)), SIG_FAILED);
        // Same stranger on an owner call.
        bytes memory exec = abi.encodeCall(
            AllowanceAccount.execute, (address(token), 0, abi.encodeCall(MockFiatToken.transfer, (stranger, 1)))
        );
        assertEq(_validate(_signedOp(exec, strangerPk)), SIG_FAILED);
        // Garbage instead of a signature.
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, 300_000), 1);
        op.signature = hex"deadbeef";
        assertEq(_validate(op), SIG_FAILED);
    }

    function test_WrongSignatureRejectedByEntryPoint() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 300_000), strangerPk);
        _expectFailedOp("AA24 signature error");
        _handle(op);
    }

    // T09
    function test_ValidateRejectsUnknownKeyWithValidSig() public {
        PackedUserOperation memory op = _signedOp(_payCall(stranger, payeeA, 300_000), strangerPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.KeyUnknown.selector, stranger));
        account.validateUserOp(op, hash, 0);
    }

    // T10
    function test_ValidateRejectsKeyMismatch() public {
        _grant(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil);
        PackedUserOperation memory op = _signedOp(_payCall(agentB, payeeA, 300_000), agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.KeyMismatch.selector, agentB, agent));
        account.validateUserOp(op, hash, 0);
    }

    // T11 and T12: both refusals belong to execution, validation lets them through.
    function test_ValidatePassesForeignRecipient() public {
        assertEq(_validate(_signedOp(_payCall(agent, notListed, 100_000), agentPk)), _pack(validUntil, 0));
    }

    function test_ValidatePassesOverSingle() public {
        assertEq(_validate(_signedOp(_payCall(agent, payeeA, 510_000), agentPk)), _pack(validUntil, 0));
    }

    // T13
    function test_ValidateRejectsZeroAmount() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 0), agentPk);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.AmountZero.selector));
        _handle(op);
    }

    // T14, through the real EntryPoint
    function test_ValidateRejectsExecuteForAgent() public {
        bytes memory exec = abi.encodeCall(
            AllowanceAccount.execute,
            (address(token), 0, abi.encodeCall(MockFiatToken.approve, (agent, type(uint256).max)))
        );
        PackedUserOperation memory op = _signedOp(exec, agentPk);
        _expectAccountRevert(
            abi.encodeWithSelector(AllowanceAccount.SelectorNotAllowed.selector, AllowanceAccount.execute.selector)
        );
        _handle(op);
        assertEq(token.allowance(address(account), agent), 0);
    }

    // T15
    function test_ValidateRejectsAdminSelectorsForAgent() public {
        bytes[] memory calls = new bytes[](5);
        calls[0] = abi.encodeCall(AllowanceAccount.transferOwnership, (agent));
        calls[1] = abi.encodeCall(
            AllowanceAccount.grantKey,
            (agent, 1, type(uint128).max, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, _threeRecipients())
        );
        calls[2] = abi.encodeCall(AllowanceAccount.withdrawDepositTo, (payable(agent), 1 ether));
        calls[3] = abi.encodeCall(AllowanceAccount.addRecipient, (agent, agent));
        calls[4] = abi.encodeCall(AllowanceAccount.executeBatch, (new address[](0), new uint256[](0), new bytes[](0)));

        for (uint256 i = 0; i < calls.length; i++) {
            PackedUserOperation memory op = _signedOp(calls[i], agentPk);
            bytes32 hash = entryPoint.getUserOpHash(op);
            vm.prank(address(entryPoint));
            vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.SelectorNotAllowed.selector, bytes4(calls[i])));
            account.validateUserOp(op, hash, 0);
        }
    }

    function test_ValidateRejectsPayWithExtraCalldata() public {
        bytes memory padded = bytes.concat(_payCall(agent, payeeA, 300_000), bytes32(0));
        PackedUserOperation memory op = _signedOp(padded, agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(
            abi.encodeWithSelector(AllowanceAccount.SelectorNotAllowed.selector, AllowanceAccount.pay.selector)
        );
        account.validateUserOp(op, hash, 0);
    }

    // T16
    function test_OwnerCannotSpendAgentAllowanceViaPay() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 300_000), ownerPk);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.KeyMismatch.selector, agent, owner));
        _handle(op);
    }

    // T17
    function test_ExpiredKeyValidationData() public {
        vm.warp(uint256(validUntil) + 1);
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 300_000), agentPk);

        // The account itself does not look at the clock: same answer as on day one.
        assertEq(_validate(op), _pack(validUntil, 0));

        _expectFailedOp("AA22 expired or not due");
        _handle(op);
        assertEq(token.balanceOf(payeeA), 0);
    }

    // T18
    function test_NotYetValidKey() public {
        uint48 start = uint48(T0 + 3600);
        _grant(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), start, validUntil);
        PackedUserOperation memory op = _signedOp(_payCall(agentB, payeeA, 300_000), agentBPk);

        _expectFailedOp("AA22 expired or not due");
        _handle(op);

        // Same signed operation goes through once the start time has passed.
        vm.warp(uint256(start) + 1);
        _handle(op);
        assertEq(token.balanceOf(payeeA), 300_000);
    }

    // T24, through the real EntryPoint
    function test_RevokeStopsPayments() public {
        _pay(payeeA, 100_000);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.KeyRevoked(agent, 1);
        vm.prank(owner);
        account.revokeKey(agent);
        assertEq(account.getSession(agent).status, 2);

        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 100_000), agentPk);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.KeyIsRevoked.selector, agent));
        _handle(op);
        assertEq(token.balanceOf(payeeA), 100_000);
        assertEq(account.check(agent, payeeA, 100_000), 5);
        assertEq(account.remainingInWindow(agent), 0);
    }

    // T27
    function test_ReplaySameNonceRejectedByEntryPoint() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 100_000), agentPk);
        _handle(op);
        _expectFailedOp("AA25 invalid account nonce");
        _handle(op);
        assertEq(token.balanceOf(payeeA), 100_000);
    }

    // T34
    function test_ValidationPaysMissingFunds() public {
        vm.deal(address(account), 1 ether);
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 100_000), agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        uint256 before = address(entryPoint).balance;

        vm.prank(address(entryPoint));
        account.validateUserOp(op, hash, 0.01 ether);
        assertEq(address(entryPoint).balance - before, 0.01 ether);
        assertEq(address(account).balance, 0.99 ether);
    }

    function test_ValidateOnlyFromEntryPoint() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, 100_000), agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(agent);
        vm.expectRevert(AllowanceAccount.NotEntryPoint.selector);
        account.validateUserOp(op, hash, 0);
    }
}
