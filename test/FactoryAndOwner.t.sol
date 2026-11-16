// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {AllowanceBase} from "./AllowanceBase.t.sol";
import {AllowanceAccount} from "../src/AllowanceAccount.sol";
import {AllowanceFactory} from "../src/AllowanceFactory.sol";
import {SessionPolicy} from "../src/SessionPolicy.sol";
import {MockFiatToken} from "./mocks/MockFiatToken.sol";

contract FactoryAndOwnerTest is AllowanceBase {
    // T01
    function test_FactoryDeterministicAddress() public {
        address predicted = factory.getAddress(owner, 7);
        assertEq(predicted.code.length, 0);

        vm.expectEmit(true, true, true, true, address(factory));
        emit AllowanceFactory.AccountCreated(predicted, owner, 7);
        address created = factory.createAccount(owner, 7);
        assertEq(created, predicted);

        // Second call returns the same address and does not revert.
        assertEq(factory.createAccount(owner, 7), predicted);
        assertEq(AllowanceAccount(payable(created)).owner(), owner);
        assertEq(address(AllowanceAccount(payable(created)).entryPoint()), address(entryPoint));
        assertEq(address(AllowanceAccount(payable(created)).token()), address(token));
    }

    // T02
    function test_OwnerExecuteTransfer() public {
        vm.prank(owner);
        account.execute(address(token), 0, abi.encodeCall(MockFiatToken.transfer, (notListed, 5 * UNIT)));
        assertEq(token.balanceOf(notListed), 5 * UNIT);
        assertEq(_spent(agent), 0);
    }

    // T03, through the real EntryPoint
    function test_OwnerUserOpExecute() public {
        bytes memory call_ = abi.encodeCall(
            AllowanceAccount.execute, (address(token), 0, abi.encodeCall(MockFiatToken.transfer, (notListed, 2 * UNIT)))
        );
        assertEq(_validate(_signedOp(call_, ownerPk)), 0);

        _handle(_signedOp(call_, ownerPk));
        assertEq(token.balanceOf(notListed), 2 * UNIT);
    }

    function test_OwnerUserOpExecuteBatch() public {
        address[] memory targets = new address[](2);
        bytes[] memory data = new bytes[](2);
        targets[0] = address(token);
        targets[1] = address(token);
        data[0] = abi.encodeCall(MockFiatToken.transfer, (notListed, UNIT));
        data[1] = abi.encodeCall(MockFiatToken.approve, (notListed, 3 * UNIT));

        _handle(_signedOp(abi.encodeCall(AllowanceAccount.executeBatch, (targets, new uint256[](0), data)), ownerPk));
        assertEq(token.balanceOf(notListed), UNIT);
        assertEq(token.allowance(address(account), notListed), 3 * UNIT);
    }

    function test_ExecuteRejectsStrangerAndAgent() public {
        bytes memory data = abi.encodeCall(MockFiatToken.transfer, (notListed, UNIT));
        vm.prank(agent);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.execute(address(token), 0, data);

        vm.prank(stranger);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.executeBatch(new address[](0), new uint256[](0), new bytes[](0));
    }

    function test_ExecuteBubblesTargetRevert() public {
        token.pause();
        vm.prank(owner);
        vm.expectRevert(bytes("Pausable: paused"));
        account.execute(address(token), 0, abi.encodeCall(MockFiatToken.transfer, (notListed, UNIT)));
    }

    // T04
    function test_GrantKeyEmitsAndStores() public {
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.KeyGranted(
            agentB, 100_000, 300_000, 3600, uint48(T0 + 10), validUntil, _threeRecipients(), 1, MAX_OPS, MAX_COST
        );
        _grant(agentB, 100_000, 300_000, 3600, uint48(T0 + 10), validUntil);

        SessionPolicy.Session memory s = account.getSession(agentB);
        assertEq(s.maxSingle, 100_000);
        assertEq(s.maxDaily, 300_000);
        assertEq(s.window, 3600);
        assertEq(s.validAfter, T0 + 10);
        assertEq(s.validUntil, validUntil);
        assertEq(s.epoch, 1);
        assertEq(s.status, 1);
        assertEq(s.spentInWindow, 0);
        assertEq(account.recipientsOf(agentB), _threeRecipients());
        assertTrue(account.isRecipient(agentB, payeeB));
        assertFalse(account.isRecipient(agentB, notListed));
    }

    // T05
    function test_GrantKeyRejectsInvalidPolicy() public {
        address[] memory list = _threeRecipients();
        vm.startPrank(owner);

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "maxSingle above maxDaily"));
        account.grantKey(agentB, 2, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "maxSingle is zero"));
        account.grantKey(agentB, 0, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "no recipients"));
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, new address[](0));

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "validUntil is in the past"));
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, uint48(T0), MAX_OPS, MAX_COST, list);

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "window shorter than one hour"));
        account.grantKey(agentB, 1, 1, 3599, 0, validUntil, MAX_OPS, MAX_COST, list);

        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "key is the owner"));
        account.grantKey(owner, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        vm.expectRevert(
            abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "validAfter not before validUntil")
        );
        account.grantKey(agentB, 1, 1, uint32(DAY), validUntil, validUntil, MAX_OPS, MAX_COST, list);

        vm.expectRevert(AllowanceAccount.ZeroAddress.selector);
        account.grantKey(address(0), 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        // An active key cannot be overwritten, it has to be revoked first.
        vm.expectRevert(
            abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "key is active, revoke it first")
        );
        account.grantKey(agent, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        list[2] = payeeA;
        vm.expectRevert(abi.encodeWithSelector(AllowanceAccount.InvalidPolicy.selector, "duplicate recipient"));
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);
        vm.stopPrank();
    }

    // T06
    function test_GrantKeyOnlyOwner() public {
        address[] memory list = _threeRecipients();
        vm.prank(stranger);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);
    }

    // T25
    function test_RevokeOnlyOwner() public {
        vm.prank(agent);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.revokeKey(agent);
    }

    // T26
    function test_RegrantAfterRevokeResetsEpochAndSpent() public {
        _pay(payeeA, 300_000);
        assertEq(_spent(agent), 300_000);

        vm.prank(owner);
        account.removeRecipient(agent, payeeC);
        vm.prank(owner);
        account.addRecipient(agent, notListed);

        vm.prank(owner);
        account.revokeKey(agent);
        _grant(agent, MAX_SINGLE, MAX_DAILY, uint32(DAY), 0, validUntil);

        SessionPolicy.Session memory s = account.getSession(agent);
        assertEq(s.epoch, 2);
        assertEq(s.spentInWindow, 0);
        assertEq(s.status, 1);
        // The old allow list is gone with the old epoch.
        assertFalse(account.isRecipient(agent, notListed));
        assertTrue(account.isRecipient(agent, payeeC));
        assertEq(account.recipientsOf(agent).length, 3);
    }

    // T36
    function test_TransferOwnership() public {
        address next = makeAddr("next");
        vm.expectEmit(true, true, true, true, address(account));
        emit AllowanceAccount.OwnershipTransferred(owner, next);
        vm.prank(owner);
        account.transferOwnership(next);
        assertEq(account.owner(), next);

        address[] memory list = _threeRecipients();
        vm.prank(owner);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);

        vm.prank(next);
        account.grantKey(agentB, 1, 1, uint32(DAY), 0, validUntil, MAX_OPS, MAX_COST, list);
    }

    function test_DepositAndWithdraw() public {
        assertEq(account.getDeposit(), 1 ether);

        vm.prank(agent);
        vm.expectRevert(AllowanceAccount.NotOwner.selector);
        account.withdrawDepositTo(payable(agent), 1);

        address payable sink = payable(makeAddr("sink"));
        vm.prank(owner);
        account.withdrawDepositTo(sink, 0.4 ether);
        assertEq(sink.balance, 0.4 ether);
        assertEq(account.getDeposit(), 0.6 ether);
    }
}
