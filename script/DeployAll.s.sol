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
import {MockToken} from "./MockToken.sol";

/// @notice Full deployment: mock tokens + PendleLPHook + SYLP.
/// Usage:
///   source .env
///   forge script script/DeployAll.s.sol \
///     --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
///     --broadcast --private-key $PRIVATE_KEY -vvvv
contract DeployAll is Script {
    address constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;

    // Initial mint amount distributed to deployer for testing
    uint256 constant INITIAL_MINT = 1_000_000e18;

    // Pool params
    uint24  constant FEE          = 3000;
    int24   constant TICK_SPACING = 60;
    int24   constant TICK_LOWER   = -600;
    int24   constant TICK_UPPER   =  600;

    // sqrt(1.0) * 2^96
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG       |
        Hooks.AFTER_INITIALIZE_FLAG        |
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG    |
        Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
        Hooks.AFTER_SWAP_FLAG
    );

    function run() external {
        uint256 pk      = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        // Maturity: 24 hours from now (configurable via MATURITY env var)
        uint256 maturity = vm.envOr("MATURITY", block.timestamp + 24 hours);

        console.log("Deployer:  ", deployer);
        console.log("Maturity timestamp:", maturity);

        vm.startBroadcast(pk);

        // 1. Deploy two test tokens, sort by address
        MockToken tA = new MockToken("USDC Mock", "mUSDC", 18);
        MockToken tB = new MockToken("WETH Mock", "mWETH", 18);

        address addr0;
        address addr1;
        MockToken tok0;
        MockToken tok1;
        if (address(tA) < address(tB)) {
            (addr0, addr1, tok0, tok1) = (address(tA), address(tB), tA, tB);
        } else {
            (addr0, addr1, tok0, tok1) = (address(tB), address(tA), tB, tA);
        }
        console.log("Token0:", addr0);
        console.log("Token1 (accounting asset):", addr1);

        // 2. Mint initial supply to deployer
        tok0.mint(deployer, INITIAL_MINT);
        tok1.mint(deployer, INITIAL_MINT);

        // 3. Mine CREATE2 salt for hook address.
        //    Foundry routes `new Contract{salt:}()` through the Arachnid deterministic deployer
        //    (0x4e59b44847b379578588920cA78FbF26c0B4956C) — mine using that as the CREATE2 factory.
        bytes memory constructorArgs = abi.encode(POOL_MANAGER, maturity, TICK_LOWER, TICK_UPPER, addr1);
        bytes memory creationCode    = abi.encodePacked(type(PendleLPHook).creationCode, constructorArgs);
        address factory              = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
        (address hookAddr, bytes32 salt) = _mineHookSalt(factory, creationCode);
        console.log("Mined hook address:", hookAddr);

        // 4. Deploy hook
        PendleLPHook hook = new PendleLPHook{salt: salt}(
            IPoolManager(POOL_MANAGER), maturity, TICK_LOWER, TICK_UPPER, addr1
        );
        require(address(hook) == hookAddr, "DeployAll: hook address mismatch");
        console.log("PendleLPHook:", address(hook));

        // 5. Initialize pool
        PoolKey memory poolKey = PoolKey({
            currency0:   Currency.wrap(addr0),
            currency1:   Currency.wrap(addr1),
            fee:         FEE,
            tickSpacing: TICK_SPACING,
            hooks:       IHooks(hookAddr)
        });
        IPoolManager(POOL_MANAGER).initialize(poolKey, INIT_SQRT_PRICE);
        console.log("Pool initialized");

        // 6. Deploy SYLP wrapper
        SYLP sylp = new SYLP(address(hook));
        console.log("SYLP:", address(sylp));

        // 7. Wire wrapper
        hook.setSYWrapper(address(sylp));
        console.log("Wrapper wired");

        vm.stopBroadcast();

        console.log("\n========= DEPLOYMENT COMPLETE =========");
        console.log("POOL_MANAGER=", POOL_MANAGER);
        console.log("TOKEN0=", addr0);
        console.log("TOKEN1=", addr1);
        console.log("HOOK=", address(hook));
        console.log("SYLP=", address(sylp));
        console.log("MATURITY=", maturity);
        console.log("========================================");
    }

    function _mineHookSalt(address deployer_, bytes memory creationCode_)
        internal
        pure
        returns (address hookAddr, bytes32 salt)
    {
        bytes32 codeHash = keccak256(creationCode_);
        for (uint256 i = 0; i < 200_000; i++) {
            salt    = bytes32(i);
            hookAddr = _create2Address(deployer_, salt, codeHash);
            if (uint160(hookAddr) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS) return (hookAddr, salt);
        }
        revert("DeployAll: could not mine salt in 200k iterations");
    }

    function _create2Address(address deployer_, bytes32 salt_, bytes32 codeHash_)
        internal
        pure
        returns (address)
    {
        return address(uint160(uint256(keccak256(abi.encodePacked(
            bytes1(0xff), deployer_, salt_, codeHash_
        )))));
    }
}
