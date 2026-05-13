// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract FullFlowTest is HookTestBase {
    SYLP          internal sylp;
    PoolSwapTest  internal swapRouter;
    MockERC20     internal t0;
    MockERC20     internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant ALICE   = address(0xA11CE);
    address constant BOB     = address(0xB0B);
    address constant SWAPPER = address(0x5EAD);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);

        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
        swapRouter = new PoolSwapTest(poolManager);

        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());
    }

    function test_fullFlow_depositSwapMatureRedeem() public {
        // 1. Alice deposits
        uint256 deposit = 1000e18;
        t0.mint(ALICE, deposit); t1.mint(ALICE, deposit);
        vm.startPrank(ALICE);
        t0.approve(address(sylp), deposit); t1.approve(address(sylp), deposit);
        uint256 aliceShares = sylp.depositPair(ALICE, deposit, deposit, 0);
        vm.stopPrank();
        assertGt(aliceShares, 0);

        // 2. Round-trip swaps generate fee income
        uint256 swapAmt = 50e18;
        for (uint256 i = 0; i < 10; i++) {
            bool zeroForOne = (i % 2 == 0);
            address inputToken = zeroForOne ? address(t0) : address(t1);
            t0.mint(SWAPPER, swapAmt); t1.mint(SWAPPER, swapAmt);
            vm.startPrank(SWAPPER);
            MockERC20(inputToken).approve(address(swapRouter), swapAmt);
            swapRouter.swap(
                poolKey,
                SwapParams({
                    zeroForOne:        zeroForOne,
                    amountSpecified:   -int256(swapAmt),
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ""
            );
            vm.stopPrank();
        }

        uint256 rateAfterSwaps = hook.exchangeRate();
        assertGe(rateAfterSwaps, 1e18 - 1e16, "rate must not collapse from small round-trip swaps");

        // 3. Mature
        vm.warp(MATURITY);
        hook.settle();
        assertTrue(hook.matured());

        // 4. Alice redeems
        uint256 b0 = t0.balanceOf(ALICE);
        uint256 b1 = t1.balanceOf(ALICE);
        vm.startPrank(ALICE);
        sylp.redeem(ALICE, aliceShares, address(t1), 0, false);
        vm.stopPrank();
        assertGt(t0.balanceOf(ALICE) + t1.balanceOf(ALICE), b0 + b1, "must receive tokens back");
        assertEq(hook.totalSYSupply(), 0);
        assertEq(sylp.totalSupply(), 0);
    }

    function test_fullFlow_twoDepositors_equalShares() public {
        uint256 amt = 500e18;

        t0.mint(ALICE, amt); t1.mint(ALICE, amt);
        vm.startPrank(ALICE);
        t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
        uint256 aliceShares = sylp.depositPair(ALICE, amt, amt, 0);
        vm.stopPrank();

        t0.mint(BOB, amt); t1.mint(BOB, amt);
        vm.startPrank(BOB);
        t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
        uint256 bobShares = sylp.depositPair(BOB, amt, amt, 0);
        vm.stopPrank();

        assertApproxEqRel(aliceShares, bobShares, 0.005e18, "equal deposits must yield equal shares");
        assertEq(sylp.totalSupply(), aliceShares + bobShares);
    }
}
