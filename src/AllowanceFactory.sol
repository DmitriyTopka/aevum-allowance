// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {AllowanceAccount} from "./AllowanceAccount.sol";

/// @title AllowanceFactory
/// @notice CREATE2 factory of AllowanceAccount. No proxy: every account is
/// a full contract, deployed by its owner with a plain transaction.
contract AllowanceFactory {
    IEntryPoint public immutable entryPoint;
    IERC20 public immutable token;

    event AccountCreated(address indexed account, address indexed owner, uint256 salt);

    constructor(IEntryPoint entryPoint_, IERC20 token_) {
        entryPoint = entryPoint_;
        token = token_;
    }

    /// @notice Deploy the account, or return the existing one without a revert.
    function createAccount(address owner, uint256 salt) external returns (address account) {
        account = getAddress(owner, salt);
        if (account.code.length > 0) return account;
        account = address(new AllowanceAccount{salt: bytes32(salt)}(entryPoint, token, owner));
        emit AccountCreated(account, owner, salt);
    }

    /// @notice Address the account has or will have.
    function getAddress(address owner, uint256 salt) public view returns (address) {
        return Create2.computeAddress(
            bytes32(salt),
            keccak256(abi.encodePacked(type(AllowanceAccount).creationCode, abi.encode(entryPoint, token, owner)))
        );
    }
}
