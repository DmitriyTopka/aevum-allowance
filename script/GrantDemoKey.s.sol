// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import "forge-std/Script.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";

/// Grants the demo agent key its policy on the owner's AllowanceAccount.
/// Env: ACCOUNT_ADDRESS, AGENT_ADDRESS, OWNER_ADDRESS, optional VALID_UNTIL. Signed by the owner.
contract GrantDemoKey is Script {
    address constant SECOND_RECIPIENT = 0x6221a329003378e65FB475213d1E5F2a1109e211;

    uint128 constant MAX_SINGLE = 50_000; // 0.05 tUSD8
    uint128 constant MAX_WINDOW = 250_000; // 0.25 tUSD8 per window
    uint32 constant WINDOW = 3600;
    uint32 constant MAX_OPS_PER_HOUR = 30;
    uint128 constant MAX_COST_PER_OP = 0.00055 ether; // tQDAY, 152k gas measured on chain 16.11, see README
    uint48 constant LIFETIME = 30 days;

    function run() external {
        AllowanceAccount account = AllowanceAccount(payable(vm.envAddress("ACCOUNT_ADDRESS")));
        address agent = vm.envAddress("AGENT_ADDRESS");
        address owner = vm.envAddress("OWNER_ADDRESS");

        address[] memory recipients = new address[](2);
        recipients[0] = owner;
        recipients[1] = SECOND_RECIPIENT;
        // VALID_UNTIL (unix seconds) is optional; the open key on the page ends with Demo Day.
        uint48 validUntil = uint48(vm.envOr("VALID_UNTIL", uint256(vm.getBlockTimestamp()) + LIFETIME));

        vm.startBroadcast();
        account.grantKey(
            agent, MAX_SINGLE, MAX_WINDOW, WINDOW, 0, validUntil, MAX_OPS_PER_HOUR, MAX_COST_PER_OP, recipients
        );
        vm.stopBroadcast();

        console.log("agent", agent);
        console.log("validUntil", validUntil);
    }
}
