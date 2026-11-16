// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test, console} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";

/// Random actor for the invariant run. It owns the whole world of AllowanceBase
/// and keeps a model of its own: what the owner granted, who is on the list,
/// how much every key has moved in every window. The model never reads the
/// account storage, so a wrong counter in the contract cannot hide itself.
///
/// Every payment goes through handleOps of the real EntryPoint. Whether money
/// moved is measured by token balances, not by events. How many operations
/// landed, and so were paid for by the deposit, is measured by the
/// UserOperationEvent logs of the EntryPoint. How many pay() calls ran to the
/// end is measured by the Payment* events: a call that reverts leaves none.
contract AllowanceHandler is AllowanceBase {
    // Outcome of one payment attempt as the model predicts it.
    uint8 internal constant PAID = 0;
    uint8 internal constant WRONG_SIGNER = 1;
    uint8 internal constant KEY_NONE = 2;
    uint8 internal constant KEY_REVOKED = 3;
    uint8 internal constant AMOUNT_ZERO = 4;
    uint8 internal constant GAS_OVER_CAP = 5; // gas limits times maxFeePerGas above maxCostPerOp
    uint8 internal constant NOT_YET_VALID = 6;
    uint8 internal constant EXPIRED = 7;
    uint8 internal constant OPS_CAP = 8; // hour is full, validation reverts OpsCapReached
    uint8 internal constant NOT_LISTED = 9;
    uint8 internal constant OVER_SINGLE = 10;
    uint8 internal constant OVER_WINDOW = 11;
    uint8 internal constant TOKEN_PAUSED = 12;
    // A bundle that would take the key past its cap: validation of the first
    // operation too many reverts the whole handleOps, nobody pays.
    uint8 internal constant CAP_IN_BUNDLE = 13;
    // The nonce names an hour that is not the hour of the block, AA22.
    uint8 internal constant WRONG_HOUR = 14;
    // callGasLimit too small for pay(): the operation lands and is paid for,
    // pay() runs out of gas. Counted all the same.
    uint8 internal constant HUNGRY = 15;
    uint8 internal constant OUTCOMES = 16;

    // Gas fields of the operations of _op(): 650 000 gas at 1 gwei.
    uint256 internal constant BASE_LIMIT = 300_000;
    uint256 internal constant BASE_PRE_VERIFICATION = 50_000;
    uint256 internal constant BASE_COST = (2 * BASE_LIMIT + BASE_PRE_VERIFICATION) * 1 gwei;

    struct Policy {
        uint8 status;
        uint32 epoch;
        uint128 maxSingle;
        uint128 maxDaily;
        uint32 window;
        uint48 validAfter;
        uint48 validUntil;
        uint32 maxOps;
        uint128 maxCost;
    }

    uint256 public constant FUNDING = 1_000_000 * 1e6;

    address[3] internal keys;
    uint256[3] internal pks;
    address[6] internal pool;

    mapping(address key => Policy) internal policy;
    mapping(address key => mapping(uint32 epoch => mapping(address to => bool))) internal listed;
    mapping(address key => mapping(uint32 epoch => mapping(uint256 index => uint256))) internal spent;
    // Operations that landed, per calendar hour, counted from the logs of the EntryPoint.
    mapping(address key => mapping(uint32 epoch => mapping(uint256 hour => uint256))) internal ops;
    // Wei the deposit lost to the operations of a key, per calendar hour.
    mapping(address key => mapping(uint32 epoch => mapping(uint256 hour => uint256))) internal gasInHour;
    mapping(address to => bool) public everListed;
    address[] internal seen;
    mapping(address => bool) internal isSeen;

    uint256 public clock;
    uint256 public startBalance;
    uint256 public paidTotal;
    uint256 public gasTaken; // wei that agent operations took from the gas deposit

    // Gas fields of the next agent operation. payPricey moves them, everybody
    // else signs the base values.
    uint256 internal preVerificationNow = BASE_PRE_VERIFICATION;
    uint256 internal feeNow = 1 gwei;
    uint256 internal callGasNow = BASE_LIMIT; // payHungry starves it
    int256 internal hourShift; // payWrongHour moves the hour in the nonce
    uint256 internal depositMark; // deposit right before the attempt under way

    // Broken rules. All of them must stay zero.
    uint256 public overWindow; // a window took more than maxDaily
    uint256 public offList; // money went to an address outside the list
    uint256 public afterRevoke; // a revoked or never granted key paid
    uint256 public overOps; // an hour saw more operations of one key than maxOpsPerHour
    uint256 public overHourGas; // an hour took more than maxOpsPerHour * maxCostPerOp from the deposit for one key
    uint256 public fullHours; // times a key reached its cap, so the bound above was really tested
    // The hour of one key that came closest to its bound: loss, bound, and
    // the loss in hundredths of a percent of the bound.
    uint256 public worstHourGas;
    uint256 public worstHourBound;
    uint256 public worstHourShare;
    uint256 public overSingle; // one payment above maxSingle
    uint256 public overCost; // an operation took more than maxCostPerOp from the deposit, or a refused one took anything
    uint256 public outOfTime; // paid before validAfter or after validUntil
    uint256 public badSigner; // paid with a signature of somebody else
    uint256 public leaked; // the account balance moved by a wrong amount
    uint256 public adminBreach; // an agent key got through an owner only door
    uint256 public missed; // the model expected a payment, none came
    uint256 public modelDrift; // any other disagreement with the model

    mapping(uint8 outcome => uint256) public outcomes;
    mapping(bytes32 action => uint256) public calls;

    constructor() {
        setUp();
        keys = [agent, agentB, stranger];
        pks = [agentPk, agentBPk, strangerPk];
        pool = [payeeA, payeeB, payeeC, notListed, makeAddr("payeeD"), makeAddr("payeeE")];

        token.mint(address(account), FUNDING);
        startBalance = token.balanceOf(address(account));
        clock = block.timestamp;

        // Mirror of the grant made in AllowanceBase.setUp.
        policy[agent] = Policy(
            SessionPolicy.STATUS_ACTIVE, 1, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST
        );
        address[] memory first = _threeRecipients();
        for (uint256 i = 0; i < first.length; i++) {
            listed[agent][1][first[i]] = true;
            everListed[first[i]] = true;
        }
        for (uint256 i = 0; i < pool.length; i++) {
            _see(pool[i]);
        }
    }

    modifier step(bytes32 name) {
        vm.warp(clock);
        calls[name]++;
        if (account.getDeposit() < 0.2 ether) {
            vm.deal(address(this), 1 ether);
            account.addDeposit{value: 1 ether}();
        }
        _;
    }

    // ------------------------------------------------------------ payments

    /// Agent payment inside the single cap, mostly to a listed address.
    function pay(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("pay") {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, single));
    }

    /// Agent payment right on an edge: the single cap, one unit above it, what is
    /// left in the window, one unit above that, zero.
    function payAtEdge(uint256 keySeed, uint256 toSeed, uint256 mode) external step("payAtEdge") {
        uint256 k = keySeed % 3;
        (uint256 single,, uint256 left) = _room(keys[k]);
        uint256 amount;
        mode = mode % 9;
        if (mode < 2) amount = single;
        else if (mode < 4) amount = single + 1;
        else if (mode < 6) amount = left > single ? single : left;
        else if (mode < 8) amount = left + 1;
        _attempt(keys[k], pks[k], _target(keys[k], toSeed), amount);
    }

    /// Agent payment that is above the single cap about half of the time,
    /// now and then far above the window cap.
    function payBig(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("payBig") {
        uint256 k = keySeed % 3;
        (uint256 single, uint256 daily,) = _room(keys[k]);
        uint256 top = (amountSeed >> 200) % 4 == 0 ? 3 * daily : 2 * single;
        _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, top));
    }

    /// Several payments of one key in a row, so that a window fills up and the
    /// next payment runs into its cap.
    function payBurst(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("payBurst") {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        uint256 n = 2 + amountSeed % 5;
        for (uint256 i = 0; i < n; i++) {
            uint256 r = uint256(keccak256(abi.encode(amountSeed, i)));
            uint256 amount = r % 3 == 0 ? single : bound(r, 1, single);
            _attempt(keys[k], pks[k], _target(keys[k], uint256(keccak256(abi.encode(toSeed, i)))), amount);
        }
    }

    /// Agent payment whose gas fields sit right at the gas cap of the key, one
    /// gas unit above it, or anywhere. The fee recipient gets the whole
    /// preVerificationGas, so an operation at the cap really takes close to it.
    function payPricey(uint256 keySeed, uint256 toSeed, uint256 amountSeed, uint256 gasSeed)
        external
        step("payPricey")
    {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        uint256 cap = policy[keys[k]].maxCost == 0 ? MAX_COST : policy[keys[k]].maxCost;

        feeNow = (gasSeed >> 8) % 8 == 0 ? 0 : 1 gwei * (1 + (gasSeed >> 16) % 5);
        uint256 room = feeNow == 0 ? 0 : cap / feeNow; // gas units the cap leaves at this fee
        uint256 mode = gasSeed % 4;
        if (mode == 3 || room < 2 * BASE_LIMIT) {
            preVerificationNow = bound(gasSeed >> 32, 0, 2_000_000);
        } else if (mode == 2) {
            preVerificationNow = room - 2 * BASE_LIMIT + 1; // one gas unit too many
        } else {
            preVerificationNow = room - 2 * BASE_LIMIT; // the last one that fits
        }

        _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, single));
        preVerificationNow = BASE_PRE_VERIFICATION;
        feeNow = 1 gwei;
    }

    /// Several operations of one key in a single handleOps call, each on a
    /// lane of its own. The EntryPoint validates all of them before it executes
    /// the first, and validation counts as it goes: a bundle that fits the
    /// hour lands whole, a bundle that does not is refused whole and free.
    function payBundle(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("payBundle") {
        uint256 k = keySeed % 3;
        address key = keys[k];
        (uint256 single,,) = _room(key);
        address to = _target(key, toSeed);
        // A key that validation refuses anyway makes a plain attempt.
        if (_predict(key, key, to, 1) < NOT_LISTED) {
            _attempt(key, pks[k], to, bound(amountSeed, 1, single));
            return;
        }

        Policy memory p = policy[key];
        uint256 n = 2 + amountSeed % 4;
        // One time in three exactly one operation more than the hour has left.
        uint256 left = p.maxOps - ops[key][p.epoch][clock / 3600];
        if ((amountSeed >> 16) % 3 == 0 && left < 8) n = left + 1;
        bool fits = n <= left;
        PackedUserOperation[] memory bundle = new PackedUserOperation[](n);
        uint256 expectedPaid;
        for (uint256 i = 0; i < n; i++) {
            uint256 r = uint256(keccak256(abi.encode(amountSeed, i)));
            uint256 amount = r % 4 == 0 ? single + 1 : bound(r, 1, single);
            bundle[i] = _sign(_opNow(_payCall(key, to, amount), uint128(uint160(key)) + uint128(i)), pks[k]);
            if (!fits) continue;

            uint8 expected = _predictAfter(key, key, to, amount, expectedPaid, i);
            outcomes[expected]++;
            if (expected == PAID) expectedPaid += amount;
        }
        if (!fits) outcomes[CAP_IN_BUNDLE]++;
        _runBundle(key, to, bundle, fits, expectedPaid);
    }

    function _runBundle(address key, address to, PackedUserOperation[] memory bundle, bool fits, uint256 expectedPaid)
        internal
    {
        Policy memory p = policy[key];
        uint256 toBefore = token.balanceOf(to);
        uint256 accountBefore = token.balanceOf(address(account));
        depositMark = account.getDeposit();
        vm.recordLogs();
        vm.prank(bundler, bundler);
        try entryPoint.handleOps(bundle, bundler) {
            if (!fits) modelDrift++;
        } catch {
            if (fits) modelDrift++;
        }
        (uint256 ran, uint256 landed) = _countLogs(key);
        uint256 got = token.balanceOf(to) - toBefore;
        // Every operation that landed may take its cap, a refused bundle nothing.
        _bookGas(key, landed * uint256(p.maxCost));

        if (accountBefore - token.balanceOf(address(account)) != got) leaked++;
        if (landed != (fits ? bundle.length : 0) || ran != landed) modelDrift++;
        if (got < expectedPaid) missed++;
        if (got > expectedPaid) modelDrift++;
        _bookOps(key, landed);
        if (got == 0) return;

        paidTotal += got;
        if (!listed[key][p.epoch][to]) offList++;
        uint256 total = spent[key][p.epoch][clock / p.window] + got;
        spent[key][p.epoch][clock / p.window] = total;
        if (total > p.maxDaily) overWindow++;
    }

    /// Operations with a callGasLimit that pay() cannot live on, several in a
    /// row. They land, the deposit pays, pay() never gets to any counter of its
    /// own. This was the way around the cap while execution kept the count.
    function payHungry(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("payHungry") {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        uint256 n = 1 + amountSeed % 6;
        callGasNow = (amountSeed >> 8) % 2000;
        for (uint256 i = 0; i < n; i++) {
            _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, single));
        }
        callGasNow = BASE_LIMIT;
    }

    /// Operations priced right at the gas cap of the key, one after another,
    /// until the hour is full and a few more. This is the most a key can take
    /// from the deposit in an hour.
    function payDrain(uint256 keySeed, uint256 toSeed, uint256 amountSeed, uint256 gasSeed) external step("payDrain") {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        Policy memory p = policy[keys[k]];
        feeNow = 1 gwei * (1 + gasSeed % 5);
        uint256 room = uint256(p.maxCost) / feeNow;
        if (room >= 2 * BASE_LIMIT) preVerificationNow = room - 2 * BASE_LIMIT;
        else feeNow = 1 gwei;
        // Starved or not, the reserve is the same.
        if ((gasSeed >> 8) % 2 == 0 && room >= 2 * BASE_LIMIT) {
            callGasNow = 1000;
            preVerificationNow += BASE_LIMIT - 1000;
        }

        uint256 n = p.maxOps < 7 ? uint256(p.maxOps) + 2 : 8;
        for (uint256 i = 0; i < n; i++) {
            _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, single));
        }
        preVerificationNow = BASE_PRE_VERIFICATION;
        feeNow = 1 gwei;
        callGasNow = BASE_LIMIT;
    }

    /// An operation that names the hour before, the hour after, or any other
    /// hour but the present one. The EntryPoint has to refuse it by time.
    function payWrongHour(uint256 keySeed, uint256 toSeed, uint256 amountSeed, uint256 hourSeed)
        external
        step("payWrongHour")
    {
        uint256 k = keySeed % 3;
        (uint256 single,,) = _room(keys[k]);
        uint256 mode = hourSeed % 5;
        if (mode == 0) hourShift = -1;
        else if (mode == 1) hourShift = 1;
        else if (mode == 2) hourShift = -int256(bound(hourSeed >> 8, 2, 1000));
        else if (mode == 3) hourShift = int256(bound(hourSeed >> 8, 2, 1000));
        else hourShift = int256(bound(hourSeed >> 8, 1001, 10_000_000));
        _attempt(keys[k], pks[k], _target(keys[k], toSeed), bound(amountSeed, 1, single));
        hourShift = 0;
    }

    /// Agent payment to an arbitrary address with an arbitrary amount.
    function payForeign(uint256 keySeed, address to, uint256 amount) external step("payForeign") {
        if (to == address(account)) to = notListed;
        _see(to);
        uint256 k = keySeed % 3;
        _attempt(keys[k], pks[k], to, bound(amount, 1, type(uint256).max));
    }

    /// pay() for one key signed by another key or by the owner.
    function payWrongSigner(uint256 keySeed, uint256 signerSeed, uint256 toSeed, uint256 amountSeed)
        external
        step("payWrongSigner")
    {
        uint256 k = keySeed % 3;
        uint256 s = signerSeed % 3;
        uint256 pk = s == k ? ownerPk : pks[s];
        _attempt(keys[k], pk, pool[toSeed % pool.length], bound(amountSeed, 1, MAX_SINGLE));
    }

    /// A payment while the token is paused must neither pay nor burn the limit.
    function payTokenPaused(uint256 keySeed, uint256 toSeed, uint256 amountSeed) external step("payTokenPaused") {
        uint256 k = keySeed % 3;
        Policy memory p = policy[keys[k]];
        uint256 single = p.maxSingle == 0 ? MAX_SINGLE : p.maxSingle;
        token.pause();
        _attempt(keys[k], pks[k], pool[toSeed % pool.length], bound(amountSeed, 1, single));
        token.unpause();
    }

    /// An agent key knocks on the doors that belong to the owner.
    function agentTriesAdmin(uint256 keySeed, uint256 toSeed, uint256 amountSeed, uint256 mode)
        external
        step("agentTriesAdmin")
    {
        uint256 k = keySeed % 3;
        address key = keys[k];
        address to = pool[toSeed % pool.length];
        uint256 amount = bound(amountSeed, 1, MAX_DAILY);
        bytes memory drain = abi.encodeCall(IERC20.transfer, (to, amount));
        uint256 before = token.balanceOf(address(account));
        bool ok;

        mode = mode % 5;
        if (mode == 0) {
            // execute() in a user operation signed by the agent.
            ok = _send(_signedOp(abi.encodeCall(AllowanceAccount.execute, (address(token), 0, drain)), pks[k]));
        } else if (mode == 1) {
            vm.prank(key);
            try account.execute(address(token), 0, drain) {
                ok = true;
            } catch {}
        } else if (mode == 2) {
            vm.prank(key);
            try account.addRecipient(key, to) {
                ok = true;
            } catch {}
        } else if (mode == 3) {
            vm.prank(key);
            try account.pay(key, to, amount, bytes32("direct")) {
                ok = true;
            } catch {}
        } else {
            vm.prank(key);
            try account.transferOwnership(key) {
                ok = true;
            } catch {}
        }

        if (ok || token.balanceOf(address(account)) != before || account.owner() != owner) adminBreach++;
    }

    // ---------------------------------------------------------------- time

    function warp(uint256 keySeed, uint256 seed, uint256 mode) external step("warp") {
        Policy memory p = policy[keys[keySeed % 3]];
        uint256 target = clock;
        mode = mode % 12;
        if (mode < 5) {
            target = clock + bound(seed, 1, 15 minutes);
        } else if (mode < 7) {
            target = clock + bound(seed, 1, 6 hours);
        } else if (p.window == 0) {
            target = clock + 1;
        } else if (mode == 7) {
            target = (clock / p.window + 1) * p.window - 1; // last second of the window
        } else if (mode == 8) {
            target = (clock / p.window + 1) * p.window; // first second of the next one
        } else if (mode == 9) {
            target = p.validUntil; // last second the key is valid
        } else if (mode == 10) {
            target = uint256(p.validUntil) + 1;
        } else {
            target = p.validAfter;
        }
        if (target > clock) clock = target;
        vm.warp(clock);
    }

    // --------------------------------------------------------------- owner

    function revoke(uint256 keySeed) external step("revoke") {
        address key = keys[keySeed % 3];
        bool expected = policy[key].status == SessionPolicy.STATUS_ACTIVE;
        vm.prank(owner);
        try account.revokeKey(key) {
            if (!expected) modelDrift++;
            policy[key].status = SessionPolicy.STATUS_REVOKED;
        } catch {
            if (expected) modelDrift++;
        }
    }

    /// Grant with random limits, mostly to a key that is not active. A grant
    /// to a key that is still active has to be refused.
    function grant(
        uint256 keySeed,
        uint256 singleSeed,
        uint256 dailySeed,
        uint256 windowSeed,
        uint256 timeSeed,
        uint256 mask
    ) external step("grant") {
        uint256 k = keySeed % 3;
        if ((keySeed >> 8) % 4 != 0) {
            for (uint256 i = 0; i < 3; i++) {
                if (policy[keys[(k + i) % 3]].status != SessionPolicy.STATUS_ACTIVE) {
                    k = (k + i) % 3;
                    break;
                }
            }
        }
        _grantRandom(keys[k], singleSeed, dailySeed, windowSeed, timeSeed, mask);
    }

    /// Revoke and grant again in one go, mostly for a key that has expired.
    /// The new grant starts with an empty window and a clean list.
    function regrant(
        uint256 keySeed,
        uint256 singleSeed,
        uint256 dailySeed,
        uint256 windowSeed,
        uint256 timeSeed,
        uint256 mask
    ) external step("regrant") {
        uint256 k = keySeed % 3;
        if ((keySeed >> 8) % 4 != 0) {
            for (uint256 i = 0; i < 3; i++) {
                Policy memory q = policy[keys[(k + i) % 3]];
                if (q.status == SessionPolicy.STATUS_ACTIVE && clock > q.validUntil) {
                    k = (k + i) % 3;
                    break;
                }
            }
        }
        address key = keys[k];
        if (policy[key].status == SessionPolicy.STATUS_ACTIVE) {
            vm.prank(owner);
            account.revokeKey(key);
            policy[key].status = SessionPolicy.STATUS_REVOKED;
        }
        _grantRandom(key, singleSeed, dailySeed, windowSeed, timeSeed, mask);
    }

    function _grantRandom(
        address key,
        uint256 singleSeed,
        uint256 dailySeed,
        uint256 windowSeed,
        uint256 timeSeed,
        uint256 mask
    ) internal {
        Policy memory p;
        p.maxSingle = uint128(bound(singleSeed, 1, 2 * UNIT));
        p.maxDaily = uint128(bound(dailySeed, p.maxSingle, uint256(p.maxSingle) * 4));
        uint256 w = windowSeed % 5;
        if (w == 0) p.window = 3600;
        else if (w == 1) p.window = 3601;
        else if (w == 2) p.window = 7200;
        else if (w == 3) p.window = uint32(DAY);
        else p.window = uint32(bound(windowSeed, 3600, 3 * DAY));
        p.validAfter = timeSeed % 5 == 0 ? uint48(clock + bound(timeSeed, 1, 2 hours)) : 0;
        uint256 from = p.validAfter > clock ? p.validAfter : clock;
        p.validUntil = uint48(from + bound(timeSeed, 1, 5 * DAY));

        // A small cap half of the time, so that hours do fill up.
        uint256 o = (mask >> 16) % 6;
        if (o < 3) p.maxOps = uint32(1 + (mask >> 24) % 6);
        else if (o == 3) p.maxOps = 12;
        else if (o == 4) p.maxOps = MAX_OPS;
        else p.maxOps = type(uint32).max;

        p.maxCost = _pickCost(mask >> 40);

        address[] memory list = _subset(mask);
        bool expected = policy[key].status != SessionPolicy.STATUS_ACTIVE;

        vm.prank(owner);
        try account.grantKey(
            key, p.maxSingle, p.maxDaily, p.window, p.validAfter, p.validUntil, p.maxOps, p.maxCost, list
        ) {
            if (!expected) {
                modelDrift++;
            }
            p.status = SessionPolicy.STATUS_ACTIVE;
            p.epoch = policy[key].epoch + 1;
            policy[key] = p;
            for (uint256 i = 0; i < list.length; i++) {
                listed[key][p.epoch][list[i]] = true;
                everListed[list[i]] = true;
            }
        } catch {
            if (expected) modelDrift++;
        }
    }

    /// Gas cap of a new grant. One grant in eight cannot afford even a base
    /// operation, one sits exactly on its price.
    function _pickCost(uint256 seed) internal pure returns (uint128) {
        uint256 c = seed % 8;
        if (c == 0) return uint128(bound(seed >> 8, 1, BASE_COST - 1));
        if (c == 1) return uint128(BASE_COST);
        if (c < 4) return MAX_COST;
        if (c < 6) return 2 * MAX_COST;
        return 0.01 ether;
    }

    function addRecipient(uint256 keySeed, uint256 toSeed) external step("addRecipient") {
        address key = keys[keySeed % 3];
        address to = pool[toSeed % pool.length];
        bool expected = policy[key].status == SessionPolicy.STATUS_ACTIVE;
        vm.prank(owner);
        try account.addRecipient(key, to) {
            if (!expected) modelDrift++;
            listed[key][policy[key].epoch][to] = true;
            everListed[to] = true;
        } catch {
            if (expected) modelDrift++;
        }
    }

    function removeRecipient(uint256 keySeed, uint256 toSeed) external step("removeRecipient") {
        address key = keys[keySeed % 3];
        address to = pool[toSeed % pool.length];
        bool expected = policy[key].status == SessionPolicy.STATUS_ACTIVE;
        vm.prank(owner);
        try account.removeRecipient(key, to) {
            if (!expected) modelDrift++;
            listed[key][policy[key].epoch][to] = false;
        } catch {
            if (expected) modelDrift++;
        }
    }

    // ------------------------------------------------------------ internal

    function _send(PackedUserOperation memory op) internal returns (bool ok) {
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.prank(bundler, bundler);
        try entryPoint.handleOps(ops, bundler) {
            ok = true;
        } catch {}
    }

    function _predict(address key, address signer, address to, uint256 amount) internal view returns (uint8) {
        return _predictAfter(key, signer, to, amount, 0, 0);
    }

    /// Prediction for an operation that comes after `paidBefore` token units and
    /// `ranBefore` operations of the same key earlier in the same bundle.
    function _predictAfter(
        address key,
        address signer,
        address to,
        uint256 amount,
        uint256 paidBefore,
        uint256 ranBefore
    ) internal view returns (uint8) {
        Policy memory p = policy[key];
        if (signer != key) return WRONG_SIGNER;
        if (p.status == SessionPolicy.STATUS_NONE) return KEY_NONE;
        if (p.status == SessionPolicy.STATUS_REVOKED) return KEY_REVOKED;
        if (amount == 0) return AMOUNT_ZERO;
        if ((BASE_LIMIT + callGasNow + preVerificationNow) * feeNow > p.maxCost) return GAS_OVER_CAP;
        if (hourShift == 0 && ops[key][p.epoch][clock / 3600] + ranBefore >= p.maxOps) return OPS_CAP;
        if (clock < p.validAfter) return NOT_YET_VALID;
        if (clock > p.validUntil) return EXPIRED;
        if (!listed[key][p.epoch][to]) return NOT_LISTED;
        if (amount > p.maxSingle) return OVER_SINGLE;
        if (spent[key][p.epoch][clock / p.window] + paidBefore + amount > p.maxDaily) return OVER_WINDOW;
        if (token.paused()) return TOKEN_PAUSED;
        return PAID;
    }

    function _attempt(address key, uint256 signerPk, address to, uint256 amount) internal {
        address signer = vm.addr(signerPk);
        uint8 expected = _predict(key, signer, to, amount);
        // Refusals of validation revert handleOps, refusals of execution do not.
        bool passes = expected == PAID || expected >= NOT_LISTED;
        if (passes && hourShift != 0) {
            expected = WRONG_HOUR;
            passes = false;
        } else if (passes && callGasNow < 2000) {
            expected = HUNGRY;
        }
        outcomes[expected]++;

        uint256 got = _sendCounted(key, signerPk, to, amount, passes, expected == HUNGRY);

        if (got == 0) {
            if (expected == PAID) missed++;
            return;
        }

        Policy memory p = policy[key];
        paidTotal += got;
        if (got != amount) leaked++;
        if (signer != key) badSigner++;
        if (p.status != SessionPolicy.STATUS_ACTIVE) afterRevoke++;
        if (!listed[key][p.epoch][to]) offList++;
        if (got > p.maxSingle) overSingle++;
        if (clock < p.validAfter || clock > p.validUntil) outOfTime++;
        if (p.window != 0) {
            uint256 total = spent[key][p.epoch][clock / p.window] + got;
            spent[key][p.epoch][clock / p.window] = total;
            if (total > p.maxDaily) overWindow++;
        }
        if (expected != PAID) modelDrift++;
    }

    /// One operation through handleOps. Compares what happened with what the
    /// model expects: `passes` validation or not, `starved` of call gas or not.
    /// Returns the token units that reached `to`.
    function _sendCounted(address key, uint256 signerPk, address to, uint256 amount, bool passes, bool starved)
        internal
        returns (uint256 got)
    {
        uint256 toBefore = token.balanceOf(to);
        uint256 accountBefore = token.balanceOf(address(account));
        depositMark = account.getDeposit();
        vm.recordLogs();
        bool ok = _send(_sign(_opNow(_payCall(key, to, amount), uint128(uint160(vm.addr(signerPk)))), signerPk));
        (uint256 ran, uint256 landed) = _countLogs(key);
        got = token.balanceOf(to) - toBefore;
        _bookGas(key, ok ? policy[key].maxCost : 0);

        if (accountBefore - token.balanceOf(address(account)) != got) leaked++;
        if (ok != passes) modelDrift++;
        if (landed != (ok ? 1 : 0)) modelDrift++;
        // An operation that landed ran pay() to the end exactly once, unless it was starved.
        if (ran != (ok && !starved ? 1 : 0)) modelDrift++;
        _bookOps(key, landed);
    }

    /// Operation of the base setup with the gas fields of the moment.
    function _opNow(bytes memory callData, uint128 lane) internal view returns (PackedUserOperation memory op) {
        op = _opInHour(callData, lane, uint64(uint256(int256(clock / 3600) + hourShift)));
        _setGas(op, BASE_LIMIT, callGasNow, preVerificationNow, feeNow, feeNow);
    }

    /// What the deposit lost since `depositMark` against the most it may lose
    /// on this attempt, and what the key has cost in this hour against
    /// maxOpsPerHour * maxCostPerOp. Both are read from the EntryPoint.
    function _bookGas(address key, uint256 allowed) internal {
        Policy memory p = policy[key];
        uint256 taken = depositMark - account.getDeposit();
        gasTaken += taken;
        if (taken > allowed) overCost++;
        if (taken == 0) return;

        uint256 total = gasInHour[key][p.epoch][clock / 3600] + taken;
        gasInHour[key][p.epoch][clock / 3600] = total;
        uint256 hourBound = uint256(p.maxOps) * p.maxCost;
        if (total > hourBound) overHourGas++;
        // The share is not computed for a cap that is as good as none.
        if (p.maxOps <= MAX_OPS && hourBound != 0 && total * 10_000 / hourBound >= worstHourShare) {
            worstHourShare = total * 10_000 / hourBound;
            worstHourGas = total;
            worstHourBound = hourBound;
        }
    }

    /// Logs recorded since vm.recordLogs(). `ran`: payment events of `key`,
    /// every pay() that does not revert leaves exactly one of the three.
    /// `landed`: UserOperationEvent of the EntryPoint for the account, one per
    /// operation that passed validation and was charged.
    function _countLogs(address key) internal returns (uint256 ran, uint256 landed) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length < 2) continue;
            bytes32 t = logs[i].topics[0];
            if (logs[i].emitter == address(entryPoint)) {
                if (
                    t == IEntryPoint.UserOperationEvent.selector
                        && logs[i].topics[2] == bytes32(uint256(uint160(address(account))))
                ) landed++;
                continue;
            }
            if (logs[i].emitter != address(account)) continue;
            if (
                t != AllowanceAccount.PaymentMade.selector && t != AllowanceAccount.PaymentDenied.selector
                    && t != AllowanceAccount.PaymentFailed.selector
            ) continue;
            if (logs[i].topics[1] == bytes32(uint256(uint160(key)))) ran++;
        }
    }

    function _bookOps(address key, uint256 landed) internal {
        if (landed == 0) return;
        Policy memory p = policy[key];
        uint256 total = ops[key][p.epoch][clock / 3600] + landed;
        ops[key][p.epoch][clock / 3600] = total;
        if (total > p.maxOps) overOps++;
        if (total == p.maxOps) fullHours++;
    }

    /// Caps of the key and what the model says is left in its current window.
    function _room(address key) internal view returns (uint256 single, uint256 daily, uint256 left) {
        Policy memory p = policy[key];
        single = p.maxSingle == 0 ? MAX_SINGLE : p.maxSingle;
        daily = p.maxDaily == 0 ? MAX_DAILY : p.maxDaily;
        uint256 used = p.window == 0 ? 0 : spent[key][p.epoch][clock / p.window];
        left = used >= daily ? 0 : daily - used;
    }

    /// Three times out of four a listed address, if the key has one.
    function _target(address key, uint256 seed) internal view returns (address) {
        uint256 start = seed % pool.length;
        if ((seed >> 8) % 4 == 0) return pool[start];
        uint32 epoch = policy[key].epoch;
        for (uint256 i = 0; i < pool.length; i++) {
            address to = pool[(start + i) % pool.length];
            if (listed[key][epoch][to]) return to;
        }
        return pool[start];
    }

    function _subset(uint256 mask) internal view returns (address[] memory list) {
        uint256 n;
        for (uint256 i = 0; i < pool.length; i++) {
            if ((mask >> i) & 1 == 1) n++;
        }
        if (n == 0) {
            list = new address[](1);
            list[0] = pool[mask % pool.length];
            return list;
        }
        list = new address[](n);
        uint256 j;
        for (uint256 i = 0; i < pool.length; i++) {
            if ((mask >> i) & 1 == 1) list[j++] = pool[i];
        }
    }

    function _see(address a) internal {
        if (isSeen[a]) return;
        isSeen[a] = true;
        seen.push(a);
    }

    // --------------------------------------------------------------- views

    function keyAt(uint256 i) external view returns (address) {
        return keys[i];
    }

    function policyOf(address key) external view returns (Policy memory) {
        return policy[key];
    }

    function spentNow(address key) external view returns (uint256) {
        Policy memory p = policy[key];
        return p.window == 0 ? 0 : spent[key][p.epoch][clock / p.window];
    }

    function opsNow(address key) external view returns (uint256) {
        return ops[key][policy[key].epoch][clock / 3600];
    }

    function gasNow(address key) external view returns (uint256) {
        return gasInHour[key][policy[key].epoch][clock / 3600];
    }

    function isListed(address key, address to) external view returns (bool) {
        return listed[key][policy[key].epoch][to];
    }

    function poolAt(uint256 i) external view returns (address) {
        return pool[i];
    }

    function seenCount() external view returns (uint256) {
        return seen.length;
    }

    function seenAt(uint256 i) external view returns (address) {
        return seen[i];
    }

    function world() external view returns (AllowanceAccount, IERC20) {
        return (account, IERC20(address(token)));
    }
}

/// T46. Random sequences of payments, time jumps, revokes, fresh grants and
/// list edits. One campaign of runs x depth = 12 800 handler calls, all eight
/// invariants are checked after every call. See [invariant] in foundry.toml.
contract InvariantTest is Test {
    AllowanceHandler internal handler;
    AllowanceAccount internal account;
    IERC20 internal token;

    function setUp() public {
        handler = new AllowanceHandler();
        (account, token) = handler.world();

        bytes4[] memory selectors = new bytes4[](19);
        selectors[0] = AllowanceHandler.pay.selector;
        selectors[1] = AllowanceHandler.payAtEdge.selector;
        selectors[2] = AllowanceHandler.payBig.selector;
        selectors[3] = AllowanceHandler.payForeign.selector;
        selectors[4] = AllowanceHandler.payWrongSigner.selector;
        selectors[5] = AllowanceHandler.payTokenPaused.selector;
        selectors[6] = AllowanceHandler.agentTriesAdmin.selector;
        selectors[7] = AllowanceHandler.warp.selector;
        selectors[8] = AllowanceHandler.revoke.selector;
        selectors[9] = AllowanceHandler.grant.selector;
        selectors[10] = AllowanceHandler.addRecipient.selector;
        selectors[11] = AllowanceHandler.removeRecipient.selector;
        selectors[12] = AllowanceHandler.regrant.selector;
        selectors[13] = AllowanceHandler.payBurst.selector;
        selectors[14] = AllowanceHandler.payBundle.selector;
        selectors[15] = AllowanceHandler.payPricey.selector;
        selectors[16] = AllowanceHandler.payHungry.selector;
        selectors[17] = AllowanceHandler.payWrongHour.selector;
        selectors[18] = AllowanceHandler.payDrain.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// (1) No window of any key ever took more than maxDaily.
    function invariant_SpentNeverExceedsWindowLimit() public view {
        assertEq(handler.overWindow(), 0, "a window took more than maxDaily");
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            AllowanceHandler.Policy memory p = handler.policyOf(key);
            SessionPolicy.Session memory s = account.getSession(key);
            assertLe(s.spentInWindow, s.maxDaily, "stored spend above maxDaily");
            assertLe(handler.spentNow(key), p.maxDaily, "model spend above maxDaily");
            // The counter of the contract equals the money that really moved.
            if (p.status == SessionPolicy.STATUS_ACTIVE) {
                assertEq(account.remainingInWindow(key), p.maxDaily - handler.spentNow(key), "counter drifted");
            } else {
                assertEq(account.remainingInWindow(key), 0, "inactive key has a budget");
            }
        }
    }

    /// (2) Agent money lands only on listed addresses, and nothing leaves any other way.
    function invariant_OnlyListedRecipientsPaid() public view {
        assertEq(handler.offList(), 0, "paid outside the list");
        assertEq(handler.badSigner(), 0, "paid with a foreign signature");
        assertEq(handler.leaked(), 0, "balance moved by a wrong amount");
        assertEq(handler.adminBreach(), 0, "agent key used an owner door");
        assertEq(token.balanceOf(address(account)) + handler.paidTotal(), handler.startBalance(), "money leaked");

        uint256 n = handler.seenCount();
        uint256 received;
        for (uint256 i = 0; i < n; i++) {
            address a = handler.seenAt(i);
            uint256 balance = token.balanceOf(a);
            if (!handler.everListed(a)) assertEq(balance, 0, "never listed address holds money");
            received += balance;
        }
        assertEq(received, handler.paidTotal(), "paid money is not where the list says");
    }

    /// (3) A revoked key never pays again until the owner grants it anew.
    function invariant_NoPaymentAfterRevoke() public view {
        assertEq(handler.afterRevoke(), 0, "revoked key paid");
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            AllowanceHandler.Policy memory p = handler.policyOf(key);
            SessionPolicy.Session memory s = account.getSession(key);
            assertEq(s.status, p.status, "status drifted");
            assertEq(s.epoch, p.epoch, "epoch drifted");
            if (p.status != SessionPolicy.STATUS_ACTIVE) {
                assertEq(account.check(key, handler.poolAt(0), 1), SessionPolicy.KEY_NOT_ACTIVE);
            }
        }
    }

    /// (5) In any calendar hour at most maxOpsPerHour operations of a key land,
    /// whatever the outcome: bundles, starved calls and refusals included.
    /// Counted per grant: a new grant by the owner starts a new count.
    function invariant_OpsPerHourWithinCap() public view {
        assertEq(handler.overOps(), 0, "an hour took more operations than maxOpsPerHour");
        uint256 clock = handler.clock();
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            AllowanceHandler.Policy memory p = handler.policyOf(key);
            SessionPolicy.Session memory s = account.getSession(key);
            assertEq(s.maxOpsPerHour, p.maxOps, "cap drifted");
            assertLe(s.opsCount, s.maxOpsPerHour, "stored count above the cap");
            assertLe(handler.opsNow(key), p.maxOps, "model count above the cap");
            if (p.status == SessionPolicy.STATUS_NONE) continue;
            // The counter of the contract equals the operations seen in the logs.
            uint256 stored = s.opsHourIndex == clock / 3600 ? s.opsCount : 0;
            assertEq(stored, handler.opsNow(key), "ops counter drifted");
            if (
                p.status == SessionPolicy.STATUS_ACTIVE && clock >= p.validAfter && clock <= p.validUntil
                    && handler.opsNow(key) >= p.maxOps
            ) {
                assertEq(account.check(key, handler.poolAt(0), 1), SessionPolicy.OPS_CAP, "check() misses the cap");
            }
        }
    }

    /// (6) No operation of an agent key takes more than its maxCostPerOp from
    /// the gas deposit, whatever gas fields the key signs, and an operation
    /// that validation refuses takes nothing.
    function invariant_GasChargeWithinCap() public view {
        assertEq(handler.overCost(), 0, "an operation took more gas money than maxCostPerOp");
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            assertEq(account.getSession(key).maxCostPerOp, handler.policyOf(key).maxCost, "gas cap drifted");
        }
    }

    /// (7) In any calendar hour the gas deposit loses at most
    /// maxOpsPerHour * maxCostPerOp to the operations of one key, by any route:
    /// single operations, bundles, starved calls, wrong hours, refusals.
    /// Measured on the deposit in the EntryPoint. Per grant, as (5).
    function invariant_DepositLossPerHourWithinCap() public view {
        assertEq(handler.overHourGas(), 0, "deposit lost more than maxOpsPerHour * maxCostPerOp in an hour");
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            AllowanceHandler.Policy memory p = handler.policyOf(key);
            assertLe(handler.gasNow(key), uint256(p.maxOps) * p.maxCost, "this hour is above its bound");
        }
        assertLe(handler.worstHourShare(), 10_000, "an hour above its bound");
    }

    /// (4) No single payment above maxSingle.
    function invariant_SinglePaymentWithinCap() public view {
        assertEq(handler.overSingle(), 0, "payment above maxSingle");
    }

    /// The contract and the model agree on every attempt: nothing paid that the
    /// rules forbid, nothing refused that the rules allow, time bounds included.
    function invariant_ContractMatchesModel() public view {
        assertEq(handler.outOfTime(), 0, "paid outside validAfter..validUntil");
        assertEq(handler.missed(), 0, "a rightful payment was refused");
        assertEq(handler.modelDrift(), 0, "contract and model disagree");
        for (uint256 i = 0; i < 3; i++) {
            address key = handler.keyAt(i);
            for (uint256 j = 0; j < 6; j++) {
                address to = handler.poolAt(j);
                assertEq(account.isRecipient(key, to), handler.isListed(key, to), "list drifted");
            }
        }
    }

    /// Guard against an empty run: a fixed pseudo random walk of 1500 calls has
    /// to reach every outcome, otherwise the invariants above prove nothing.
    function test_HandlerReachesEveryOutcome() public {
        // The third key has no grant yet. The walk may grant it on its first step.
        handler.pay(2, 0, 1);

        uint256 seed = uint256(keccak256("allowance invariant walk"));
        for (uint256 i = 0; i < 1500; i++) {
            uint256 a = uint256(keccak256(abi.encode(seed, i, "a")));
            uint256 b = uint256(keccak256(abi.encode(seed, i, "b")));
            uint256 c = uint256(keccak256(abi.encode(seed, i, "c")));
            uint256 d = uint256(keccak256(abi.encode(seed, i, "d")));
            uint256 pick = uint256(keccak256(abi.encode(seed, i))) % 19;
            if (pick == 0) handler.pay(a, b, c);
            else if (pick == 1) handler.payAtEdge(a, b, c);
            else if (pick == 2) handler.payBig(a, b, c);
            else if (pick == 3) handler.payForeign(a, address(uint160(b)), c);
            else if (pick == 4) handler.payWrongSigner(a, b, c, d);
            else if (pick == 5) handler.payTokenPaused(a, b, c);
            else if (pick == 6) handler.agentTriesAdmin(a, b, c, d);
            else if (pick == 7) handler.warp(a, b, c);
            else if (pick == 8) handler.revoke(a);
            else if (pick == 9) handler.grant(a, b, c, d, a >> 128, b >> 128);
            else if (pick == 10) handler.addRecipient(a, b);
            else if (pick == 11) handler.removeRecipient(a, b);
            else if (pick == 12) handler.regrant(a, b, c, d, a >> 128, b >> 128);
            else if (pick == 13) handler.payBurst(a, b, c);
            else if (pick == 14) handler.payBundle(a, b, c);
            else if (pick == 15) handler.payPricey(a, b, c, d);
            else if (pick == 16) handler.payHungry(a, b, c);
            else if (pick == 17) handler.payWrongHour(a, b, c, d);
            else handler.payDrain(a, b, c, d);
        }

        string[16] memory names = [
            "paid",
            "wrong signer",
            "key never granted",
            "key revoked",
            "amount zero",
            "gas above maxCostPerOp",
            "not yet valid",
            "expired",
            "hour is full, OpsCapReached",
            "recipient not listed",
            "above maxSingle",
            "above the window cap",
            "token paused",
            "bundle past the cap, refused whole",
            "wrong hour in the nonce, AA22",
            "starved call, landed and counted"
        ];
        for (uint8 k = 0; k < names.length; k++) {
            console.log(names[k], handler.outcomes(k));
        }
        console.log("paid total, token units", handler.paidTotal());
        console.log("gas deposit taken by agent operations, wei", handler.gasTaken());
        console.log("times a key reached its hourly cap", handler.fullHours());
        console.log("hour closest to its bound, wei", handler.worstHourGas(), "of", handler.worstHourBound());
        console.log("the same in hundredths of a percent", handler.worstHourShare());
        assertGt(handler.worstHourShare(), 5000, "no hour came close to its bound");
        assertGt(handler.gasTaken(), 0);
        assertGt(handler.fullHours(), 0, "no key ever reached its cap");
        for (uint8 k = 0; k < names.length; k++) {
            assertGt(handler.outcomes(k), 0, names[k]);
        }

        invariant_SpentNeverExceedsWindowLimit();
        invariant_OnlyListedRecipientsPaid();
        invariant_NoPaymentAfterRevoke();
        invariant_SinglePaymentWithinCap();
        invariant_OpsPerHourWithinCap();
        invariant_GasChargeWithinCap();
        invariant_DepositLossPerHourWithinCap();
        invariant_ContractMatchesModel();
    }
}
