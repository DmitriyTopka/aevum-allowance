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
    // 4 is reserved for the refusal quota (DENIAL_QUOTA).
    // Codes below are returned only by the off-chain view check().
    uint8 internal constant KEY_NOT_ACTIVE = 5;
    uint8 internal constant KEY_OUT_OF_TIME = 6;
    uint8 internal constant AMOUNT_ZERO = 7;

    uint32 internal constant MIN_WINDOW = 3600;
    uint256 internal constant MAX_RECIPIENTS = 32;

    struct Session {
        uint128 maxSingle; // cap of one payment, token units
        uint128 maxDaily; // cap of all payments inside one window
        uint128 spentInWindow; // spent in the window `windowIndex`
        uint64 windowIndex; // block.timestamp / window at the last payment
        uint32 window; // window length in seconds
        uint48 validAfter; // 0 means valid right away
        uint48 validUntil;
        uint32 epoch; // grows by one on every grant
        uint8 status;
    }

    /// @notice Why a policy cannot be granted. Empty string means it is fine.
    function policyError(
        uint128 maxSingle,
        uint128 maxDaily,
        uint32 window,
        uint48 validAfter,
        uint48 validUntil,
        uint256 recipientCount,
        uint256 nowTs
    ) internal pure returns (string memory) {
        if (maxSingle == 0) return "maxSingle is zero";
        if (maxSingle > maxDaily) return "maxSingle above maxDaily";
        if (window < MIN_WINDOW) return "window shorter than one hour";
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
