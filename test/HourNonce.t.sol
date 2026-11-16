// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Vm} from "forge-std/Vm.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// The hour in the nonce. An agent operation carries
/// nonce = lane (128 bits) | hour index (64 bits) | sequence (64 bits),
/// validation counts it for that hour and hands the hour to the EntryPoint
/// as time bounds. So the deposit pays for at most maxOpsPerHour operations
/// of a key in an hour, by any route. The first two tests are the two ways
/// around the old counter from SPEC_NOTES_1.7.
contract HourNonceTest is AllowanceBase {
    uint256 private constant HOUR = 3600;
    uint256 private constant SMALL = 1000;
    uint64 private constant HOUR_0 = uint64(T0 / HOUR);
    // Slot of the _sessions mapping, see `forge inspect AllowanceAccount storage-layout`.
    uint256 private constant SESSIONS_SLOT = 1;

    function _capReached(uint256 index) private view returns (bytes memory) {
        return abi.encodeWithSelector(
            IEntryPoint.FailedOpWithRevert.selector,
            index,
            "AA23 reverted",
            abi.encodeWithSelector(AllowanceAccount.OpsCapReached.selector, agent)
        );
    }

    /// `n` operations of the agent key, each on a lane of its own, in the hour of the block.
    function _bundle(uint256 n, uint128 firstLane) private view returns (PackedUserOperation[] memory ops) {
        ops = new PackedUserOperation[](n);
        for (uint256 i = 0; i < n; i++) {
            ops[i] = _sign(_op(_payCall(agent, payeeA, SMALL), firstLane + uint128(i)), agentPk);
        }
    }

    function _tryHandle(PackedUserOperation memory op) private returns (bool landed) {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.prank(bundler, bundler);
        try entryPoint.handleOps(ops, bundler) {
            landed = true;
        } catch {}
    }

    function _opInHourSigned(uint64 hour) private view returns (PackedUserOperation memory) {
        return _sign(_opInHour(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)), hour), agentPk);
    }

    // ------------------------------------------------ the two ways around

    /// Way one: a hundred operations of the key in one handleOps call, each
    /// on its own lane. Validation of the 31st reverts, the EntryPoint reverts
    /// the whole call, the deposit pays nothing. Thirty in one call do land,
    /// and that is all the hour has.
    function test_BundleOfHundredCostsNoMoreThanTheCap() public {
        uint256 deposit = account.getDeposit();

        PackedUserOperation[] memory hundred = _bundle(100, 5000);
        vm.expectRevert(_capReached(MAX_OPS));
        vm.prank(bundler, bundler);
        entryPoint.handleOps(hundred, bundler);

        assertEq(account.getDeposit(), deposit, "a refused bundle took gas");
        assertEq(_ops(agent), 0);
        assertEq(token.balanceOf(payeeA), 0);
        assertEq(bundler.balance, 0);

        // One more than the cap is refused the same way.
        PackedUserOperation[] memory oneTooMany = _bundle(uint256(MAX_OPS) + 1, 5000);
        vm.expectRevert(_capReached(MAX_OPS));
        vm.prank(bundler, bundler);
        entryPoint.handleOps(oneTooMany, bundler);
        assertEq(account.getDeposit(), deposit);

        // Exactly the cap fits.
        PackedUserOperation[] memory thirty = _bundle(MAX_OPS, 5000);
        vm.prank(bundler, bundler);
        entryPoint.handleOps(thirty, bundler);
        assertEq(_ops(agent), MAX_OPS);
        assertEq(token.balanceOf(payeeA), uint256(MAX_OPS) * SMALL);

        // The rest of the hour: nothing more lands, alone or in a bundle.
        uint256 afterThirty = account.getDeposit();
        PackedUserOperation[] memory more = _bundle(70, 9000);
        vm.expectRevert(_capReached(0));
        vm.prank(bundler, bundler);
        entryPoint.handleOps(more, bundler);
        for (uint256 i = 0; i < 70; i++) {
            assertFalse(_tryHandle(more[i]));
        }
        vm.warp(T0 + HOUR - 1);
        assertFalse(_tryHandle(_signedOp(_payCall(agent, payeeA, SMALL), agentPk)));

        assertEq(account.getDeposit(), afterThirty, "an operation past the cap took gas");
        uint256 taken = deposit - account.getDeposit();
        assertGt(taken, 0);
        assertLe(taken, uint256(MAX_OPS) * MAX_COST, "the hour cost more than maxOpsPerHour * maxCostPerOp");
        assertEq(bundler.balance, taken);
    }

    /// Way two: two hundred single operations with callGasLimit = 1000. pay()
    /// runs out of gas before its first line is done, so a counter kept in
    /// execution never moved. Validation has counted each of them: thirty
    /// land, a hundred and seventy are refused for free.
    function test_StarvedCallsCostNoMoreThanTheCap() public {
        uint256 deposit = account.getDeposit();
        uint256 landed;
        for (uint256 i = 0; i < 200; i++) {
            PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
            _setGas(op, 300_000, 1000, 50_000, 1 gwei, 1 gwei);
            uint256 before = account.getDeposit();
            if (_tryHandle(_sign(op, agentPk))) {
                landed++;
                assertGt(before - account.getDeposit(), 0);
                assertLe(before - account.getDeposit(), MAX_COST);
            } else {
                assertEq(account.getDeposit(), before, "a refused operation took gas");
            }
        }

        assertEq(landed, MAX_OPS);
        assertEq(_ops(agent), MAX_OPS, "starved calls were not counted");
        assertEq(token.balanceOf(payeeA), 0);
        assertEq(_spent(agent), 0);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);
        uint256 taken = deposit - account.getDeposit();
        assertLe(taken, uint256(MAX_OPS) * MAX_COST, "the hour cost more than maxOpsPerHour * maxCostPerOp");
        assertEq(bundler.balance, taken);
    }

    /// Both ways and honest payments mixed, over three hours, with a small cap
    /// and operations priced at the gas cap: no hour costs more than its bound.
    function test_NoHourCostsMoreThanItsBound() public {
        vm.prank(owner);
        account.grantKey(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, 4, MAX_COST, _threeRecipients());

        for (uint256 h = 0; h < 3; h++) {
            vm.warp(T0 + h * HOUR + 7 * h);
            uint256 deposit = account.getDeposit();
            uint256 landed;
            for (uint256 i = 0; i < 12; i++) {
                PackedUserOperation memory op =
                    _op(_payCall(agentB, i % 3 == 0 ? notListed : payeeA, SMALL), uint128(i % 5));
                // 700 000 gas at 1 gwei is the cap itself. Every other one is starved.
                _setGas(op, 300_000, i % 2 == 0 ? 1000 : 100_000, i % 2 == 0 ? 399_000 : 300_000, 1 gwei, 1 gwei);
                if (_tryHandle(_sign(op, agentBPk))) landed++;
            }
            assertEq(landed, 4);
            assertEq(_ops(agentB), 4);
            uint256 taken = deposit - account.getDeposit();
            assertLe(taken, 4 * uint256(MAX_COST));
            // The preVerificationGas is charged in full, so the hour comes close to the bound.
            assertGt(taken, 2 * uint256(MAX_COST));
        }
    }

    // ------------------------------------------------------ the wrong hour

    /// An operation that names any hour but the hour of the block is refused
    /// by the EntryPoint, by time. Nothing is charged and nothing is counted.
    function test_WrongHourRejectedByEntryPoint() public {
        vm.warp(T0 + 1234);
        _pay(payeeA, SMALL);
        SessionPolicy.Session memory before = account.getSession(agent);
        uint256 deposit = account.getDeposit();

        uint64[5] memory hours_ = [HOUR_0 - 1, HOUR_0 + 1, HOUR_0 + 24, uint64(0), HOUR_0 - 1000];
        for (uint256 i = 0; i < hours_.length; i++) {
            PackedUserOperation memory op = _opInHourSigned(hours_[i]);
            _expectFailedOp("AA22 expired or not due");
            _handle(op);
        }

        SessionPolicy.Session memory then_ = account.getSession(agent);
        assertEq(then_.opsCount, before.opsCount);
        assertEq(then_.opsHourIndex, before.opsHourIndex);
        assertEq(account.getDeposit(), deposit);
        assertEq(token.balanceOf(payeeA), SMALL);

        // The right hour still works.
        _pay(payeeA, SMALL);
        assertEq(_ops(agent), 2);
    }

    /// A wrong hour cannot wipe a full counter either: the write that would
    /// start the next hour early is undone with the rest of handleOps.
    function test_FutureHourDoesNotResetAFullCounter() public {
        for (uint256 i = 0; i < MAX_OPS; i++) {
            _pay(notListed, SMALL);
        }
        uint256 deposit = account.getDeposit();

        PackedUserOperation memory early = _opInHourSigned(HOUR_0 + 1);
        _expectFailedOp("AA22 expired or not due");
        _handle(early);

        assertEq(_ops(agent), MAX_OPS);
        assertEq(account.getSession(agent).opsHourIndex, HOUR_0);
        assertEq(account.getDeposit(), deposit);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OPS_CAP);

        // In a bundle behind a good operation of another key it is no different.
        _grant(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil);
        PackedUserOperation[] memory ops = new PackedUserOperation[](2);
        ops[0] = _signedOp(_payCall(agentB, payeeA, SMALL), agentBPk);
        ops[1] = early;
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, uint256(1), "AA22 expired or not due"));
        vm.prank(bundler, bundler);
        entryPoint.handleOps(ops, bundler);
        assertEq(_ops(agent), MAX_OPS);
        assertEq(_ops(agentB), 0);
        assertEq(account.getDeposit(), deposit);
    }

    /// An hour whose first second does not fit into 48 bits has no time bounds to give.
    function test_HourBeyondTheClockRejected() public {
        uint64 tooFar = uint64(uint256(type(uint48).max) / HOUR + 1);
        PackedUserOperation memory op = _opInHourSigned(tooFar);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.NonceHourOutOfRange.selector, tooFar));
        _handle(op);

        op = _opInHourSigned(type(uint64).max);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.NonceHourOutOfRange.selector, type(uint64).max));
        _handle(op);
        assertEq(_ops(agent), 0);
    }

    /// Fuzz: whatever hour the nonce names and whatever the clock shows, the
    /// operation lands only when the two agree.
    function testFuzz_OnlyTheHourOfTheBlockLands(uint64 hour, uint256 jump, bool same) public {
        uint256 nowTs = T0 + bound(jump, 0, 20 * DAY);
        vm.warp(nowTs);
        if (same) hour = uint64(nowTs / HOUR);
        uint256 deposit = account.getDeposit();

        bool landed = _tryHandle(_opInHourSigned(hour));

        assertEq(landed, hour == nowTs / HOUR);
        if (landed) {
            assertEq(_ops(agent), 1);
            assertEq(account.getSession(agent).opsHourIndex, hour);
            assertEq(token.balanceOf(payeeA), SMALL);
        } else {
            assertEq(_ops(agent), 0);
            assertEq(account.getSession(agent).opsHourIndex, 0);
            assertEq(account.getDeposit(), deposit);
        }
    }

    // ----------------------------------------------------- turn of the hour

    function test_HourTurn() public {
        // Last second of the hour: the whole cap goes through.
        vm.warp(T0 + HOUR - 1);
        for (uint256 i = 0; i < MAX_OPS; i++) {
            _pay(notListed, SMALL);
        }
        PackedUserOperation memory late = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
        assertFalse(_tryHandle(late));

        // First second of the next one. The operation built a second ago names
        // the old hour: the count of that hour is full, validation refuses it.
        vm.warp(T0 + HOUR);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.OpsCapReached.selector, agent));
        _handle(late);

        // One built now lands, and the new hour has its own thirty: calendar
        // hours, sixty operations in two seconds are within the rules.
        for (uint256 i = 0; i < MAX_OPS; i++) {
            _pay(notListed, SMALL);
        }
        assertEq(_ops(agent), MAX_OPS);
        assertEq(account.getSession(agent).opsHourIndex, HOUR_0 + 1);
        assertFalse(_tryHandle(_signedOp(_payCall(agent, payeeA, SMALL), agentPk)));

        // The old hour is over for good: AA22 from the EntryPoint.
        _expectFailedOp("AA22 expired or not due");
        _handle(late);
    }

    /// An operation signed in one hour and sent in the next is refused by
    /// time even when the old hour was far from full.
    function test_OperationOfThePastHourIsDead() public {
        _pay(payeeA, SMALL);
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);

        vm.warp(T0 + HOUR);
        uint256 deposit = account.getDeposit();
        _expectFailedOp("AA22 expired or not due");
        _handle(op);
        // Rolled back with the rest: the stored hour is still the old one.
        assertEq(account.getSession(agent).opsHourIndex, HOUR_0);
        assertEq(account.getSession(agent).opsCount, 1);
        assertEq(account.getDeposit(), deposit);
        assertEq(account.check(agent, payeeA, SMALL), SessionPolicy.OK);
    }

    // --------------------------------------------------------------- replay

    function test_ReplayRejectedInAnyHour() public {
        PackedUserOperation memory op = _signedOp(_payCall(agent, payeeA, SMALL), agentPk);
        _handle(op);
        assertEq(_ops(agent), 1);

        // Same hour: the sequence of that lane has moved on.
        _expectFailedOp("AA25 invalid account nonce");
        _handle(op);

        // A sequence number ahead of its turn is no better.
        PackedUserOperation memory ahead = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        ahead.nonce += 1;
        ahead = _sign(ahead, agentPk);
        _expectFailedOp("AA25 invalid account nonce");
        _handle(ahead);

        // Next hour: still a used nonce. The EntryPoint looks at the nonce first.
        vm.warp(T0 + HOUR);
        _expectFailedOp("AA25 invalid account nonce");
        _handle(op);

        assertEq(_ops(agent), 1);
        assertEq(token.balanceOf(payeeA), SMALL);
    }

    /// Lanes do not multiply the cap: every lane of a key feeds one counter.
    function test_LanesShareOneCounter() public {
        for (uint256 i = 0; i < MAX_OPS; i++) {
            _handle(_sign(_op(_payCall(agent, notListed, SMALL), uint128(i * 1e30 + 1)), agentPk));
        }
        assertEq(_ops(agent), MAX_OPS);
        PackedUserOperation memory op = _sign(_op(_payCall(agent, payeeA, SMALL), type(uint128).max), agentPk);
        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.OpsCapReached.selector, agent));
        _handle(op);
    }

    /// Keys do not share a counter: one full key leaves the other alone.
    function test_KeysCountApart() public {
        _grantOps(agentB, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, 2);
        _handle(_signedOp(_payCall(agentB, payeeA, SMALL), agentBPk));
        _handle(_signedOp(_payCall(agentB, payeeA, SMALL), agentBPk));
        assertFalse(_tryHandle(_signedOp(_payCall(agentB, payeeA, SMALL), agentBPk)));

        _pay(payeeA, SMALL);
        assertEq(_ops(agent), 1);
        assertEq(_ops(agentB), 2);
    }

    /// The owner is not counted and needs no hour in the nonce.
    function test_OwnerOperationsAreNotCounted() public {
        bytes memory exec = abi.encodeCall(AllowanceAccount.execute, (address(token), 0, ""));
        for (uint256 i = 0; i < 3; i++) {
            PackedUserOperation memory op = _opInHour(exec, 7, uint64(i * 1e9));
            _handle(_sign(op, ownerPk));
        }
        assertEq(_ops(agent), 0);
    }

    // ------------------------------------------------- nonce for the service

    function test_NonceKeyView() public {
        // lane | hour, the hour in the low 64 bits of the 192 bit key.
        assertEq(account.nonceKeyAt(T0, 0), HOUR_0);
        assertEq(account.nonceKeyAt(T0 + HOUR - 1, 0), HOUR_0);
        assertEq(account.nonceKeyAt(T0 + HOUR, 0), HOUR_0 + 1);
        assertEq(account.nonceKeyAt(T0, 5), (uint192(5) << 64) | HOUR_0);
        assertEq(account.nonceKeyAt(T0, type(uint128).max), (uint192(type(uint128).max) << 64) | HOUR_0);

        // The full nonce: key in the upper 192 bits, sequence below.
        uint256 nonce = account.agentNonce(5);
        assertEq(nonce, (uint256(5) << 128) | (uint256(HOUR_0) << 64));
        assertEq(nonce, entryPoint.getNonce(address(account), account.nonceKeyAt(vm.getBlockTimestamp(), 5)));
        assertEq(SessionPolicy.hourOfNonce(nonce), HOUR_0);

        // An operation built from the view lands, and the sequence moves on.
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), 0);
        op.nonce = nonce;
        _handle(_sign(op, agentPk));
        assertEq(token.balanceOf(payeeA), SMALL);
        assertEq(account.agentNonce(5), nonce + 1);

        // A new hour starts every lane from sequence zero.
        vm.warp(T0 + HOUR);
        assertEq(account.agentNonce(5), (uint256(5) << 128) | (uint256(HOUR_0 + 1) << 64));
    }

    // ------------------------------------------------------ what it writes

    /// ERC-7562 lets validation write the storage of the account itself
    /// (STO-010) and nothing else. Recorded with the state diff of forge:
    /// validation of an agent operation writes two slots of the session of
    /// its key and no other slot anywhere, validation of an owner operation
    /// writes nothing.
    function test_ValidationWritesOnlyOwnSessionSlots() public {
        bytes32 base = keccak256(abi.encode(agent, SESSIONS_SLOT));
        bytes32 countSlot = bytes32(uint256(base) + 1); // spentInWindow, windowIndex, window, opsCount
        bytes32 hourSlot = bytes32(uint256(base) + 2); // validity, epoch, status, maxOpsPerHour, opsHourIndex

        // First operation of the hour: the count and the hour.
        (uint256 writes, uint256 foreign) = _validationWrites(_signedOp(_payCall(agent, payeeA, SMALL), agentPk), 0);
        assertEq(writes, 2);
        assertEq(foreign, 0);
        assertEq(_ops(agent), 1);
        assertEq(uint256(vm.load(address(account), countSlot)) >> 224, 1);
        assertEq(uint256(vm.load(address(account), hourSlot)) >> 168, HOUR_0);

        // Second one: the count alone. With a prefund to pay it is the same.
        PackedUserOperation memory op = _sign(_op(_payCall(agent, payeeA, SMALL), 77), agentPk);
        (writes, foreign) = _validationWrites(op, 0);
        assertEq(writes, 1);
        assertEq(foreign, 0);
        vm.deal(address(account), 1 ether);
        (writes, foreign) = _validationWrites(_sign(_op(_payCall(agent, payeeA, SMALL), 78), agentPk), 1000);
        assertEq(writes, 1);
        assertEq(foreign, 0);
        assertEq(_ops(agent), 3);

        // The owner: no write at all.
        bytes memory exec = abi.encodeCall(AllowanceAccount.execute, (address(token), 0, ""));
        (writes, foreign) = _validationWrites(_signedOp(exec, ownerPk), 0);
        assertEq(writes, 0);
        assertEq(foreign, 0);
    }

    /// Runs validateUserOp for real and reads the state diff. `writes`: slots
    /// of the agent session written in the account. `foreign`: writes to any
    /// other slot of the account or to any other contract. The deposit book of
    /// the EntryPoint is its own business when it takes the prefund.
    function _validationWrites(PackedUserOperation memory op, uint256 missingFunds)
        private
        returns (uint256 writes, uint256 foreign)
    {
        bytes32 base = keccak256(abi.encode(agent, SESSIONS_SLOT));
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.startStateDiffRecording();
        vm.prank(address(entryPoint));
        account.validateUserOp(op, hash, missingFunds);
        Vm.AccountAccess[] memory accesses = vm.stopAndReturnStateDiff();

        uint256 seen;
        for (uint256 i = 0; i < accesses.length; i++) {
            Vm.StorageAccess[] memory storageAccesses = accesses[i].storageAccesses;
            for (uint256 j = 0; j < storageAccesses.length; j++) {
                seen++;
                if (!storageAccesses[j].isWrite) continue;
                uint256 offset;
                unchecked {
                    offset = uint256(storageAccesses[j].slot) - uint256(base);
                }
                if (storageAccesses[j].account == address(account) && (offset == 1 || offset == 2)) writes++;
                else if (storageAccesses[j].account != address(entryPoint)) foreign++;
            }
        }
        assertGt(seen, 0, "the state diff saw no storage access");
    }
}
