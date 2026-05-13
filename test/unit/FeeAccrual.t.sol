// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract FeeAccrualTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    uint160 constant MIN_PRICE_LIMIT = TickMath.MIN_SQRT_PRICE + 1;
    uint160 constant MAX_PRICE_LIMIT = TickMath.MAX_SQRT_PRICE - 1;

    // Sorted token references set in setUp
    MockERC20 public token0;
    MockERC20 public token1;

    // Swap helper contract
    PoolSwapTest public swapHelper;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);
        hook.setSYWrapper(address(this));

        // Determine which mock is currency0 vs currency1
        if (address(tokenA) < address(tokenB)) {
            token0 = tokenA;
            token1 = tokenB;
        } else {
            token0 = tokenB;
            token1 = tokenA;
        }

        // Deploy swap helper
        swapHelper = new PoolSwapTest(IPoolManager(address(poolManager)));

        // Mint initial tokens to hook for LP
        uint256 amt = 1000e18;
        token0.mint(address(this), amt);
        token1.mint(address(this), amt);
        token0.approve(address(hook), amt);
        token1.approve(address(hook), amt);
        hook.mintSY(amt, amt, address(this));
    }

    // This contract acts as syWrapper — must implement updateYieldIndex
    function updateYieldIndex(uint256) external {}

    // ── Tests ──────────────────────────────────────────────────────────────

    function test_exchangeRate_isPositiveAfterMint() public view {
        assertGt(hook.exchangeRate(), 0, "rate must be positive");
    }

    function test_exchangeRate_isStableWithNoActivity() public view {
        uint256 rate = hook.exchangeRate();
        // Should be approximately 1e18 with no swaps
        assertApproxEqRel(rate, 1e18, 0.01e18, "rate ~1e18 with no swaps");
    }

    function test_watermark_geCurrentRate() public view {
        assertGe(hook.getWatermark(), hook.exchangeRate(), "watermark >= current rate always");
    }

    function test_exchangeRate_isPositiveAfterSwap() public {
        uint256 rateBefore = hook.exchangeRate();
        assertGt(rateBefore, 0, "rate must be positive before swap");

        // Mint tokens for swap
        uint256 swapAmt = 10e18;
        token0.mint(address(this), swapAmt);
        token1.mint(address(this), swapAmt);
        token0.approve(address(swapHelper), swapAmt);
        token1.approve(address(swapHelper), swapAmt);

        // Execute swap: exact input, 0 for 1
        SwapParams memory params = SwapParams({
            zeroForOne: true,
            amountSpecified: -int256(swapAmt),
            sqrtPriceLimitX96: MIN_PRICE_LIMIT
        });

        PoolSwapTest.TestSettings memory settings = PoolSwapTest.TestSettings({
            takeClaims: false,
            settleUsingBurn: false
        });

        swapHelper.swap(poolKey, params, settings, "");

        // Verify exchange rate is still positive after swap
        uint256 rateAfter = hook.exchangeRate();
        assertGt(rateAfter, 0, "rate must remain positive after swap");
    }

    function test_watermark_remainsValidAfterSwap() public {
        uint256 watermarkBefore = hook.getWatermark();

        // Mint tokens for swap
        uint256 swapAmt = 10e18;
        token0.mint(address(this), swapAmt);
        token1.mint(address(this), swapAmt);
        token0.approve(address(swapHelper), swapAmt);
        token1.approve(address(swapHelper), swapAmt);

        // Execute swap: exact input, 0 for 1
        SwapParams memory params = SwapParams({
            zeroForOne: true,
            amountSpecified: -int256(swapAmt),
            sqrtPriceLimitX96: MIN_PRICE_LIMIT
        });

        PoolSwapTest.TestSettings memory settings = PoolSwapTest.TestSettings({
            takeClaims: false,
            settleUsingBurn: false
        });

        swapHelper.swap(poolKey, params, settings, "");

        // After swap, watermark should be >= current rate and >= previous watermark
        uint256 watermarkAfter = hook.getWatermark();
        uint256 currentRate = hook.exchangeRate();

        assertGe(watermarkAfter, currentRate, "watermark >= current rate after swap");
        assertGe(watermarkAfter, watermarkBefore, "watermark should not decrease");
    }

    function test_exchangeRate_doesNotCrashWithMultipleSwaps() public {
        // Perform multiple swaps to stress test the exchange rate calculation
        for (uint256 i = 0; i < 3; i++) {
            uint256 swapAmt = 5e18;
            token0.mint(address(this), swapAmt);
            token1.mint(address(this), swapAmt);
            token0.approve(address(swapHelper), swapAmt);
            token1.approve(address(swapHelper), swapAmt);

            // Alternate direction for diversity
            bool zeroForOne = i % 2 == 0;
            uint160 priceLimit = zeroForOne ? MIN_PRICE_LIMIT : MAX_PRICE_LIMIT;
            SwapParams memory params = SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(swapAmt),
                sqrtPriceLimitX96: priceLimit
            });

            PoolSwapTest.TestSettings memory settings = PoolSwapTest.TestSettings({
                takeClaims: false,
                settleUsingBurn: false
            });

            swapHelper.swap(poolKey, params, settings, "");

            // Verify exchange rate is valid after each swap
            uint256 rate = hook.exchangeRate();
            assertGt(rate, 0, "rate must be positive after each swap");
            assertGe(hook.getWatermark(), rate, "watermark >= rate after each swap");
        }
    }
}
