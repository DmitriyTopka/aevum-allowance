// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import "forge-std/Script.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AllowanceFactory} from "../src/AllowanceFactory.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";

/// Deploys AllowanceFactory on Aevum testnet, creates the owner's account with
/// a plain transaction and funds it: gas money goes to the EntryPoint deposit
/// (that is what maxCostPerOp and the hourly cap protect), tUSD8 to the account.
///
/// forge script script/DeployAllowance.s.sol --rpc-url aevum --broadcast --private-key "$(cat key file)"
contract DeployAllowance is Script {
    IEntryPoint constant ENTRY_POINT = IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032);
    IERC20 constant TUSD8 = IERC20(0x456569838f1d43009A91ebA4263147Afd7233483);

    uint256 constant GAS_DEPOSIT = 0.3 ether; // tQDAY
    uint256 constant TOKEN_FUNDING = 100_000; // 0.1 tUSD8, 6 decimals
    uint256 constant SALT = 0;

    function run() external {
        address owner = vm.envAddress("OWNER_ADDRESS");

        vm.startBroadcast();
        AllowanceFactory factory = new AllowanceFactory(ENTRY_POINT, TUSD8);
        AllowanceAccount account = AllowanceAccount(payable(factory.createAccount(owner, SALT)));
        account.addDeposit{value: GAS_DEPOSIT}();
        require(TUSD8.transfer(address(account), TOKEN_FUNDING), "tUSD8 transfer failed");
        vm.stopBroadcast();

        require(account.owner() == owner, "owner mismatch");
        console.log("factory", address(factory));
        console.log("account", address(account));
        console.log("deposit", account.getDeposit());
        console.log("tUSD8", TUSD8.balanceOf(address(account)));
    }
}
