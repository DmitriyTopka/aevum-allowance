// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Vm} from "forge-std/Vm.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {MockFiatToken} from "./mocks/MockFiatToken.sol";

/// Gas cap of an agent key. The key signs the gas fields of its own operation
/// and anyone may call handleOps and keep the fee, so validation refuses an
/// operation that reserves more than maxCostPerOp wei of the deposit.
/// The base grant gives the agent key MAX_COST = 0.00055 ether.
contract GasCapTest is AllowanceBase {
    uint256 private constant SMALL = 1000;
    // What an honest operation asks for on the arena, with room to spare.
    uint256 private constant VERIFICATION_GAS = 130_000;
    uint256 private constant CALL_GAS = 90_000;
    uint256 private constant PRE_VERIFICATION_GAS = 55_000;
    uint256 private constant GAS = VERIFICATION_GAS + CALL_GAS + PRE_VERIFICATION_GAS;

    function _payOp(uint256 verificationGas, uint256 callGas, uint256 preVerificationGas, uint256 maxFee)
        private
        view
        returns (PackedUserOperation memory op)
    {
        op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        _setGas(op, verificationGas, callGas, preVerificationGas, maxFee, maxFee);
        return _sign(op, agentPk);
    }

    function _tryHandle(PackedUserOperation memory op) private returns (bool landed) {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.prank(bundler, bundler);
        try entryPoint.handleOps(ops, bundler) {
            landed = true;
        } catch {}
    }

    function _expectAboveCap(uint256 gas, uint256 maxFee) private {
        _expectAccountRevert(
            abi.encodeWithSelector(AllowanceAccount.GasCostAboveCap.selector, gas, maxFee, uint256(MAX_COST))
        );
    }

    // T48
    function test_HonestOpPassesUnderGasCap() public {
        vm.fee(7);
        vm.txGasPrice(1 gwei);
        uint256 deposit = account.getDeposit();

        _handle(_payOp(VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 2 gwei));

        assertEq(token.balanceOf(payeeA), SMALL);
        uint256 taken = deposit - account.getDeposit();
        assertGt(taken, 0);
        assertLe(taken, GAS * 2 gwei);
        assertLe(taken, MAX_COST);
        assertEq(bundler.balance, taken);
    }

    // T49
    function test_PriceAboveCapRejected() public {
        uint256 deposit = account.getDeposit();
        // The same honest limits, priced at 1500 gwei: the drain from the 1.7 notes.
        PackedUserOperation memory op = _payOp(VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 1500 gwei);
        _expectAboveCap(GAS, 1500 gwei);
        _handle(op);

        assertEq(account.getDeposit(), deposit);
        assertEq(bundler.balance, 0);
        assertEq(token.balanceOf(payeeA), 0);
        assertEq(_ops(agent), 0);
    }

    // T50
    function test_GasLimitsAboveCapRejected() public {
        uint256 deposit = account.getDeposit();
        // 1 gwei leaves room for 550 000 gas. Each limit alone goes over it.
        uint256 tooMuch = uint256(MAX_COST) / 1 gwei;

        PackedUserOperation memory op = _payOp(tooMuch, CALL_GAS, PRE_VERIFICATION_GAS, 1 gwei);
        _expectAboveCap(tooMuch + CALL_GAS + PRE_VERIFICATION_GAS, 1 gwei);
        _handle(op);

        op = _payOp(VERIFICATION_GAS, tooMuch, PRE_VERIFICATION_GAS, 1 gwei);
        _expectAboveCap(VERIFICATION_GAS + tooMuch + PRE_VERIFICATION_GAS, 1 gwei);
        _handle(op);

        op = _payOp(VERIFICATION_GAS, CALL_GAS, tooMuch, 1 gwei);
        _expectAboveCap(VERIFICATION_GAS + CALL_GAS + tooMuch, 1 gwei);
        _handle(op);

        assertEq(account.getDeposit(), deposit);
        assertEq(_ops(agent), 0);
    }

    /// The cap is on the product, to the wei.
    function test_GasCostExactlyAtCapPasses() public {
        // 350 000 gas at 2 gwei is the cap itself.
        uint256 preVerificationGas = uint256(MAX_COST) / 2 gwei - VERIFICATION_GAS - CALL_GAS;
        assertEq(_validate(_payOp(VERIFICATION_GAS, CALL_GAS, preVerificationGas, 2 gwei)) & 1, 0);

        PackedUserOperation memory op = _payOp(VERIFICATION_GAS, CALL_GAS, preVerificationGas + 1, 2 gwei);
        _expectAboveCap(uint256(MAX_COST) / 2 gwei + 1, 2 gwei);
        _handle(op);

        op = _payOp(VERIFICATION_GAS, CALL_GAS, preVerificationGas, 2 gwei + 1);
        _expectAboveCap(uint256(MAX_COST) / 2 gwei, 2 gwei + 1);
        _handle(op);
    }

    /// A free operation reserves nothing, whatever its limits say.
    function test_ZeroFeeNeverAboveCap() public {
        uint256 deposit = account.getDeposit();
        _handle(_payOp(2_000_000, 2_000_000, 2_000_000, 0));
        assertEq(account.getDeposit(), deposit);
        assertEq(token.balanceOf(payeeA), SMALL);
    }

    /// Numbers that would overflow a plain multiplication are refused the same way.
    function test_HugeGasFieldsRejectedWithoutOverflow() public {
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        op.accountGasLimits = bytes32(type(uint256).max);
        op.gasFees = bytes32(type(uint256).max);
        op.preVerificationGas = type(uint128).max;
        op = _sign(op, agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(
            abi.encodeWithSelector(
                AllowanceAccount.GasCostAboveCap.selector,
                3 * uint256(type(uint128).max),
                uint256(type(uint128).max),
                uint256(MAX_COST)
            )
        );
        account.validateUserOp(op, hash, 0);

        op.preVerificationGas = type(uint256).max;
        op = _sign(op, agentPk);
        hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(
            abi.encodeWithSelector(
                AllowanceAccount.GasCostAboveCap.selector,
                type(uint256).max,
                uint256(type(uint128).max),
                uint256(MAX_COST)
            )
        );
        account.validateUserOp(op, hash, 0);
    }

    // T51
    function test_PaymasterRejected() public {
        uint256 deposit = account.getDeposit();
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        _setGas(op, VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 1 gwei, 1 gwei);
        // Paymaster address, then its two gas limits, as v0.7 packs them.
        op.paymasterAndData = abi.encodePacked(makeAddr("paymaster"), uint128(100_000), uint128(50_000));
        op = _sign(op, agentPk);

        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(AllowanceAccount.PaymasterNotAllowed.selector);
        account.validateUserOp(op, hash, 0);

        _expectAccountRevert(abi.encodeWithSelector(AllowanceAccount.PaymasterNotAllowed.selector));
        _handle(op);
        assertEq(account.getDeposit(), deposit);
        assertEq(token.balanceOf(payeeA), 0);
    }

    /// A single byte in the paymaster field is enough for a refusal.
    function test_AnyPaymasterDataRejected() public {
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        op.paymasterAndData = hex"00";
        op = _sign(op, agentPk);
        bytes32 hash = entryPoint.getUserOpHash(op);
        vm.prank(address(entryPoint));
        vm.expectRevert(AllowanceAccount.PaymasterNotAllowed.selector);
        account.validateUserOp(op, hash, 0);
    }

    // T52
    function test_OwnerIsNotBoundByGasCap() public {
        vm.txGasPrice(100 gwei);
        bytes memory exec = abi.encodeCall(
            AllowanceAccount.execute, (address(token), 0, abi.encodeCall(MockFiatToken.transfer, (notListed, UNIT)))
        );
        PackedUserOperation memory op = _op(exec, 0);
        _setGas(op, 500_000, 500_000, 500_000, 100 gwei, 100 gwei);
        assertGt(1_500_000 * 100 gwei, uint256(MAX_COST));
        uint256 deposit = account.getDeposit();

        _handle(_sign(op, ownerPk));

        assertEq(token.balanceOf(notListed), UNIT);
        assertGt(deposit - account.getDeposit(), MAX_COST);
    }

    /// A stranger who copies an expensive operation gets the plain signature
    /// failure, the same answer as for any other operation of his.
    function test_StrangerGetsSignatureFailureNotGasError() public {
        PackedUserOperation memory op = _op(_payCall(agent, payeeA, SMALL), uint128(uint160(agent)));
        _setGas(op, VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 1500 gwei, 1500 gwei);
        assertEq(_validate(_sign(op, strangerPk)), 1);
    }

    function test_GrantKeyRejectsZeroCostCap() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "maxCostPerOp is zero"));
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, 0, _threeRecipients());
    }

    function test_GrantKeyStoresCostCap() public {
        _grantCost(agentB, 123_456 gwei);
        assertEq(account.getSession(agentB).maxCostPerOp, 123_456 gwei);
        assertEq(account.getSession(agent).maxCostPerOp, MAX_COST);

        // A new grant brings its own cap.
        vm.prank(owner);
        account.revokeKey(agentB);
        _grantCost(agentB, 1);
        assertEq(account.getSession(agentB).maxCostPerOp, 1);
    }

    /// The answer of validation does not move with the clock, the block or the
    /// gas price of the chain: it reads the fields of the operation and nothing else.
    function test_GasCheckReadsNoChainState() public {
        PackedUserOperation memory fine = _payOp(VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 2 gwei);
        PackedUserOperation memory pricey = _payOp(VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 3 gwei);
        bytes32 priceyHash = entryPoint.getUserOpHash(pricey);
        uint256 first = _validate(fine);

        uint256[3] memory baseFees = [uint256(0), 1 gwei, 5000 gwei];
        for (uint256 i = 0; i < baseFees.length; i++) {
            vm.fee(baseFees[i]);
            vm.txGasPrice(baseFees[i] + i);
            vm.warp(T0 + i * 7 * DAY);
            vm.roll(1 + i * 1_000_000);

            assertEq(_validate(fine), first);
            vm.prank(address(entryPoint));
            vm.expectRevert(
                abi.encodeWithSelector(AllowanceAccount.GasCostAboveCap.selector, GAS, 3 gwei, uint256(MAX_COST))
            );
            account.validateUserOp(pricey, priceyHash, 0);
        }
    }

    /// T35, closed here with an opcode trace. Validation of an agent operation
    /// and of an owner operation, with and without a prefund to pay, runs none
    /// of the opcodes ERC-7562 bans (OP-011, OP-012). An agent operation writes
    /// storage, the hourly count, and the account never runs DELEGATECALL or
    /// CALLCODE, so every SSTORE of the account lands in its own storage
    /// (STO-010). An owner operation writes nothing. Which slots are written is
    /// checked without a tracer in HourNonce.t.sol.
    /// The trace needs the tracer of forge: run with -vvv, otherwise it is skipped.
    function test_ValidationRunsNoBannedOpcodes() public {
        try vm.startDebugTraceRecording() {}
        catch {
            vm.skip(true);
        }
        // The detector does see opcodes: check() reads the clock.
        account.check(agent, payeeA, SMALL);
        Vm.DebugStep[] memory control = vm.stopAndReturnDebugTraceRecording();
        bool sawTimestamp;
        for (uint256 j = 0; j < control.length; j++) {
            if (control[j].contractAddr == address(account) && control[j].opcode == 0x42) sawTimestamp = true;
        }
        assertTrue(sawTimestamp, "the trace does not show TIMESTAMP where there is one");

        bytes memory exec = abi.encodeCall(AllowanceAccount.execute, (address(token), 0, ""));
        PackedUserOperation[2] memory ops =
            [_payOp(VERIFICATION_GAS, CALL_GAS, PRE_VERIFICATION_GAS, 2 gwei), _signedOp(exec, ownerPk)];

        for (uint256 i = 0; i < 4; i++) {
            PackedUserOperation memory op = ops[i % 2];
            bytes32 hash = entryPoint.getUserOpHash(op);
            vm.prank(address(entryPoint));
            vm.startDebugTraceRecording();
            account.validateUserOp(op, hash, i < 2 ? 0 : 1000);
            Vm.DebugStep[] memory steps = vm.stopAndReturnDebugTraceRecording();

            uint256 own;
            uint256 stores;
            for (uint256 j = 0; j < steps.length; j++) {
                if (steps[j].contractAddr != address(account)) continue;
                own++;
                uint8 opcode = steps[j].opcode;
                if (opcode == 0x55) stores++;
                // BALANCE, ORIGIN, GASPRICE, BLOCKHASH to GASLIMIT, SELFBALANCE to BLOBBASEFEE.
                bool banned = opcode == 0x31 || opcode == 0x32 || opcode == 0x3a || (opcode >= 0x40 && opcode <= 0x45)
                    || (opcode >= 0x47 && opcode <= 0x4a);
                // TSTORE, CREATE, CREATE2, INVALID, SELFDESTRUCT, and the two calls
                // that would run foreign code on the storage of the account.
                banned = banned || opcode == 0x5d || opcode == 0xf0 || opcode == 0xf5 || opcode == 0xfe
                    || opcode == 0xff || opcode == 0xf2 || opcode == 0xf4;
                assertFalse(banned, "banned opcode in validation");
                if (opcode == 0x5a) {
                    // GAS is allowed only right before a call.
                    uint8 next = steps[j + 1].opcode;
                    assertTrue(next == 0xf1 || next == 0xfa, "GAS not followed by a call");
                }
            }
            assertGt(own, 100, "trace missed the account");
            // Agent: the count, and the hour on the first operation of the hour. Owner: nothing.
            if (i % 2 == 0) assertTrue(stores == 1 || stores == 2, "agent validation must write the count");
            else assertEq(stores, 0, "owner validation wrote storage");
        }
    }

    // T53
    /// Whatever gas fields the key signs and whatever the chain charges, one
    /// operation takes at most maxCostPerOp from the deposit, and all of it
    /// goes to the fee recipient. An operation above the cap takes nothing.
    function testFuzz_ChargeNeverAboveCap(
        uint256 capSeed,
        uint256 verificationSeed,
        uint256 callSeed,
        uint256 preVerificationSeed,
        uint256 feeSeed,
        uint256 prioritySeed,
        uint256 baseFeeSeed,
        bool toStranger
    ) public {
        uint128 cap = uint128(bound(capSeed, 1, 0.01 ether));
        _grantCost(agentB, cap);

        // Three runs out of four give validation enough gas to finish.
        uint256 verificationGas = bound(verificationSeed, verificationSeed % 4 == 0 ? 0 : 60_000, 1_000_000);
        uint256 callGas = bound(callSeed, 0, 1_000_000);
        uint256 preVerificationGas = bound(preVerificationSeed, 0, 1_000_000);
        uint256 gas = verificationGas + callGas + preVerificationGas;
        // Half of the runs price the operation close to the cap, from both sides.
        uint256 edge = gas == 0 ? 1 gwei : cap / gas;
        uint256 maxFee = feeSeed % 2 == 0 ? bound(feeSeed, 0, 2 * edge + 1) : bound(feeSeed, 0, 10_000 gwei);
        uint256 priorityFee = bound(prioritySeed, 0, 2 * maxFee);
        uint256 baseFee = bound(baseFeeSeed, 0, 100 gwei);
        vm.fee(baseFee);
        vm.txGasPrice(baseFee + priorityFee);

        PackedUserOperation memory op =
            _op(_payCall(agentB, toStranger ? notListed : payeeA, SMALL), uint128(uint160(agentB)));
        _setGas(op, verificationGas, callGas, preVerificationGas, maxFee, priorityFee);
        op = _sign(op, agentBPk);

        uint256 deposit = account.getDeposit();
        uint256 collected = bundler.balance;
        bool landed = _tryHandle(op);
        uint256 taken = deposit - account.getDeposit();

        assertLe(taken, cap, "one operation took more than maxCostPerOp");
        assertEq(bundler.balance - collected, taken, "fee recipient and deposit disagree");
        if (gas * maxFee > cap) assertFalse(landed, "operation above the cap landed");
        if (!landed) assertEq(taken, 0, "refused operation was charged");
    }
}
