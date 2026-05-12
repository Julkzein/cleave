// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";

contract LiquidityGatingTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);
    }

    function test_beforeInitialize_revertsForWrongAccountingAsset() public {
        // Build a key where currency1 is the lower-address token (wrong — accountingAsset is the higher-address token)
        PoolKey memory badKey = PoolKey({
            currency0: poolKey.currency1,
            currency1: poolKey.currency0,
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        vm.expectRevert();
        poolManager.initialize(badKey, INIT_SQRT_PRICE);
    }

    function test_beforeAddLiquidity_revertsForExternalCaller() public {
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidityDelta: 1e18,
            salt: bytes32(0)
        });
        // This contract (not the hook) tries to add liquidity directly → should revert
        vm.expectRevert();
        poolManager.modifyLiquidity(poolKey, params, "");
    }

    function test_beforeRemoveLiquidity_revertsForExternalCaller() public {
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidityDelta: -1,
            salt: bytes32(0)
        });
        vm.expectRevert();
        poolManager.modifyLiquidity(poolKey, params, "");
    }
}
