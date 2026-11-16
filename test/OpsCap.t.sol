// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {ValidationData, _parseValidationData} from "account-abstraction/core/Helpers.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// Hourly cap of operations per key. The base grant gives the agent key
/// MAX_OPS = 30 operations per calendar hour, and T0 is the first second of an hour.
/// The count is kept by validation: an operation names its hour in the nonce,
/// validation counts it for that hour and the EntryPoint checks the hour.
contract OpsCapTest is AllowanceBase {
    bytes32 private constant REF = bytes32("inv-1");
    uint256 private constant HOUR = 3600;
    uint256 private constant SMALL = 1000; // 0.001, thirty of them stay far below maxDaily

    function _nextHour() private view returns (uint256) {
        return (vm.getBlockTimestamp() / HOUR + 1) * HOUR;
    }

    function _honestOp() private view returns (PackedUserOperation memory) {
        return _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
    }

    function _capReached(address key) private pure returns (bytes memory) {
        return abi.encodeWithSelector(AllowanceAccount.OpsCapReached.selector, key);
    }

    /// Thirty calls with every kind of outcome: paid, refused by the list,
    /// refused by the single cap, refused by the token.
    function _fillHour() private {
        for (uint256 i = 0; i < MAX_OPS; i++) {
            uint256 kind = i % 4;
            if (kind == 0) {
                _pay(payeeA, SMALL);
            } else if (kind == 1) {
                _pay(notListed, SMALL);
            } else if (kind == 2) {
                _pay(payeeA, uint256(MAX_SINGLE) + 1);
            } else {
                token.pause();
                _pay(payeeA, SMALL);
                token.unpause();
            }
        }
    }

    // T41
    function test_OpsCapExhausted() public {
        uint256 lock = _nextHour();
        _fillHour();

        assertEq(_ops(agent), MAX_OPS);
        assertEq(account.getSession(agent).opsHourIndex, T0 / HOUR);
        // Eight of the thirty were honest payments that the token let through.
        assertEq(token.balanceOf(payeeA), 8 * SMALL);
        assertEq(token.balanceOf(notListed), 0);

        // The 31st is an honest payment. Validation refuses it by name.
        PackedUserOperation memory op = _honestOp();
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);
        assertEq(SessionPolicy.OPS_CAP, 4);

        uint256 deposit = account.getDeposit();
        _expectAccountRevert(_capReached(agent));
        _handle(op);

        assertEq(_ops(agent), MAX_OPS);
        assertEq(token.balanceOf(payeeA), 8 * SMALL);
        assertEq(account.getDeposit(), deposit, "a refused operation took gas");

        // Same answer for an operation that would be refused anyway.
        {
            PackedUserOperation memory late = _signedOp(_payCall(agent, notListed, SMALL), agentPk);
            _expectAccountRevert(_capReached(agent));
            _handle(late);
        }

        // Last second of the hour: still closed.
        vm.warp(lock - 1);
        _expectAccountRevert(_capReached(agent));
        _handle(op);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);
        assertEq(account.getDeposit(), deposit);
    }

    // T42
    function test_OpsCapResetsNextHour() public {
        uint256 lock = _nextHour();
        _fillHour();
        PackedUserOperation memory old = _honestOp();

        vm.warp(lock);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OK);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentMade(agent, payeeA, SMALL, REF, 9 * SMALL, uint64(lock / DAY));
        _handle(_honestOp());

        assertEq(_ops(agent), 1);
        assertEq(account.getSession(agent).opsHourIndex, lock / HOUR);
        assertEq(token.balanceOf(payeeA), 9 * SMALL);

        // The operation built in the full hour names an hour that is over.
        // The EntryPoint refuses it by time, the count of the new hour stays.
        uint256 deposit = account.getDeposit();
        _expectFailedOp("AA22 expired or not due");
        _handle(old);
        assertEq(_ops(agent), 1);
        assertEq(account.getSession(agent).opsHourIndex, lock / HOUR);
        assertEq(account.getDeposit(), deposit);

        // The new hour has its own thirty: 29 more go through, then it closes again.
        for (uint256 i = 0; i < MAX_OPS - 1; i++) {
            _pay(notListed, SMALL);
        }
        assertEq(_ops(agent), MAX_OPS);
        {
            PackedUserOperation memory late = _honestOp();
            _expectAccountRevert(_capReached(agent));
            _handle(late);
        }
    }

    // T43
    function test_EveryOutcomeCountsToCap() public {
        // PaymentMade.
        _pay(payeeA, SMALL);
        assertEq(_ops(agent), 1);

        // PaymentDenied, code 2 and code 3.
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agent, notListed, SMALL, REF, 2);
        _pay(notListed, SMALL);
        assertEq(_ops(agent), 2);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agent, payeeA, uint256(MAX_SINGLE) + 1, REF, 3);
        _pay(payeeA, uint256(MAX_SINGLE) + 1);
        assertEq(_ops(agent), 3);

        // PaymentFailed: paused token, then a token that returns false.
        token.pause();
        vm.expectEmit(true, true, true, false, address(account));
        emit AllowanceAccount.PaymentFailed(agent, payeeA, SMALL, REF, "");
        _pay(payeeA, SMALL);
        token.unpause();
        assertEq(_ops(agent), 4);

        token.setReturnFalse(true);
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentFailed(agent, payeeA, SMALL, REF, bytes("transfer returned false"));
        _pay(payeeA, SMALL);
        token.setReturnFalse(false);
        assertEq(_ops(agent), 5);

        // A failed transfer gives the money limit back, the call stays counted.
        assertEq(_spent(agent), SMALL);
        assertEq(token.balanceOf(payeeA), SMALL);

        // An operation that validation refuses costs nothing and is not counted.
        vm.prank(owner);
        account.revokeKey(agent);
        {
            PackedUserOperation memory late = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
            _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.KeyIsRevoked.selector, agent));
            _handle(late);
        }
        assertEq(_ops(agent), 5);
    }

    // T44
    function test_WindowLimitDenialCountsToCap() public {
        _pay(payeeA, MAX_SINGLE);
        _pay(payeeB, MAX_SINGLE);
        assertEq(account.remainingInWindow(agent), 0);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agent, payeeA, SMALL, REF, 1);
        _pay(payeeA, SMALL);
        assertEq(_ops(agent), 3);

        // A new grant starts the count from zero, with the cap of that grant.
        vm.prank(owner);
        account.revokeKey(agent);
        _grantOps(agent, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, 2);

        SessionPolicy.Session memory s = account.getSession(agent);
        assertEq(s.opsCount, 0);
        assertEq(s.opsHourIndex, 0);
        assertEq(s.maxOpsPerHour, 2);
        assertEq(s.epoch, 2);

        _pay(payeeA, SMALL);
        _pay(payeeA, SMALL);
        {
            PackedUserOperation memory late = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
            _expectAccountRevert(_capReached(agent));
            _handle(late);
        }
    }

    /// The EntryPoint validates a whole bundle before it executes anything.
    /// The count is written in validation, so the second operation of a bundle
    /// sees the first one. At 29 of 30 a bundle of three is refused as a whole
    /// and costs nothing, a bundle of one still fits.
    function test_BundleCannotPassTheCap() public {
        for (uint256 i = 0; i < MAX_OPS - 1; i++) {
            _pay(notListed, SMALL);
        }
        assertEq(_ops(agent), MAX_OPS - 1);
        uint256 deposit = account.getDeposit();

        PackedUserOperation[] memory ops = new PackedUserOperation[](3);
        for (uint256 i = 0; i < 3; i++) {
            ops[i] = _sign(_op(_payCall(agent, payeeA, SMALL), uint128(1000 + i)), agentPk);
        }
        vm.expectRevert(
            abi.encodeWithSelector(
                IEntryPoint.FailedOpWithRevert.selector, uint256(1), "AA23 reverted", _capReached(agent)
            )
        );
        vm.prank(bundler, bundler);
        entryPoint.handleOps(ops, bundler);

        assertEq(_ops(agent), MAX_OPS - 1);
        assertEq(account.getDeposit(), deposit);
        assertEq(token.balanceOf(payeeA), 0);

        _handle(ops[0]);
        assertEq(_ops(agent), MAX_OPS);
        assertEq(token.balanceOf(payeeA), SMALL);
        assertEq(token.balanceOf(address(account)), 10 * UNIT - SMALL);
    }

    /// pay() itself keeps no count. Only the EntryPoint can call it, and the
    /// EntryPoint calls it after validation has counted.
    function test_PayDoesNotTouchTheCounter() public {
        _pay(payeeA, SMALL);
        SessionPolicy.Session memory before = account.getSession(agent);
        vm.prank(address(entryPoint));
        account.pay(agent, payeeA, SMALL, REF);
        SessionPolicy.Session memory then_ = account.getSession(agent);
        assertEq(then_.opsCount, before.opsCount);
        assertEq(then_.opsHourIndex, before.opsHourIndex);
        assertEq(then_.spentInWindow, before.spentInWindow + SMALL);
    }

    /// A full counter of an hour long gone locks nothing: the first operation
    /// that names a later hour starts the count anew.
    function test_FullCounterOfAnOldHourLocksNothing() public {
        uint256 lock = _nextHour();
        _fillHour();

        vm.warp(lock + 5 * HOUR + 17);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OK);
        _handle(_honestOp());
        assertEq(_ops(agent), 1);
        assertEq(account.getSession(agent).opsHourIndex, (lock + 5 * HOUR) / HOUR);
    }

    /// The answer of validation does not depend on the clock: the same
    /// operation gets the same bytes hours later, and they still say "hour one".
    function test_ValidationAnswerDoesNotMoveWithTheClock() public {
        _pay(payeeA, SMALL);
        PackedUserOperation memory op = _honestOp();
        uint256 first = _validate(op);
        ValidationData memory parsed = _parseValidationData(first);
        assertEq(parsed.validAfter, T0);
        assertEq(parsed.validUntil, T0 + HOUR - 1);

        vm.warp(T0 + 5 * HOUR + 17);
        vm.roll(1_000_000);
        assertEq(_validate(op), first);
    }

    function test_GrantKeyRejectsZeroOpsCap() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "maxOpsPerHour is zero"));
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, 0, MAX_COST, _threeRecipients());
    }

    /// The largest cap behaves as no cap at all.
    function test_LargestCapNeverLocks() public {
        _grantOps(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, type(uint32).max);
        for (uint256 i = 0; i < 3 * uint256(MAX_OPS); i++) {
            _handle(_signedOp(_payCall(agentB, notListed, SMALL), agentBPk));
        }
        assertEq(_ops(agentB), 3 * uint256(MAX_OPS));
        assertEq(account.check(agentB, payeeA, SMALL), SessionPolicy.OK);
        _handle(_signedOp(_payCall(agentB, payeeA, SMALL), agentBPk));
        assertEq(token.balanceOf(payeeA), SMALL);
    }

    /// Fuzz: any cap, any mix of outcomes. Exactly `cap` calls land in the hour.
    function testFuzz_ExactlyCapCallsPerHour(uint8 capSeed, uint256 mix) public {
        uint32 cap = uint32(bound(capSeed, 1, 40));
        _grantOps(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, cap);
        uint256 landed;
        for (uint256 i = 0; i < uint256(cap) + 3; i++) {
            address to = (mix >> i) & 1 == 0 ? payeeA : notListed;
            PackedUserOperation memory op = _signedOp(_payCall(agentB, to, SMALL), agentBPk);
            PackedUserOperation[] memory ops = new PackedUserOperation[](1);
            ops[0] = op;
            vm.prank(bundler, bundler);
            try entryPoint.handleOps(ops, bundler) {
                landed++;
            } catch {}
        }
        assertEq(landed, cap);
        assertEq(_ops(agentB), cap);
    }
}
