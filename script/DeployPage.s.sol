// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AllowanceFactory} from "../src/AllowanceFactory.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";

/// A separate account for the arena page: not the demo account and not the
/// future public arena. Same factory, same owner, its own salt, deposit and key.
/// Env: OWNER_ADDRESS, AGENT_ADDRESS. Signed by the owner.
///
/// forge script script/DeployPage.s.sol --rpc-url aevum --broadcast --private-key "$(cat key file)"
contract DeployPage is Script {
    AllowanceFactory constant FACTORY = AllowanceFactory(0x70081bEd49C0b0fdD7fBC9a835C4d66Cd1447234);
    IERC20 constant TUSD8 = IERC20(0x456569838f1d43009A91ebA4263147Afd7233483);
    address constant SECOND_RECIPIENT = 0x6221a329003378e65FB475213d1E5F2a1109e211;
    address constant THIRD_RECIPIENT = 0x0A5Ff6f8026C6cC36558F1FB5ed90cd9f1B9D7a3; // our SimpleAccount of 16.11

    uint256 constant SALT = 1711;
    uint256 constant GAS_DEPOSIT = 0.5 ether; // tQDAY
    uint256 constant TOKEN_FUNDING = 250_000; // 0.25 tUSD8, one full window

    uint128 constant MAX_SINGLE = 50_000; // 0.05 tUSD8
    uint128 constant MAX_WINDOW = 250_000; // 0.25 tUSD8 per window
    uint32 constant WINDOW = 3600;
    uint32 constant MAX_OPS_PER_HOUR = 30;
    uint128 constant MAX_COST_PER_OP = 0.00055 ether; // tQDAY
    uint48 constant LIFETIME = 30 days;

    function run() external {
        address owner = vm.envAddress("OWNER_ADDRESS");
        address agent = vm.envAddress("AGENT_ADDRESS");

        address[] memory recipients = new address[](3);
        recipients[0] = owner;
        recipients[1] = SECOND_RECIPIENT;
        recipients[2] = THIRD_RECIPIENT;
        uint48 validUntil = uint48(vm.getBlockTimestamp()) + LIFETIME;

        vm.startBroadcast();
        AllowanceAccount account = AllowanceAccount(payable(FACTORY.createAccount(owner, SALT)));
        account.addDeposit{value: GAS_DEPOSIT}();
        require(TUSD8.transfer(address(account), TOKEN_FUNDING), "tUSD8 transfer failed");
        account.grantKey(
            agent, MAX_SINGLE, MAX_WINDOW, WINDOW, 0, validUntil, MAX_OPS_PER_HOUR, MAX_COST_PER_OP, recipients
        );
        vm.stopBroadcast();

        require(account.owner() == owner, "owner mismatch");
        console.log("account", address(account));
        console.log("agent", agent);
        console.log("validUntil", validUntil);
    }
}
