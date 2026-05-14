// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PendleLPHook} from "../src/PendleLPHook.sol";
import {SYLP} from "../src/SYLP.sol";
import {MockToken} from "./MockToken.sol";

/// @notice On-chain flow test: mint tokens → depositPair → read state.
/// Usage:
///   source .env
///   forge script script/OnchainFlow.s.sol \
///     --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
///     --broadcast --private-key $PRIVATE_KEY -vvvv
contract OnchainFlow is Script {
    address constant TOKEN0 = 0x479c2f47Bb5FdBae741E398e32c1645853a3aD61;
    address constant TOKEN1 = 0x7B89f06645f980ac281eE33758Abd8c2EdD6e302;
    address constant HOOK   = 0x25C138fe55923485a0CB5507B7a65965E049ba40;
    address constant SYLP_  = 0x0BD7eA49aa0E401E1d1c8C01C817d8C59fc3ca88;

    uint256 constant DEPOSIT_AMOUNT = 500e18;

    function run() external {
        uint256 pk      = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        PendleLPHook hook = PendleLPHook(HOOK);
        SYLP sylp         = SYLP(SYLP_);
        MockToken tok0    = MockToken(TOKEN0);
        MockToken tok1    = MockToken(TOKEN1);

        console.log("=== PRE-DEPOSIT STATE ===");
        console.log("exchangeRate:", hook.exchangeRate());
        console.log("watermark:   ", hook.getWatermark());
        console.log("totalSYSupply:", hook.totalSYSupply());
        console.log("maturity:    ", hook.maturity());
        console.log("matured:     ", hook.matured());
        console.log("SYLP supply:", sylp.totalSupply());

        vm.startBroadcast(pk);

        // Mint test tokens to deployer
        tok0.mint(deployer, DEPOSIT_AMOUNT);
        tok1.mint(deployer, DEPOSIT_AMOUNT);
        console.log("\nMinted", DEPOSIT_AMOUNT / 1e18, "of each token to deployer");

        // Approve SYLP
        tok0.approve(SYLP_, DEPOSIT_AMOUNT);
        tok1.approve(SYLP_, DEPOSIT_AMOUNT);

        // Deposit pair
        uint256 shares = sylp.depositPair(deployer, DEPOSIT_AMOUNT, DEPOSIT_AMOUNT, 0);
        console.log("SYLP shares minted:", shares);

        vm.stopBroadcast();

        console.log("\n=== POST-DEPOSIT STATE ===");
        console.log("exchangeRate:", hook.exchangeRate());
        console.log("watermark:   ", hook.getWatermark());
        console.log("totalSYSupply:", hook.totalSYSupply());
        console.log("SYLP balance (deployer):", sylp.balanceOf(deployer));
        console.log("SYLP totalSupply:", sylp.totalSupply());
        console.log("yieldIndex:", sylp.yieldIndex());
        console.log("liquidityOwned:", hook.liquidityOwned());
        console.log("\n=== SUCCESS: depositPair works on-chain ===");
        console.log("TOKEN0:", TOKEN0);
        console.log("TOKEN1:", TOKEN1);
        console.log("HOOK:  ", HOOK);
        console.log("SYLP:  ", SYLP_);
    }
}
