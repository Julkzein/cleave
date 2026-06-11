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
import {SwapSimulator} from "../src/SwapSimulator.sol";
import {YieldContract} from "../src/YieldContract.sol";

/// @notice Re-deploy Hook + SYLP + SwapSimulator against existing mock tokens.
///         Uses 7-day maturity and full-range ticks for the demo.
///
/// Usage:
///   source .env
///   forge script script/DeployFresh.s.sol \
///     --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
///     --broadcast --private-key $PRIVATE_KEY -vvvv
contract DeployFresh is Script {
    address constant POOL_MANAGER = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;

    // Reuse tokens from the first deployment
    address constant TOKEN0 = 0x479c2f47Bb5FdBae741E398e32c1645853a3aD61;
    address constant TOKEN1 = 0x7B89f06645f980ac281eE33758Abd8c2EdD6e302;

    // Pool params — full-range ticks so liquidity is always active
    uint24  constant FEE          = 3000;
    int24   constant TICK_SPACING = 60;
    int24   constant TICK_LOWER   = -887220;
    int24   constant TICK_UPPER   =  887220;

    // 30-day maturity for demo
    uint256 constant MATURITY_OFFSET = 2592000;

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
        uint256 maturity = block.timestamp + MATURITY_OFFSET;

        console.log("Deployer: ", deployer);
        console.log("Maturity: ", maturity);
        console.log("TOKEN0:   ", TOKEN0);
        console.log("TOKEN1:   ", TOKEN1);

        vm.startBroadcast(pk);

        // 1. Mine CREATE2 salt for hook address (Foundry uses Arachnid factory)
        address factory = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
        bytes memory constructorArgs = abi.encode(POOL_MANAGER, maturity, TICK_LOWER, TICK_UPPER, TOKEN1);
        bytes memory creationCode    = abi.encodePacked(type(PendleLPHook).creationCode, constructorArgs);
        (address hookAddr, bytes32 salt) = _mineHookSalt(factory, creationCode);
        console.log("Mined hook address:", hookAddr);

        // 2. Deploy hook
        PendleLPHook hook = new PendleLPHook{salt: salt}(
            IPoolManager(POOL_MANAGER), maturity, TICK_LOWER, TICK_UPPER, TOKEN1
        );
        require(address(hook) == hookAddr, "DeployFresh: hook address mismatch");
        console.log("PendleLPHook:", address(hook));

        // 3. Initialize pool
        PoolKey memory poolKey = PoolKey({
            currency0:   Currency.wrap(TOKEN0),
            currency1:   Currency.wrap(TOKEN1),
            fee:         FEE,
            tickSpacing: TICK_SPACING,
            hooks:       IHooks(hookAddr)
        });
        IPoolManager(POOL_MANAGER).initialize(poolKey, INIT_SQRT_PRICE);
        console.log("Pool initialized");

        // 4. Deploy SYLP
        SYLP sylp = new SYLP(address(hook));
        console.log("SYLP:", address(sylp));

        // 5. Wire SY wrapper to hook
        hook.setSYWrapper(address(sylp));
        console.log("SY wrapper wired");

        // 6. Deploy SwapSimulator
        SwapSimulator sim = new SwapSimulator(IPoolManager(POOL_MANAGER), poolKey, TOKEN0, TOKEN1);
        console.log("SwapSimulator:", address(sim));

        // 7. Deploy YieldContract (auto-deploys PTLP + YTLP internally)
        YieldContract yc = new YieldContract(address(sylp), address(hook));
        console.log("YieldContract:", address(yc));
        console.log("PTLP:        ", address(yc.ptlp()));
        console.log("YTLP:        ", address(yc.ytlp()));

        vm.stopBroadcast();

        // 8. Write deployments JSON
        string memory obj = "deployment";
        vm.serializeAddress(obj, "poolManager", POOL_MANAGER);
        vm.serializeAddress(obj, "token0", TOKEN0);
        vm.serializeAddress(obj, "token1", TOKEN1);
        vm.serializeAddress(obj, "hook", address(hook));
        vm.serializeAddress(obj, "sylp", address(sylp));
        vm.serializeAddress(obj, "swapSimulator", address(sim));
        vm.serializeAddress(obj, "yieldContract", address(yc));
        vm.serializeAddress(obj, "ptlp", address(yc.ptlp()));
        vm.serializeAddress(obj, "ytlp", address(yc.ytlp()));
        vm.serializeUint(obj, "maturity", maturity);
        vm.serializeUint(obj, "chainId", 1301);
        string memory json = vm.serializeString(obj, "network", "unichain-sepolia");
        vm.writeJson(json, "deployments/unichain_sepolia.json");

        console.log("\n========= DEPLOYMENT COMPLETE =========");
        console.log("TOKEN0         =", TOKEN0);
        console.log("TOKEN1         =", TOKEN1);
        console.log("HOOK           =", address(hook));
        console.log("SYLP           =", address(sylp));
        console.log("SWAP_SIM       =", address(sim));
        console.log("YIELD_CONTRACT =", address(yc));
        console.log("PTLP           =", address(yc.ptlp()));
        console.log("YTLP           =", address(yc.ytlp()));
        console.log("MATURITY       =", maturity);
        console.log("Written deployments/unichain_sepolia.json");
        console.log("========================================");
    }

    function _mineHookSalt(address deployer_, bytes memory creationCode_)
        internal
        pure
        returns (address hookAddr, bytes32 salt)
    {
        bytes32 codeHash = keccak256(creationCode_);
        for (uint256 i = 0; i < 200_000; i++) {
            salt     = bytes32(i);
            hookAddr = _create2Address(deployer_, salt, codeHash);
            if (uint160(hookAddr) & Hooks.ALL_HOOK_MASK == HOOK_FLAGS) return (hookAddr, salt);
        }
        revert("DeployFresh: could not mine salt in 200k iterations");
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
