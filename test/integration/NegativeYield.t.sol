// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract NegativeYieldTest is HookTestBase {
    SYLP         internal sylp;
    PoolSwapTest internal swapRouter;
    MockERC20    internal t0;
    MockERC20    internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);
        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
        swapRouter = new PoolSwapTest(poolManager);
        t0 = MockERC20(hook.token0()); t1 = MockERC20(hook.token1());

        uint256 amt = 1000e18;
        t0.mint(address(this), amt); t1.mint(address(this), amt);
        t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
        sylp.depositPair(address(this), amt, amt, 0);
    }

    function test_watermark_alwaysGeCurrentRate() public {
        // Large unidirectional swap — heavy IL
        address bigSwapper = address(0xDEAD);
        t0.mint(bigSwapper, 5000e18);
        vm.startPrank(bigSwapper);
        t0.approve(address(swapRouter), 5000e18);
        swapRouter.swap(
            poolKey,
            SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(5000e18),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        vm.stopPrank();

        uint256 watermark   = hook.getWatermark();
        uint256 currentRate = hook.exchangeRate();
        assertGe(watermark, currentRate, "INVARIANT: watermark >= currentRate always");
    }

    function test_redemptionAtMaturity_returnsValue() public {
        uint256 totalSupply = sylp.totalSupply();
        vm.warp(MATURITY);
        hook.settle();

        uint256 b0 = t0.balanceOf(address(this));
        uint256 b1 = t1.balanceOf(address(this));
        sylp.redeem(address(this), totalSupply, address(t1), 0, false);
        assertGt(t0.balanceOf(address(this)) + t1.balanceOf(address(this)), b0 + b1, "must receive tokens");
    }
}
