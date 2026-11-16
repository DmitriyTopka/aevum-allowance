// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import "forge-std/Script.sol";
import "account-abstraction/samples/SimpleAccountFactory.sol";
import "account-abstraction/interfaces/IEntryPoint.sol";

/// Deploys an ERC-4337 v0.7 account factory on Aevum (there is none on chain yet)
/// and creates the owner's first smart account with salt 0.
contract DeployFactory is Script {
    IEntryPoint constant ENTRY_POINT = IEntryPoint(0x0000000071727De22E5E9d8BAf0edAc6f37da032);

    function run() external {
        address owner = vm.envAddress("OWNER_ADDRESS");
        vm.startBroadcast();
        SimpleAccountFactory factory = new SimpleAccountFactory(ENTRY_POINT);
        SimpleAccount account = factory.createAccount(owner, 0);
        vm.stopBroadcast();
        console.log("factory", address(factory));
        console.log("account", address(account));
    }
}
