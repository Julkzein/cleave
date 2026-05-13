// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PendleLPHook} from "../src/PendleLPHook.sol";
import {SYLP} from "../src/SYLP.sol";

/// @notice Deploy PendleLPHook + SYLP to Unichain Sepolia.
/// Usage:
///   forge script script/Deploy.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
///     --broadcast --private-key $PRIVATE_KEY -vvvv
contract Deploy is Script {
    // Uniswap v4 PoolManager on Unichain Sepolia
    // Source: https://docs.uniswap.org/contracts/v4/deployments
    address constant POOL_MANAGER = 0x000000000004444C5Dc75CA3a1DA24CE41F0F4d1;

    // Market parameters — configure before deployment
    uint256 constant MATURITY     = 1_780_000_000; // ~2026-05-13 + 90 days — adjust to target date
    int24   constant TICK_LOWER   = -600;
    int24   constant TICK_UPPER   =  600;

    // Pool parameters — set to actual token addresses on Unichain Sepolia before deploying
    address constant TOKEN0       = address(0); // replace with sorted lower-address token
    address constant TOKEN1       = address(0); // replace with sorted higher-address token (accounting asset)
    uint24  constant FEE          = 3000;
    int24   constant TICK_SPACING = 60;

    // Initial sqrt price representing price = 1.0 (token0/token1 = 1)
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG       |
        Hooks.AFTER_INITIALIZE_FLAG        |
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG    |
        Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
        Hooks.AFTER_SWAP_FLAG
    );

    function run() external {
        require(TOKEN0 != address(0) && TOKEN1 != address(0), "Deploy: set TOKEN0/TOKEN1 before deploying");
        require(TOKEN0 < TOKEN1, "Deploy: TOKEN0 must be < TOKEN1 (currency sort order)");

        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        bytes memory constructorArgs = abi.encode(POOL_MANAGER, MATURITY, TICK_LOWER, TICK_UPPER, TOKEN1);
        bytes memory creationCode = abi.encodePacked(type(PendleLPHook).creationCode, constructorArgs);

        // Mine a CREATE2 salt whose resulting address has the required hook permission flags
        (address hookAddr, bytes32 salt) = _mineHookSalt(deployer, creationCode);
        console.log("Mined hook address:", hookAddr);
        console.log("Salt (hex):");
        console.logBytes32(salt);

        vm.startBroadcast(pk);

        // 1. Deploy hook at the mined address via CREATE2
        PendleLPHook hook = new PendleLPHook{salt: salt}(
            IPoolManager(POOL_MANAGER), MATURITY, TICK_LOWER, TICK_UPPER, TOKEN1
        );
        require(address(hook) == hookAddr, "Deploy: hook address mismatch after CREATE2");
        console.log("PendleLPHook deployed:", address(hook));

        // 2. Initialize pool with the hook
        PoolKey memory poolKey = PoolKey({
            currency0:   Currency.wrap(TOKEN0),
            currency1:   Currency.wrap(TOKEN1),
            fee:         FEE,
            tickSpacing: TICK_SPACING,
            hooks:       IHooks(address(hook))
        });
        IPoolManager(POOL_MANAGER).initialize(poolKey, INIT_SQRT_PRICE);
        console.log("Pool initialized");

        // 3. Deploy SYLP wrapper
        SYLP sylp = new SYLP(address(hook));
        console.log("SYLP deployed:", address(sylp));

        // 4. Wire wrapper to hook (one-time; reverts if called again)
        hook.setSYWrapper(address(sylp));
        console.log("Wrapper wired to hook");

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("PendleLPHook:", address(hook));
        console.log("SYLP:        ", address(sylp));
        console.log("PoolManager: ", POOL_MANAGER);
        console.log("TOKEN0:      ", TOKEN0);
        console.log("TOKEN1:      ", TOKEN1);
        console.log("Maturity:    ", MATURITY);
    }

    /// @dev Brute-forces a CREATE2 salt from the deployer so the resulting hook address
    ///      has all required permission flag bits set in its lower 14 bits.
    ///      Equivalent to HookMiner.find() from v4-periphery (not available in this version).
    function _mineHookSalt(address deployer, bytes memory creationCode)
        internal
        pure
        returns (address hookAddr, bytes32 salt)
    {
        bytes32 creationCodeHash = keccak256(creationCode);
        for (uint256 i = 0; i < 160_000; i++) {
            salt = bytes32(i);
            hookAddr = _create2Address(deployer, salt, creationCodeHash);
            if (uint160(hookAddr) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS) return (hookAddr, salt);
        }
        revert("Deploy: could not mine valid hook salt in 160k iterations");
    }

    function _create2Address(address deployer, bytes32 salt, bytes32 creationCodeHash)
        internal
        pure
        returns (address)
    {
        return address(uint160(uint256(keccak256(abi.encodePacked(
            bytes1(0xff),
            deployer,
            salt,
            creationCodeHash
        )))));
    }
}
