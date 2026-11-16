// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {BaseAccount} from "account-abstraction/core/BaseAccount.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "account-abstraction/interfaces/PackedUserOperation.sol";
import {SIG_VALIDATION_FAILED, _packValidationData} from "account-abstraction/core/Helpers.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SessionPolicy} from "./SessionPolicy.sol";

/// @title AllowanceAccount
/// @notice ERC-4337 v0.7 account with spending limits for agent keys.
/// The owner EOA can do anything. An agent key can call only pay(), which
/// makes one token transfer inside the limits the owner granted.
/// No proxy, no delegatecall, no upgrade.
contract AllowanceAccount is BaseAccount {
    using SessionPolicy for SessionPolicy.Session;

    IEntryPoint private immutable _entryPoint;
    IERC20 private immutable _token;
    address private _owner;

    mapping(address key => SessionPolicy.Session) private _sessions;
    // The allow list is keyed by epoch, so a new grant starts from a clean list.
    mapping(address key => mapping(uint32 epoch => mapping(address to => bool))) private _allowed;
    mapping(address key => address[]) private _recipients;

    // pay(address,address,uint256,bytes32): selector plus four words.
    uint256 private constant PAY_CALLDATA_LENGTH = 4 + 4 * 32;

    event KeyGranted(
        address indexed key,
        uint128 maxSingle,
        uint128 maxDaily,
        uint32 window,
        uint48 validAfter,
        uint48 validUntil,
        address[] recipients,
        uint32 epoch,
        uint32 maxOpsPerHour,
        uint128 maxCostPerOp
    );
    event KeyRevoked(address indexed key, uint32 epoch);
    event RecipientAdded(address indexed key, address indexed to);
    event RecipientRemoved(address indexed key, address indexed to);
    event PaymentMade(
        address indexed key,
        address indexed to,
        uint256 amount,
        bytes32 indexed ref,
        uint256 spentInWindow,
        uint64 windowIndex
    );
    event PaymentDenied(address indexed key, address indexed to, uint256 amount, bytes32 indexed ref, uint8 code);
    event PaymentFailed(address indexed key, address indexed to, uint256 amount, bytes32 indexed ref, bytes reason);
    event OwnershipTransferred(address indexed previous, address indexed current);

    error NotOwner();
    error NotEntryPoint();
    error SelectorNotAllowed(bytes4 selector);
    error KeyUnknown(address key);
    error KeyIsRevoked(address key);
    error KeyMismatch(address inCallData, address signer);
    error AmountZero();
    error OpsCapReached(address key);
    error NonceHourOutOfRange(uint64 hour);
    error GasCostAboveCap(uint256 gas, uint256 maxFeePerGas, uint256 maxCostPerOp);
    error PaymasterNotAllowed();
    error InvalidPolicy(string why);
    error ZeroAddress();

    modifier onlyOwner() {
        if (msg.sender != _owner) revert NotOwner();
        _;
    }

    constructor(IEntryPoint entryPoint_, IERC20 token_, address owner_) {
        if (address(entryPoint_) == address(0) || address(token_) == address(0) || owner_ == address(0)) {
            revert ZeroAddress();
        }
        _entryPoint = entryPoint_;
        _token = token_;
        _owner = owner_;
        emit OwnershipTransferred(address(0), owner_);
    }

    receive() external payable {}

    // ---------------------------------------------------------------- views

    function entryPoint() public view override returns (IEntryPoint) {
        return _entryPoint;
    }

    function token() external view returns (IERC20) {
        return _token;
    }

    function owner() external view returns (address) {
        return _owner;
    }

    function getSession(address key) external view returns (SessionPolicy.Session memory) {
        return _sessions[key];
    }

    function recipientsOf(address key) external view returns (address[] memory) {
        return _recipients[key];
    }

    function isRecipient(address key, address to) public view returns (bool) {
        return _allowed[key][_sessions[key].epoch][to];
    }

    /// @notice Left to spend in the current window. Reads the clock, off-chain use only.
    function remainingInWindow(address key) external view returns (uint256) {
        SessionPolicy.Session memory s = _sessions[key];
        if (s.status != SessionPolicy.STATUS_ACTIVE) return 0;
        return s.remainingAt(block.timestamp);
    }

    /// @notice Dry run of pay() for the agent service. Reads the clock, eth_call only.
    /// @return code 0 will pay, 1 to 3 will be denied with an event,
    /// 4 the hourly cap of operations is used up, 5 key is not active, 6 key is expired or not yet valid, 7 amount is zero.
    function check(address key, address to, uint256 amount) external view returns (uint8 code) {
        SessionPolicy.Session memory s = _sessions[key];
        if (s.status != SessionPolicy.STATUS_ACTIVE) return SessionPolicy.KEY_NOT_ACTIVE;
        if (block.timestamp < s.validAfter || block.timestamp > s.validUntil) return SessionPolicy.KEY_OUT_OF_TIME;
        if (amount == 0) return SessionPolicy.AMOUNT_ZERO;
        if (s.opsAt(block.timestamp) >= s.maxOpsPerHour) return SessionPolicy.OPS_CAP;
        return s.evaluate(_allowed[key][s.epoch][to], amount, block.timestamp);
    }

    function getDeposit() external view returns (uint256) {
        return _entryPoint.balanceOf(address(this));
    }

    /// @notice Nonce key an agent operation must carry in the hour that holds
    /// `timestamp`: lane (128 bits) | timestamp / 3600 (64 bits). Any lane will do.
    /// The full nonce is entryPoint.getNonce(account, key).
    function nonceKeyAt(uint256 timestamp, uint128 lane) public pure returns (uint192) {
        return SessionPolicy.nonceKey(lane, SessionPolicy.hourIndexAt(timestamp));
    }

    /// @notice Next nonce of an agent operation on `lane` for the hour of the
    /// latest block. Reads the clock, eth_call only. Close to the turn of an
    /// hour build the key with nonceKeyAt and the time the operation will land.
    function agentNonce(uint128 lane) external view returns (uint256) {
        return _entryPoint.getNonce(address(this), nonceKeyAt(block.timestamp, lane));
    }

    // ----------------------------------------------------------- validation

    /// @dev Reads calldata and own storage, writes own storage. No TIMESTAMP
    /// here: the time bounds travel in validationData and the EntryPoint
    /// compares them. The hourly cap is counted here too, see _countInNamedHour.
    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        override
        returns (uint256 validationData)
    {
        (address signer, ECDSA.RecoverError err,) =
            ECDSA.tryRecover(MessageHashUtils.toEthSignedMessageHash(userOpHash), userOp.signature);
        if (err != ECDSA.RecoverError.NoError) return SIG_VALIDATION_FAILED;

        bytes calldata callData = userOp.callData;
        bytes4 selector = callData.length >= 4 ? bytes4(callData[:4]) : bytes4(0);

        if (selector != this.pay.selector) {
            // Owner path: anything except pay().
            if (signer == _owner) return 0;
            if (_sessions[signer].status != SessionPolicy.STATUS_NONE) revert SelectorNotAllowed(selector);
            return SIG_VALIDATION_FAILED;
        }

        // Session path. It also binds the owner: pay() always spends a key's allowance.
        if (callData.length != PAY_CALLDATA_LENGTH) revert SelectorNotAllowed(selector);
        (address key,, uint256 amount,) = abi.decode(callData[4:], (address, address, uint256, bytes32));

        if (key != signer) {
            // A stranger gets the plain signature failure, a known signer a clear reason.
            if (signer == _owner || _sessions[signer].status != SessionPolicy.STATUS_NONE) {
                revert KeyMismatch(key, signer);
            }
            return SIG_VALIDATION_FAILED;
        }

        SessionPolicy.Session storage s = _sessions[key];
        uint8 status = s.status;
        if (status == SessionPolicy.STATUS_NONE) revert KeyUnknown(key);
        if (status == SessionPolicy.STATUS_REVOKED) revert KeyIsRevoked(key);
        if (amount == 0) revert AmountZero();
        _requireGasWithinCap(userOp, s.maxCostPerOp);

        return _countInNamedHour(s, key, userOp.nonce);
    }

    /// @dev The hourly cap of an agent key, counted where the deposit is spent.
    /// The EntryPoint charges for every operation that passes validation,
    /// whatever happens in execution, so this is the place to count.
    /// Validation may not read the clock, so the operation names its hour in
    /// the nonce (SessionPolicy.hourOfNonce) and gets that hour as its time
    /// bounds. The EntryPoint compares them with the block time and reverts
    /// the whole handleOps for a wrong hour, which also undoes the write below.
    /// So a count that stays in storage is always a count of the real hour,
    /// and the stored hour never runs ahead of the clock.
    function _countInNamedHour(SessionPolicy.Session storage s, address key, uint256 nonce)
        private
        returns (uint256 validationData)
    {
        uint64 hour = SessionPolicy.hourOfNonce(nonce);
        uint256 hourStart = uint256(hour) * SessionPolicy.HOUR;
        if (hourStart > type(uint48).max) revert NonceHourOutOfRange(hour);

        uint64 counted = s.opsHourIndex;
        if (hour == counted) {
            uint32 ops = s.opsCount;
            if (ops >= s.maxOpsPerHour) revert OpsCapReached(key);
            s.opsCount = ops + 1;
        } else if (hour > counted) {
            // First operation of a new hour. maxOpsPerHour is never zero.
            s.opsCount = 1;
            s.opsHourIndex = hour;
        }
        // hour < counted: that hour is over, its bounds below are in the past
        // and the EntryPoint refuses the operation. Nothing to count.

        uint48 validAfter = s.validAfter;
        uint48 validUntil = s.validUntil;
        if (hourStart > validAfter) validAfter = uint48(hourStart);
        uint256 hourEnd = hourStart + SessionPolicy.HOUR - 1;
        if (hourEnd < validUntil) validUntil = uint48(hourEnd);
        // validUntil is never zero here, so it cannot read as "no limit". A key
        // whose life does not meet the hour gets validAfter above validUntil.
        return _packValidationData(false, validUntil, validAfter);
    }

    /// @dev The agent key signs the gas fields itself, and whoever calls handleOps
    /// keeps the fee. Without a cap the key could price one operation at the
    /// whole deposit. The EntryPoint reserves
    /// (verificationGasLimit + callGasLimit + preVerificationGas) * maxFeePerGas
    /// and never charges more than that, so the cap goes on this product.
    /// maxPriorityFeePerGas needs no check: the price paid is never above maxFeePerGas.
    /// With a paymaster the two paymaster limits would join the sum; a key
    /// has no use for one, so it is refused outright.
    /// Calldata only: no GASPRICE, no BASEFEE, no TIMESTAMP.
    /// These are reverts, not SIG_VALIDATION_FAILED: the signature is fine,
    /// and ERC-4337 keeps that return value for a signature mismatch.
    function _requireGasWithinCap(PackedUserOperation calldata userOp, uint256 maxCostPerOp) private pure {
        if (userOp.paymasterAndData.length != 0) revert PaymasterNotAllowed();

        uint256 limits = uint256(userOp.accountGasLimits);
        uint256 preVerificationGas = userOp.preVerificationGas;
        uint256 maxFeePerGas = uint128(uint256(userOp.gasFees));
        // Both halves of accountGasLimits are below 2^128, so the sum cannot overflow.
        uint256 gas = preVerificationGas > type(uint128).max
            ? type(uint256).max
            : (limits >> 128) + uint128(limits) + preVerificationGas;
        if (SessionPolicy.costAbove(gas, maxFeePerGas, maxCostPerOp)) {
            revert GasCostAboveCap(gas, maxFeePerGas, maxCostPerOp);
        }
    }

    function _requireFromEntryPoint() internal view override {
        if (msg.sender != address(_entryPoint)) revert NotEntryPoint();
    }

    // ------------------------------------------------------------ execution

    /// @notice The only call an agent key can make: one token transfer.
    /// A refusal is an event, not a revert, so it gets a transaction hash
    /// and a readable reason in any explorer.
    function pay(address key, address to, uint256 amount, bytes32 ref) external {
        _requireFromEntryPoint();

        SessionPolicy.Session storage s = _sessions[key];
        // Validation already checked these. Kept so pay() is safe on its own.
        if (s.status == SessionPolicy.STATUS_NONE) revert KeyUnknown(key);
        if (s.status == SessionPolicy.STATUS_REVOKED) revert KeyIsRevoked(key);
        if (amount == 0) revert AmountZero();

        // The hourly cap is not touched here: validation has counted this call.

        SessionPolicy.Session memory m = s;
        uint8 code = m.evaluate(_allowed[key][m.epoch][to], amount, block.timestamp);
        if (code != SessionPolicy.OK) {
            emit PaymentDenied(key, to, amount, ref, code);
            return;
        }

        // Book the spend first, undo it if the token refuses.
        uint64 index = SessionPolicy.windowIndexAt(m.window, block.timestamp);
        uint128 spent = m.spentAt(block.timestamp) + uint128(amount);
        s.windowIndex = index;
        s.spentInWindow = spent;

        (bool ok, bytes memory ret) = address(_token).call(abi.encodeCall(IERC20.transfer, (to, amount)));
        if (ok && (ret.length == 0 || (ret.length == 32 && abi.decode(ret, (bool))))) {
            emit PaymentMade(key, to, amount, ref, spent, index);
            return;
        }

        s.windowIndex = m.windowIndex;
        s.spentInWindow = m.spentInWindow;
        emit PaymentFailed(key, to, amount, ref, ok ? bytes("transfer returned false") : ret);
    }

    /// @notice Owner call to any target. The policy does not apply: it is the owner's money.
    function execute(address target, uint256 value, bytes calldata data) external {
        _requireFromEntryPointOrOwner();
        _call(target, value, data);
    }

    /// @notice Several owner calls in one go. An empty `values` means no value at all.
    function executeBatch(address[] calldata targets, uint256[] calldata values, bytes[] calldata data) external {
        _requireFromEntryPointOrOwner();
        if (targets.length != data.length || (values.length != 0 && values.length != data.length)) {
            revert InvalidPolicy("wrong array lengths");
        }
        for (uint256 i = 0; i < targets.length; i++) {
            _call(targets[i], values.length == 0 ? 0 : values[i], data[i]);
        }
    }

    // ---------------------------------------------------------------- owner

    /// @notice Give an agent key the right to pay inside the limits.
    /// A key that is still active must be revoked first.
    /// @param maxOpsPerHour cap of operations of the key per calendar hour, all
    /// outcomes counted, a pay() that ran out of gas too. Zero is refused;
    /// type(uint32).max is as good as no cap.
    /// @param maxCostPerOp most wei of the gas deposit one operation of the key
    /// may reserve: its gas limits times its maxFeePerGas. Zero is refused.
    function grantKey(
        address key,
        uint128 maxSingle,
        uint128 maxDaily,
        uint32 window,
        uint48 validAfter,
        uint48 validUntil,
        uint32 maxOpsPerHour,
        uint128 maxCostPerOp,
        address[] calldata recipients
    ) external onlyOwner {
        if (key == address(0)) revert ZeroAddress();
        if (key == _owner) revert InvalidPolicy("key is the owner");

        SessionPolicy.Session storage s = _sessions[key];
        if (s.status == SessionPolicy.STATUS_ACTIVE) revert InvalidPolicy("key is active, revoke it first");

        string memory why = SessionPolicy.policyError(
            maxSingle,
            maxDaily,
            window,
            validAfter,
            validUntil,
            maxOpsPerHour,
            maxCostPerOp,
            recipients.length,
            block.timestamp
        );
        if (bytes(why).length != 0) revert InvalidPolicy(why);

        _sessions[key] = SessionPolicy.Session({
            maxSingle: maxSingle,
            maxDaily: maxDaily,
            spentInWindow: 0,
            windowIndex: 0,
            window: window,
            opsCount: 0,
            validAfter: validAfter,
            validUntil: validUntil,
            epoch: s.epoch + 1,
            status: SessionPolicy.STATUS_ACTIVE,
            maxOpsPerHour: maxOpsPerHour,
            opsHourIndex: 0,
            maxCostPerOp: maxCostPerOp
        });

        _setRecipients(key, recipients);
    }

    function revokeKey(address key) external onlyOwner {
        SessionPolicy.Session storage s = _sessions[key];
        if (s.status == SessionPolicy.STATUS_NONE) revert KeyUnknown(key);
        if (s.status == SessionPolicy.STATUS_REVOKED) revert KeyIsRevoked(key);
        s.status = SessionPolicy.STATUS_REVOKED;
        emit KeyRevoked(key, s.epoch);
    }

    function addRecipient(address key, address to) external onlyOwner {
        uint32 epoch = _activeEpoch(key);
        if (to == address(0)) revert ZeroAddress();
        if (_allowed[key][epoch][to]) return;
        if (_recipients[key].length >= SessionPolicy.MAX_RECIPIENTS) revert InvalidPolicy("too many recipients");
        _allowed[key][epoch][to] = true;
        _recipients[key].push(to);
        emit RecipientAdded(key, to);
    }

    function removeRecipient(address key, address to) external onlyOwner {
        uint32 epoch = _activeEpoch(key);
        if (!_allowed[key][epoch][to]) return;
        _allowed[key][epoch][to] = false;

        address[] storage list = _recipients[key];
        uint256 last = list.length - 1;
        for (uint256 i = 0; i <= last; i++) {
            if (list[i] == to) {
                list[i] = list[last];
                list.pop();
                break;
            }
        }
        emit RecipientRemoved(key, to);
    }

    /// @notice One step ownership change.
    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnershipTransferred(_owner, newOwner);
        _owner = newOwner;
    }

    /// @notice Top up the gas deposit in the EntryPoint. Anyone may add.
    function addDeposit() external payable {
        _entryPoint.depositTo{value: msg.value}(address(this));
    }

    function withdrawDepositTo(address payable to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        _entryPoint.withdrawTo(to, amount);
    }

    // ------------------------------------------------------------- internal

    /// Fresh allow list of a new grant, then the event with the stored policy.
    /// Split out of grantKey to keep its stack shallow.
    function _setRecipients(address key, address[] calldata recipients) private {
        SessionPolicy.Session memory m = _sessions[key];
        delete _recipients[key];
        for (uint256 i = 0; i < recipients.length; i++) {
            address to = recipients[i];
            if (to == address(0)) revert ZeroAddress();
            if (_allowed[key][m.epoch][to]) revert InvalidPolicy("duplicate recipient");
            _allowed[key][m.epoch][to] = true;
            _recipients[key].push(to);
        }
        emit KeyGranted(
            key,
            m.maxSingle,
            m.maxDaily,
            m.window,
            m.validAfter,
            m.validUntil,
            recipients,
            m.epoch,
            m.maxOpsPerHour,
            m.maxCostPerOp
        );
    }

    function _activeEpoch(address key) private view returns (uint32) {
        SessionPolicy.Session storage s = _sessions[key];
        if (s.status == SessionPolicy.STATUS_NONE) revert KeyUnknown(key);
        if (s.status == SessionPolicy.STATUS_REVOKED) revert KeyIsRevoked(key);
        return s.epoch;
    }

    function _requireFromEntryPointOrOwner() private view {
        if (msg.sender != address(_entryPoint) && msg.sender != _owner) revert NotOwner();
    }

    function _call(address target, uint256 value, bytes calldata data) private {
        (bool ok, bytes memory ret) = target.call{value: value}(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }
}
