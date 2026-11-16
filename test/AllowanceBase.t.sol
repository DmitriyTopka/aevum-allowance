// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {EntryPoint} from "account-abstraction/core/EntryPoint.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {AllowanceFactory} from "../src/AllowanceFactory.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";
import {MockFiatToken} from "./mocks/MockFiatToken.sol";

/// Shared setup: a real EntryPoint v0.7, a tUSD8 mock, one account with one agent key.
abstract contract AllowanceBase is Test {
    uint256 internal constant UNIT = 1e6; // 1 tUSD8
    uint256 internal constant DAY = 86400;
    // 01:00 UTC of some day, so a day window has 23 hours left.
    uint256 internal constant T0 = 20834 * DAY + 3600;

    uint128 internal constant MAX_SINGLE = 500_000; // 0.5
    uint128 internal constant MAX_DAILY = 1_000_000; // 1.0
    uint32 internal constant MAX_OPS = 30; // pay() calls per hour, the arena value
    // Most wei one agent operation may reserve for gas, the arena value:
    // 350 000 gas at 2 gwei. The operations of _op() reserve 500 000 gas at 1 gwei.
    uint128 internal constant MAX_COST = 0.00055 ether;

    EntryPoint internal entryPoint;
    MockFiatToken internal token;
    AllowanceFactory internal factory;
    AllowanceAccount internal account;

    address internal owner;
    uint256 internal ownerPk;
    address internal agent;
    uint256 internal agentPk;
    address internal agentB;
    uint256 internal agentBPk;
    address internal stranger;
    uint256 internal strangerPk;

    address internal payeeA = makeAddr("payeeA");
    address internal payeeB = makeAddr("payeeB");
    address internal payeeC = makeAddr("payeeC");
    address internal notListed = makeAddr("notListed");
    address payable internal bundler = payable(makeAddr("bundler"));

    uint48 internal validUntil;

    function setUp() public virtual {
        vm.warp(T0);
        (owner, ownerPk) = makeAddrAndKey("owner");
        (agent, agentPk) = makeAddrAndKey("agent");
        (agentB, agentBPk) = makeAddrAndKey("agentB");
        (stranger, strangerPk) = makeAddrAndKey("stranger");

        entryPoint = new EntryPoint();
        token = new MockFiatToken();
        factory = new AllowanceFactory(IEntryPoint(address(entryPoint)), IERC20(address(token)));
        account = AllowanceAccount(payable(factory.createAccount(owner, 0)));

        token.mint(address(account), 10 * UNIT);
        vm.deal(address(this), 10 ether);
        account.addDeposit{value: 1 ether}();

        validUntil = uint48(T0 + 30 * DAY);
        _grant(agent, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil);
    }

    // ------------------------------------------------------------- helpers

    function _threeRecipients() internal view returns (address[] memory list) {
        list = new address[](3);
        list[0] = payeeA;
        list[1] = payeeB;
        list[2] = payeeC;
    }

    function _grant(address key, uint128 maxSingle, uint128 maxDaily, uint32 window, uint48 validAfter, uint48 until)
        internal
    {
        _grantOps(key, maxSingle, maxDaily, window, validAfter, until, MAX_OPS);
    }

    function _grantOps(
        address key,
        uint128 maxSingle,
        uint128 maxDaily,
        uint32 window,
        uint48 validAfter,
        uint48 until,
        uint32 maxOps
    ) internal {
        vm.prank(owner);
        account.grantKey(key, maxSingle, maxDaily, window, validAfter, until, maxOps, MAX_COST, _threeRecipients());
    }

    /// Second key with the usual limits and a gas cap of its own.
    function _grantCost(address key, uint128 maxCost) internal {
        vm.prank(owner);
        account.grantKey(key, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, MAX_OPS, maxCost, _threeRecipients());
    }

    /// Gas fields of an operation: the three limits and the two fees.
    function _setGas(
        PackedUserOperation memory op,
        uint256 verificationGas,
        uint256 callGas,
        uint256 preVerificationGas,
        uint256 maxFee,
        uint256 priorityFee
    ) internal pure {
        op.accountGasLimits = bytes32((verificationGas << 128) | callGas);
        op.preVerificationGas = preVerificationGas;
        op.gasFees = bytes32((priorityFee << 128) | maxFee);
    }

    function _payCall(address key, address to, uint256 amount) internal pure returns (bytes memory) {
        return abi.encodeCall(AllowanceAccount.pay, (key, to, amount, bytes32("inv-1")));
    }

    /// Unsigned operation on a nonce lane of its own, in the hour of the block,
    /// as the agent service will build it.
    function _op(bytes memory callData, uint128 lane) internal view returns (PackedUserOperation memory) {
        return _opInHour(callData, lane, uint64(vm.getBlockTimestamp() / 3600));
    }

    /// The same with any hour in the nonce: lane | hour | sequence.
    function _opInHour(bytes memory callData, uint128 lane, uint64 hour)
        internal
        view
        returns (PackedUserOperation memory op)
    {
        op.sender = address(account);
        op.nonce = entryPoint.getNonce(address(account), (uint192(lane) << 64) | hour);
        op.callData = callData;
        op.accountGasLimits = bytes32((uint256(250_000) << 128) | 200_000);
        op.preVerificationGas = 50_000;
        op.gasFees = bytes32((uint256(1 gwei) << 128) | 1 gwei);
    }

    function _sign(PackedUserOperation memory op, uint256 pk) internal view returns (PackedUserOperation memory) {
        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(entryPoint.getUserOpHash(op));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        op.signature = abi.encodePacked(r, s, v);
        return op;
    }

    function _signedOp(bytes memory callData, uint256 pk) internal view returns (PackedUserOperation memory) {
        return _sign(_op(callData, uint128(uint160(vm.addr(pk)))), pk);
    }

    /// Full trip through the real EntryPoint.
    function _handle(PackedUserOperation memory op) internal {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.prank(bundler, bundler);
        entryPoint.handleOps(ops, bundler);
    }

    function _expectFailedOp(string memory reason) internal {
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, uint256(0), reason));
    }

    function _expectAccountRevert(bytes memory inner) internal {
        vm.expectRevert(
            abi.encodeWithSelector(IEntryPoint.FailedOpWithRevert.selector, uint256(0), "AA23 reverted", inner)
        );
    }

    /// Agent payment through handleOps.
    function _pay(address to, uint256 amount) internal {
        _handle(_signedOp(_payCall(agent, to, amount), agentPk));
    }

    /// Validation only, called the way the EntryPoint calls it. A dry run:
    /// validation of an agent operation counts it, the count is rolled back.
    function _validate(PackedUserOperation memory op) internal returns (uint256 data) {
        bytes32 hash = entryPoint.getUserOpHash(op);
        uint256 snapshot = vm.snapshotState();
        vm.prank(address(entryPoint));
        data = account.validateUserOp(op, hash, 0);
        vm.revertToState(snapshot);
    }

    function _ops(address key) internal view returns (uint256) {
        return account.getSession(key).opsCount;
    }

    function _spent(address key) internal view returns (uint256) {
        return account.getSession(key).spentInWindow;
    }
}
