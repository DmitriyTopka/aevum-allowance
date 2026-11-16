// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// T47. Fuzz runs that sit right on the edges of the rules: the single cap, the
/// window cap, the first and the last second of a window, the first and the
/// last second a key is valid. Limits are random, the second key gets them.
/// Every payment goes through handleOps of the real EntryPoint.
contract BoundariesTest is AllowanceBase {
    bytes32 private constant REF = bytes32("inv-1");
    uint256 private constant FUNDING = 1e30;

    function setUp() public override {
        super.setUp();
        token.mint(address(account), FUNDING);
    }

    // ------------------------------------------------------------- helpers

    function _limits(uint256 singleSeed, uint256 dailySeed) private pure returns (uint128 single, uint128 daily) {
        single = uint128(bound(singleSeed, 1, 1e18));
        daily = uint128(bound(dailySeed, single, uint256(single) * 8));
    }

    function _grantB(uint128 single, uint128 daily, uint32 window, uint48 validAfter, uint48 until) private {
        _grant(agentB, single, daily, window, validAfter, until);
    }

    function _payB(address to, uint256 amount) private {
        _handle(_signedOp(_payCall(agentB, to, amount), agentBPk));
    }

    function _expectDeniedB(address to, uint256 amount, uint8 code) private {
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.PaymentDenied(agentB, to, amount, REF, code);
    }

    /// Spent in the window that holds the current second. The stored counter
    /// alone is not enough: after a window turn it still shows the old window.
    function _spentNow() private view returns (uint256) {
        return account.getSession(agentB).maxDaily - account.remainingInWindow(agentB);
    }

    /// Pays in steps of at most maxSingle until exactly `target` is spent in the window.
    function _fill(uint256 single, uint256 target) private {
        uint256 done = _spentNow();
        while (done < target) {
            uint256 amount = target - done > single ? single : target - done;
            _payB(payeeA, amount);
            done += amount;
        }
        assertEq(_spentNow(), target);
        assertEq(_spent(agentB), target);
    }

    /// The operation is built first: expectRevert must see handleOps as the next call.
    function _payBExpired(address to, uint256 amount) private {
        PackedUserOperation memory op = _signedOp(_payCall(agentB, to, amount), agentBPk);
        _expectFailedOp("AA22 expired or not due");
        _handle(op);
    }

    function _held() private view returns (uint256) {
        return token.balanceOf(address(account));
    }

    // ---------------------------------------------------------- single cap

    function testFuzz_ExactlyMaxSinglePays(uint256 singleSeed, uint256 dailySeed) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        _grantB(single, daily, uint32(DAY), 0, validUntil);
        assertEq(account.check(agentB, payeeA, single), SessionPolicy.OK);

        _payB(payeeA, single);

        assertEq(token.balanceOf(payeeA), single);
        assertEq(_spent(agentB), single);
    }

    function testFuzz_OneAboveMaxSingleDenied(uint256 singleSeed, uint256 dailySeed) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        _grantB(single, daily, uint32(DAY), 0, validUntil);
        uint256 held = _held();
        assertEq(account.check(agentB, payeeA, uint256(single) + 1), SessionPolicy.AMOUNT_EXCEEDS_SINGLE);

        _expectDeniedB(payeeA, uint256(single) + 1, SessionPolicy.AMOUNT_EXCEEDS_SINGLE);
        _payB(payeeA, uint256(single) + 1);

        assertEq(_held(), held);
        assertEq(_spent(agentB), 0);
        // The refusal did not eat the budget: the cap itself still goes through.
        _payB(payeeA, single);
        assertEq(token.balanceOf(payeeA), single);
    }

    /// The widest numbers the fields can hold: no overflow, no truncation.
    function test_LimitsAtUint128Max() public {
        uint128 top = type(uint128).max;
        token.mint(address(account), top);
        _grantB(top, top, uint32(DAY), 0, validUntil);

        _expectDeniedB(payeeA, uint256(top) + 1, SessionPolicy.AMOUNT_EXCEEDS_SINGLE);
        _payB(payeeA, uint256(top) + 1);
        _expectDeniedB(payeeA, type(uint256).max, SessionPolicy.AMOUNT_EXCEEDS_SINGLE);
        _payB(payeeA, type(uint256).max);
        assertEq(token.balanceOf(payeeA), 0);

        _payB(payeeA, top);
        assertEq(token.balanceOf(payeeA), top);
        assertEq(_spent(agentB), top);

        _expectDeniedB(payeeA, 1, SessionPolicy.DAILY_LIMIT);
        _payB(payeeA, 1);
        assertEq(token.balanceOf(payeeA), top);
    }

    // ---------------------------------------------------------- window cap

    function testFuzz_WindowFillsExactlyToMaxDaily(uint256 singleSeed, uint256 dailySeed) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        _grantB(single, daily, uint32(DAY), 0, validUntil);
        uint256 held = _held();

        _fill(single, daily);
        assertEq(token.balanceOf(payeeA), daily);
        assertEq(account.remainingInWindow(agentB), 0);

        // One unit more is one unit too many.
        _expectDeniedB(payeeA, 1, SessionPolicy.DAILY_LIMIT);
        _payB(payeeA, 1);
        assertEq(_held(), held - daily);
        assertEq(_spent(agentB), daily);
    }

    function testFuzz_OneAboveWhatIsLeftDenied(uint256 singleSeed, uint256 dailySeed, uint256 spentSeed) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        vm.assume(single >= 2);
        _grantB(single, daily, uint32(DAY), 0, validUntil);

        // Leave between 1 and maxSingle - 1 in the window.
        uint256 left = bound(spentSeed, 1, single - 1);
        _fill(single, daily - left);

        _expectDeniedB(payeeA, left + 1, SessionPolicy.DAILY_LIMIT);
        _payB(payeeA, left + 1);
        assertEq(_spent(agentB), daily - left);

        _payB(payeeA, left);
        assertEq(_spent(agentB), daily);
        assertEq(token.balanceOf(payeeA), daily);
    }

    // ------------------------------------------------- edges of the window

    /// A full window stays full until its last second and is fresh one second later.
    function testFuzz_WindowTurnsOnTheSecond(uint256 singleSeed, uint256 dailySeed, uint32 window, uint256 offset)
        public
    {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        window = uint32(bound(window, SessionPolicy.MIN_WINDOW, 7 * DAY));
        uint256 index = block.timestamp / window + 1;
        // Start anywhere inside one window.
        vm.warp(index * window + bound(offset, 0, window - 1));
        _grantB(single, daily, window, 0, uint48(block.timestamp + 30 * DAY));
        _fill(single, daily);

        vm.warp((index + 1) * window - 1);
        assertEq(account.remainingInWindow(agentB), 0);
        _expectDeniedB(payeeA, 1, SessionPolicy.DAILY_LIMIT);
        _payB(payeeA, 1);
        assertEq(token.balanceOf(payeeA), daily);

        vm.warp((index + 1) * window);
        assertEq(account.remainingInWindow(agentB), daily);
        _payB(payeeA, single);
        assertEq(token.balanceOf(payeeA), uint256(daily) + single);
        assertEq(_spent(agentB), single);
        assertEq(account.getSession(agentB).windowIndex, index + 1);
    }

    /// A payment in the last second belongs to the old window, the new one starts empty.
    function testFuzz_LastSecondCountsToTheOldWindow(uint256 singleSeed, uint256 dailySeed, uint32 window) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        window = uint32(bound(window, SessionPolicy.MIN_WINDOW, 7 * DAY));
        uint256 index = block.timestamp / window + 1;
        vm.warp(index * window);
        _grantB(single, daily, window, 0, uint48(block.timestamp + 30 * DAY));

        vm.warp((index + 1) * window - 1);
        _payB(payeeA, single);
        assertEq(account.getSession(agentB).windowIndex, index);
        assertEq(account.remainingInWindow(agentB), daily - single);

        vm.warp((index + 1) * window);
        _fill(single, daily);
        assertEq(token.balanceOf(payeeA), uint256(single) + daily);
        _expectDeniedB(payeeA, 1, SessionPolicy.DAILY_LIMIT);
        _payB(payeeA, 1);
    }

    // ------------------------------------------------- edges of the validity

    /// validUntil is the last second the key works, the next second it is dead.
    function testFuzz_ValidUntilExactlyNow(uint256 life) public {
        uint48 until = uint48(block.timestamp + bound(life, 1, 365 * DAY));
        _grantB(MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, until);

        vm.warp(until);
        assertEq(account.check(agentB, payeeA, 1000), SessionPolicy.OK);
        _payB(payeeA, 1000);
        assertEq(token.balanceOf(payeeA), 1000);

        vm.warp(uint256(until) + 1);
        assertEq(account.check(agentB, payeeA, 1000), SessionPolicy.KEY_OUT_OF_TIME);
        uint256 held = _held();
        _payBExpired(payeeA, 1000);
        assertEq(_held(), held);
    }

    /// A grant that ends this very second is refused, one that ends the next second is not.
    function testFuzz_GrantWithValidUntilNow(uint256 jump) public {
        vm.warp(block.timestamp + bound(jump, 0, 365 * DAY));
        address[] memory list = _threeRecipients();

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "validUntil is in the past"));
        account.grantKey(
            agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, uint48(block.timestamp), MAX_OPS, MAX_COST, list
        );

        _grantB(MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, uint48(block.timestamp + 1));
        _payB(payeeA, 1000);
        vm.warp(block.timestamp + 1);
        _payB(payeeA, 1000);
        assertEq(token.balanceOf(payeeA), 2000);
    }

    /// validAfter is the first second the key works, one second earlier it does not.
    function testFuzz_ValidAfterExactlyNow(uint256 delay) public {
        uint48 from = uint48(block.timestamp + bound(delay, 2, 365 * DAY));
        _grantB(MAX_SINGLE, MAX_DAILY, uint32(DAY), from, from + uint48(DAY));

        vm.warp(uint256(from) - 1);
        assertEq(account.check(agentB, payeeA, 1000), SessionPolicy.KEY_OUT_OF_TIME);
        _payBExpired(payeeA, 1000);
        assertEq(token.balanceOf(payeeA), 0);

        vm.warp(from);
        _payB(payeeA, 1000);
        assertEq(token.balanceOf(payeeA), 1000);
    }

    // -------------------------------------------------------------- refusals

    /// T47 without the refusal quota, which comes with item 1.7: a refused
    /// payment moves no money and books no spend, whatever broke the rule.
    function testFuzz_DeniedNeverMovesMoney(
        uint256 singleSeed,
        uint256 dailySeed,
        uint256 spentSeed,
        address to,
        uint256 amount,
        uint8 kind
    ) public {
        (uint128 single, uint128 daily) = _limits(singleSeed, dailySeed);
        _grantB(single, daily, uint32(DAY), 0, validUntil);
        uint256 already = bound(spentSeed, 0, daily);
        _fill(single, already);
        uint256 left = daily - already;

        uint8 code;
        kind = kind % 3;
        if (kind == 0 || left == 0 && kind == 2) {
            // Above the single cap, to a listed address.
            to = payeeB;
            amount = bound(amount, uint256(single) + 1, type(uint256).max);
            code = SessionPolicy.AMOUNT_EXCEEDS_SINGLE;
        } else if (kind == 1) {
            // Any amount to an address outside the list.
            vm.assume(to != payeeA && to != payeeB && to != payeeC && to != address(account));
            amount = bound(amount, 1, type(uint256).max);
            code = SessionPolicy.RECIPIENT_NOT_ALLOWED;
        } else {
            // Inside the single cap, above what is left in the window.
            vm.assume(left < single);
            to = payeeB;
            amount = bound(amount, left + 1, single);
            code = SessionPolicy.DAILY_LIMIT;
        }

        uint256 held = _held();
        uint256 theirs = token.balanceOf(to);
        assertEq(account.check(agentB, to, amount), code);

        _expectDeniedB(to, amount, code);
        _payB(to, amount);

        assertEq(_held(), held);
        assertEq(token.balanceOf(to), theirs);
        assertEq(_spent(agentB), already);
    }
}
