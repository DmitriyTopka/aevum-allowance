// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Vm} from "forge-std/Vm.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {ValidationData, _parseValidationData} from "account-abstraction/core/Helpers.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// Hourly cap of pay() calls per key. The base grant gives the agent key
/// MAX_OPS = 30 calls per calendar hour, and T0 is the first second of an hour.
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

        // The 31st is an honest payment. Validation does not revert, it moves validAfter.
        PackedUserOperation memory op = _honestOp();
        ValidationData memory parsed = _parseValidationData(_validate(op));
        assertEq(parsed.aggregator, address(0));
        assertEq(parsed.validAfter, lock);
        assertEq(parsed.validUntil, validUntil);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);
        assertEq(SessionPolicy.OPS_CAP, 4);

        uint256 deposit = account.getDeposit();
        _expectFailedOp("AA22 expired or not due");
        _handle(op);

        assertEq(_ops(agent), MAX_OPS);
        assertEq(token.balanceOf(payeeA), 8 * SMALL);
        assertEq(account.getDeposit(), deposit, "a refused operation took gas");

        // Same answer for an operation that would be refused anyway.
        {
            PackedUserOperation memory late = _signedOp(_payCall(agent, notListed, SMALL), agentPk);
            _expectFailedOp("AA22 expired or not due");
            _handle(late);
        }

        // Last second of the hour: still closed.
        vm.warp(lock - 1);
        _expectFailedOp("AA22 expired or not due");
        _handle(op);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);
    }

    // T42
    function test_OpsCapResetsNextHour() public {
        uint256 lock = _nextHour();
        _fillHour();
        PackedUserOperation memory op = _honestOp();

        vm.warp(lock);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OK);
        // Validation has not changed its answer, the clock has passed it.
        assertEq(_parseValidationData(_validate(op)).validAfter, lock);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentMade(agent, payeeA, SMALL, REF, 9 * SMALL, uint64(lock / DAY));
        _handle(op);

        assertEq(_ops(agent), 1);
        assertEq(account.getSession(agent).opsHourIndex, lock / HOUR);
        assertEq(token.balanceOf(payeeA), 9 * SMALL);

        // The new hour has its own thirty: 29 more go through, then it closes again.
        for (uint256 i = 0; i < MAX_OPS - 1; i++) {
            _pay(notListed, SMALL);
        }
        assertEq(_ops(agent), MAX_OPS);
        {
            PackedUserOperation memory late = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
            _expectFailedOp("AA22 expired or not due");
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

        // What validation refuses never reaches pay() and is not counted.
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
            _expectFailedOp("AA22 expired or not due");
            _handle(late);
        }
    }

    /// The EntryPoint validates a whole bundle before it executes anything, so
    /// three operations at 29 of 30 all pass validation. pay() itself has to stop
    /// the second and the third.
    function test_BundleCannotPassTheCap() public {
        for (uint256 i = 0; i < MAX_OPS - 1; i++) {
            _pay(notListed, SMALL);
        }
        assertEq(_ops(agent), MAX_OPS - 1);

        PackedUserOperation[] memory ops = new PackedUserOperation[](3);
        for (uint256 i = 0; i < 3; i++) {
            ops[i] = _sign(_op(_payCall(agent, payeeA, SMALL), uint192(1000 + i)), agentPk);
        }
        vm.recordLogs();
        vm.prank(bundler, bundler);
        entryPoint.handleOps(ops, bundler);

        assertEq(_countPaymentMade(), 1);
        assertEq(_ops(agent), MAX_OPS);
        assertEq(token.balanceOf(payeeA), SMALL);
        assertEq(token.balanceOf(address(account)), 10 * UNIT - SMALL);
    }

    function test_PayRevertsAtCapWithoutValidation() public {
        _fillHour();
        vm.prank(address(entryPoint));
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.OpsCapReached.selector, agent));
        account.pay(agent, payeeA, SMALL, REF);
    }

    /// The answer of validation does not depend on the clock: hours later it
    /// still carries the same moment, which by then lies in the past.
    function test_FullCounterOfAnOldHourLocksNothing() public {
        uint256 lock = _nextHour();
        _fillHour();
        PackedUserOperation memory op = _honestOp();
        uint256 atCap = _validate(op);

        vm.warp(lock + 5 * HOUR + 17);
        assertEq(_validate(op), atCap);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OK);
        _handle(op);
        assertEq(_ops(agent), 1);
        assertEq(account.getSession(agent).opsHourIndex, (lock + 5 * HOUR) / HOUR);
    }

    /// A key that is not valid yet keeps its own validAfter when that is later
    /// than the lock, and gets the lock when the lock is later.
    function test_LockNeverMovesValidAfterBack() public {
        uint48 later = uint48(T0 + 10 * HOUR);
        _grantOps(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), later, validUntil, 1);
        PackedUserOperation memory op = _signedOp(_payCall(agentB, payeeA, SMALL), agentBPk);
        assertEq(_parseValidationData(_validate(op)).validAfter, later);

        vm.warp(later);
        _handle(op);
        op = _signedOp(_payCall(agentB, payeeA, SMALL), agentBPk);
        assertEq(_parseValidationData(_validate(op)).validAfter, later + HOUR);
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
        PackedUserOperation memory op = _signedOp(_payCall(agentB, payeeA, SMALL), agentBPk);
        assertEq(_parseValidationData(_validate(op)).validAfter, 0);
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

    function _countPaymentMade() private returns (uint256 n) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(account) && logs[i].topics[0] == AllowanceAccount.PaymentMade.selector) n++;
        }
    }
}
