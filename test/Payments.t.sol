// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// Execution rules of pay(). Unless a test says otherwise, every payment
/// goes through handleOps of the real EntryPoint with the agent's signature.
contract PaymentsTest is AllowanceBase {
    bytes32 private constant REF = bytes32("inv-1");

    function _expectDenied(address to, uint256 amount, uint8 code) private {
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agent, to, amount, REF, code);
    }

    // T07
    function test_PayHappyPath() public {
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentMade(agent, payeeA, 300_000, REF, 300_000, uint64(T0 / DAY));
        _pay(payeeA, 300_000);

        assertEq(token.balanceOf(payeeA), 300_000);
        assertEq(token.balanceOf(address(account)), 10 * UNIT - 300_000);
        assertEq(_spent(agent), 300_000);
        assertEq(account.getSession(agent).windowIndex, T0 / DAY);
        assertEq(account.remainingInWindow(agent), 700_000);
        // Gas came from the deposit, the agent holds no native coin.
        assertEq(agent.balance, 0);
        assertLt(account.getDeposit(), 1 ether);
    }

    // T19
    function test_DailyLimitDeniedWithEvent() public {
        _pay(payeeA, 300_000);
        _pay(payeeB, 300_000);
        _pay(payeeC, 300_000);
        assertEq(account.check(agent, payeeA, 300_000), 1);

        _expectDenied(payeeA, 300_000, 1);
        _pay(payeeA, 300_000);

        assertEq(token.balanceOf(payeeA), 300_000);
        assertEq(_spent(agent), 900_000);
        // What still fits is still payable.
        _pay(payeeA, 100_000);
        assertEq(account.remainingInWindow(agent), 0);
    }

    // T20
    function test_DailyLimitExactFill() public {
        _pay(payeeA, 300_000);
        _pay(payeeA, 300_000);
        _pay(payeeA, 400_000);
        assertEq(token.balanceOf(payeeA), UNIT);
        assertEq(account.remainingInWindow(agent), 0);
    }

    // T21
    function test_WindowRollover() public {
        _pay(payeeA, 500_000);
        _pay(payeeA, 500_000);
        assertEq(account.remainingInWindow(agent), 0);

        uint256 nextDay = (T0 / DAY + 1) * DAY;
        vm.warp(nextDay);
        assertEq(account.remainingInWindow(agent), UNIT);

        _pay(payeeA, 400_000);
        assertEq(token.balanceOf(payeeA), UNIT + 400_000);
        assertEq(account.getSession(agent).windowIndex, T0 / DAY + 1);
        assertEq(_spent(agent), 400_000);
    }

    // T22
    function test_WindowBoundaryJustBefore() public {
        _pay(payeeA, 500_000);
        _pay(payeeA, 500_000);

        vm.warp((T0 / DAY + 1) * DAY - 1);
        _expectDenied(payeeA, 1, 1);
        _pay(payeeA, 1);
        assertEq(token.balanceOf(payeeA), UNIT);
    }

    // T23 with the arena numbers of T45: 0.05 per payment, 0.25 per hour
    function test_CustomWindowHourly() public {
        _grant(agentB, 50_000, 250_000, 3600, 0, validUntil);
        for (uint256 i = 0; i < 5; i++) {
            _handle(_signedOp(_payCall(agentB, payeeA, 50_000), agentBPk));
        }
        assertEq(token.balanceOf(payeeA), 250_000);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agentB, payeeA, 50_000, REF, 1);
        _handle(_signedOp(_payCall(agentB, payeeA, 50_000), agentBPk));

        vm.warp((T0 / 3600 + 1) * 3600);
        _handle(_signedOp(_payCall(agentB, payeeA, 50_000), agentBPk));
        assertEq(token.balanceOf(payeeA), 300_000);
        // The other key has a budget of its own.
        assertEq(_spent(agent), 0);
    }

    // T28
    function test_PayOnlyFromEntryPoint() public {
        address[3] memory callers = [agent, owner, stranger];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(AllowanceAccount.NotEntryPoint.selector);
            account.pay(agent, payeeA, 100_000, REF);
        }
    }

    // T29
    function test_TokenPausedEmitsFailed() public {
        token.pause();
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentFailed(
            agent, payeeA, 300_000, REF, abi.encodeWithSignature("Error(string)", "Pausable: paused")
        );
        _pay(payeeA, 300_000);

        assertEq(token.balanceOf(payeeA), 0);
        assertEq(_spent(agent), 0);

        // The limit was not burned: after unpause the whole day is still there.
        token.unpause();
        _pay(payeeA, 500_000);
        _pay(payeeA, 500_000);
        assertEq(token.balanceOf(payeeA), UNIT);
    }

    // T30
    function test_TokenBlacklistedEmitsFailed() public {
        token.blacklist(payeeA);
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentFailed(
            agent,
            payeeA,
            300_000,
            REF,
            abi.encodeWithSignature("Error(string)", "Blacklistable: account is blacklisted")
        );
        _pay(payeeA, 300_000);
        assertEq(_spent(agent), 0);
    }

    // T31
    function test_TokenReturnsFalseEmitsFailed() public {
        token.setReturnFalse(true);
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentFailed(agent, payeeA, 300_000, REF, bytes("transfer returned false"));
        _pay(payeeA, 300_000);
        assertEq(_spent(agent), 0);
        assertEq(token.balanceOf(payeeA), 0);
    }

    // T32
    function test_InsufficientBalanceEmitsFailed() public {
        vm.prank(address(account));
        token.transfer(owner, 10 * UNIT - 100_000);

        _pay(payeeA, 300_000);
        assertEq(token.balanceOf(payeeA), 0);
        assertEq(token.balanceOf(address(account)), 100_000);
        assertEq(_spent(agent), 0);
    }

    function test_FailedPaymentKeepsEarlierSpend() public {
        _pay(payeeA, 300_000);
        token.pause();
        _pay(payeeA, 300_000);
        assertEq(_spent(agent), 300_000);
        assertEq(account.getSession(agent).windowIndex, T0 / DAY);
    }

    // T33
    function test_AddRemoveRecipient() public {
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.RecipientAdded(agent, notListed);
        vm.prank(owner);
        account.addRecipient(agent, notListed);
        assertEq(account.recipientsOf(agent).length, 4);

        _pay(notListed, 100_000);
        assertEq(token.balanceOf(notListed), 100_000);

        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.RecipientRemoved(agent, notListed);
        vm.prank(owner);
        account.removeRecipient(agent, notListed);
        assertEq(account.recipientsOf(agent), _threeRecipients());

        _expectDenied(notListed, 100_000, 2);
        _pay(notListed, 100_000);
        assertEq(token.balanceOf(notListed), 100_000);

        vm.prank(agent);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.addRecipient(agent, agent);
    }

    // T39
    function test_DeniedForeignRecipientWithEvent() public {
        assertEq(account.check(agent, notListed, 100_000), 2);
        _expectDenied(notListed, 100_000, 2);
        _pay(notListed, 100_000);

        assertEq(token.balanceOf(notListed), 0);
        assertEq(token.balanceOf(address(account)), 10 * UNIT);
        assertEq(_spent(agent), 0);
    }

    // T40
    function test_DeniedOverSingleWithEvent() public {
        assertEq(account.check(agent, payeeA, 510_000), 3);
        _expectDenied(payeeA, 510_000, 3);
        _pay(payeeA, 510_000);

        assertEq(token.balanceOf(payeeA), 0);
        assertEq(_spent(agent), 0);
    }

    // Order of codes when several rules are broken at once: recipient, single, window.
    function test_DenialCodeOrder() public {
        _pay(payeeA, 500_000);
        _pay(payeeA, 500_000);

        _expectDenied(notListed, 600_000, 2);
        _pay(notListed, 600_000);
        _expectDenied(payeeA, 600_000, 3);
        _pay(payeeA, 600_000);
        _expectDenied(payeeA, 1, 1);
        _pay(payeeA, 1);
    }

    function test_CheckView() public {
        assertEq(account.check(agent, payeeA, 300_000), 0);
        assertEq(account.check(agent, payeeA, 0), 7);
        assertEq(account.check(stranger, payeeA, 1), 5);
        vm.warp(uint256(validUntil) + 1);
        assertEq(account.check(agent, payeeA, 300_000), 6);
    }

    // T37. Direct calls from the EntryPoint address keep the fuzz run fast.
    function testFuzz_AmountWithinLimits(uint256 a, uint256 b) public {
        a = bound(a, 1, MAX_SINGLE);
        b = bound(b, 1, MAX_SINGLE);

        vm.startPrank(address(entryPoint));
        account.pay(agent, payeeA, a, REF);
        account.pay(agent, payeeB, b, REF);
        vm.stopPrank();

        assertEq(token.balanceOf(payeeA), a);
        assertEq(token.balanceOf(payeeB), b);
        assertEq(_spent(agent), a + b);
        assertEq(token.balanceOf(address(account)), 10 * UNIT - a - b);
    }

    // T38
    function testFuzz_AmountAboveSingle(uint256 amount) public {
        amount = bound(amount, uint256(MAX_SINGLE) + 1, type(uint256).max);

        _expectDenied(payeeA, amount, 3);
        vm.prank(address(entryPoint));
        account.pay(agent, payeeA, amount, REF);

        assertEq(token.balanceOf(address(account)), 10 * UNIT);
        assertEq(_spent(agent), 0);
    }

    // Any recipient outside the list gets nothing, whatever the amount.
    function testFuzz_ForeignRecipientNeverPaid(address to, uint256 amount) public {
        vm.assume(to != payeeA && to != payeeB && to != payeeC && to != address(account));
        amount = bound(amount, 1, type(uint256).max);

        _expectDenied(to, amount, 2);
        vm.prank(address(entryPoint));
        account.pay(agent, to, amount, REF);

        assertEq(token.balanceOf(to), 0);
        assertEq(token.balanceOf(address(account)), 10 * UNIT);
    }

    // Many payments across several windows never beat the cap of a window.
    function testFuzz_WindowCapHolds(uint256[12] memory amounts, uint256[12] memory jumps) public {
        uint256 windowSpent;
        uint256 index = T0 / DAY;
        for (uint256 i = 0; i < amounts.length; i++) {
            vm.warp(block.timestamp + bound(jumps[i], 0, 6 hours));
            if (block.timestamp / DAY != index) {
                index = block.timestamp / DAY;
                windowSpent = 0;
            }
            uint256 amount = bound(amounts[i], 1, 2 * uint256(MAX_SINGLE));
            uint256 before = token.balanceOf(payeeA);

            vm.prank(address(entryPoint));
            account.pay(agent, payeeA, amount, REF);

            windowSpent += token.balanceOf(payeeA) - before;
            assertLe(windowSpent, MAX_DAILY);
            assertEq(account.remainingInWindow(agent), MAX_DAILY - windowSpent);
        }
    }
}
