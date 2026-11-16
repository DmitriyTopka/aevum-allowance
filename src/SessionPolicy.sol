// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

/// @title SessionPolicy
/// @notice Session record and the pure spending rules of an agent key.
/// The data itself lives in the account storage (ERC-7562, STO-010),
/// this library only decides.
library SessionPolicy {
    uint8 internal constant STATUS_NONE = 0;
    uint8 internal constant STATUS_ACTIVE = 1;
    uint8 internal constant STATUS_REVOKED = 2;

    // Result codes of an execution check. 1 to 3 go into PaymentDenied.
    uint8 internal constant OK = 0;
    uint8 internal constant DAILY_LIMIT = 1;
    uint8 internal constant RECIPIENT_NOT_ALLOWED = 2;
    uint8 internal constant AMOUNT_EXCEEDS_SINGLE = 3;
    // Codes below are returned only by the off-chain view check().
    // 4: the key has used all its pay() calls of this hour. On chain the
    // EntryPoint answers AA22 until the next hour starts.
    uint8 internal constant OPS_CAP = 4;
    uint8 internal constant KEY_NOT_ACTIVE = 5;
    uint8 internal constant KEY_OUT_OF_TIME = 6;
    uint8 internal constant AMOUNT_ZERO = 7;

    uint32 internal constant MIN_WINDOW = 3600;
    uint256 internal constant HOUR = 3600;
    uint256 internal constant MAX_RECIPIENTS = 32;

    struct Session {
        uint128 maxSingle; // cap of one payment, token units
        uint128 maxDaily; // cap of all payments inside one window
        uint128 spentInWindow; // spent in the window `windowIndex`
        uint64 windowIndex; // block.timestamp / window at the last payment
        uint32 window; // window length in seconds
        uint32 opsCount; // pay() calls executed in the hour `opsHourIndex`, any outcome
        uint48 validAfter; // 0 means valid right away
        uint48 validUntil;
        uint32 epoch; // grows by one on every grant
        uint8 status;
        uint32 maxOpsPerHour; // cap of pay() calls per calendar hour, never zero
        uint64 opsHourIndex; // block.timestamp / 3600 at the last pay()
        uint128 maxCostPerOp; // most wei one operation of the key may reserve for gas, never zero
    }

    /// @notice Why a policy cannot be granted. Empty string means it is fine.
    function policyError(
        uint128 maxSingle,
        uint128 maxDaily,
        uint32 window,
        uint48 validAfter,
        uint48 validUntil,
        uint32 maxOpsPerHour,
        uint128 maxCostPerOp,
        uint256 recipientCount,
        uint256 nowTs
    ) internal pure returns (string memory) {
        if (maxSingle == 0) return "maxSingle is zero";
        if (maxSingle > maxDaily) return "maxSingle above maxDaily";
        if (window < MIN_WINDOW) return "window shorter than one hour";
        if (maxOpsPerHour == 0) return "maxOpsPerHour is zero";
        if (maxCostPerOp == 0) return "maxCostPerOp is zero";
        if (validUntil <= nowTs) return "validUntil is in the past";
        if (validAfter >= validUntil) return "validAfter not before validUntil";
        if (recipientCount == 0) return "no recipients";
        if (recipientCount > MAX_RECIPIENTS) return "too many recipients";
        return "";
    }

    /// @notice Index of the calendar window that contains `nowTs`.
    function windowIndexAt(uint32 window, uint256 nowTs) internal pure returns (uint64) {
        return uint64(nowTs / window);
    }

    /// @notice Index of the calendar hour that contains `nowTs`.
    function hourIndexAt(uint256 nowTs) internal pure returns (uint64) {
        return uint64(nowTs / HOUR);
    }

    /// @notice pay() calls already executed in the hour that contains `nowTs`.
    /// A stored count from an older hour counts as zero.
    function opsAt(Session memory s, uint256 nowTs) internal pure returns (uint32) {
        return hourIndexAt(nowTs) == s.opsHourIndex ? s.opsCount : 0;
    }

    /// @notice Start of the hour after `opsHourIndex` if that hour is used up, else 0.
    /// Takes no clock on purpose: validation hands the value to the EntryPoint
    /// as validAfter and the EntryPoint compares it with the block time. A full
    /// counter of an hour long gone gives a moment in the past, which locks nothing.
    function lockedUntil(uint32 opsCount, uint32 maxOpsPerHour, uint64 opsHourIndex) internal pure returns (uint48) {
        if (opsCount < maxOpsPerHour) return 0;
        return uint48((uint256(opsHourIndex) + 1) * HOUR);
    }

    /// @notice Whether `gas` units at `maxFeePerGas` wei each cost more than `cap` wei.
    /// This product is what the EntryPoint reserves from the deposit before it
    /// runs an operation, and it never charges more than it reserved.
    /// Written as a division so that no input can overflow.
    function costAbove(uint256 gas, uint256 maxFeePerGas, uint256 cap) internal pure returns (bool) {
        return maxFeePerGas != 0 && gas > cap / maxFeePerGas;
    }

    /// @notice Amount already spent in the window that contains `nowTs`.
    /// A stored value from an older window counts as zero.
    function spentAt(Session memory s, uint256 nowTs) internal pure returns (uint128) {
        return windowIndexAt(s.window, nowTs) == s.windowIndex ? s.spentInWindow : 0;
    }

    /// @notice Execution rules in the fixed order: recipient, single cap, window cap.
    function evaluate(Session memory s, bool recipientAllowed, uint256 amount, uint256 nowTs)
        internal
        pure
        returns (uint8)
    {
        if (!recipientAllowed) return RECIPIENT_NOT_ALLOWED;
        if (amount > s.maxSingle) return AMOUNT_EXCEEDS_SINGLE;
        if (uint256(spentAt(s, nowTs)) + amount > s.maxDaily) return DAILY_LIMIT;
        return OK;
    }

    /// @notice What is left to spend in the window that contains `nowTs`.
    function remainingAt(Session memory s, uint256 nowTs) internal pure returns (uint256) {
        uint128 spent = spentAt(s, nowTs);
        return spent >= s.maxDaily ? 0 : s.maxDaily - spent;
    }
}
