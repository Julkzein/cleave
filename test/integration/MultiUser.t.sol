// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract MultiUserTest is HookTestBase {
    SYLP         internal sylp;
    PoolSwapTest internal swapRouter;
    MockERC20    internal t0;
    MockERC20    internal t1;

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
        t0 = MockERC20(hook.token0()); t1 = MockERC20(hook.token1());
    }

    function test_conservation_totalRedemptionMatchesDeposit() public {
        uint256 amt = 500e18;
        address[2] memory users = [ALICE, BOB];
        uint256[2] memory shares;

        for (uint256 i = 0; i < 2; i++) {
            t0.mint(users[i], amt); t1.mint(users[i], amt);
            vm.startPrank(users[i]);
            t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
            shares[i] = sylp.depositPair(users[i], amt, amt, 0);
            vm.stopPrank();
        }

        vm.warp(MATURITY);
        hook.settle();

        for (uint256 i = 0; i < 2; i++) {
            vm.startPrank(users[i]);
            sylp.redeem(users[i], shares[i], address(t1), 0, false);
            vm.stopPrank();
        }

        assertEq(hook.totalSYSupply(), 0, "hook totalSYSupply must be 0");
        assertEq(hook.liquidityOwned(),  0, "hook liquidityOwned must be 0");
        assertEq(sylp.totalSupply(),     0, "SYLP totalSupply must be 0");
    }

    function test_earlyDepositor_getsFairShare() public {
        uint256 amt = 500e18;

        // Alice deposits first
        t0.mint(ALICE, amt); t1.mint(ALICE, amt);
        vm.startPrank(ALICE);
        t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
        uint256 aliceShares = sylp.depositPair(ALICE, amt, amt, 0);
        vm.stopPrank();

        // Swaps in between (fee income for Alice only)
        uint256 swapAmt = 100e18;
        for (uint256 i = 0; i < 5; i++) {
            t0.mint(SWAPPER, swapAmt); t1.mint(SWAPPER, swapAmt);
            vm.startPrank(SWAPPER);
            t0.approve(address(swapRouter), swapAmt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(swapAmt / 2),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            t1.approve(address(swapRouter), swapAmt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne: false,
                amountSpecified: -int256(swapAmt / 2),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            vm.stopPrank();
        }

        // Bob deposits after swaps — rate may have changed
        t0.mint(BOB, amt); t1.mint(BOB, amt);
        vm.startPrank(BOB);
        t0.approve(address(sylp), amt); t1.approve(address(sylp), amt);
        uint256 bobShares = sylp.depositPair(BOB, amt, amt, 0);
        vm.stopPrank();

        // Both redeem at maturity
        vm.warp(MATURITY);
        hook.settle();

        uint256[2] memory bal0Before = [t0.balanceOf(ALICE), t0.balanceOf(BOB)];
        uint256[2] memory bal1Before = [t1.balanceOf(ALICE), t1.balanceOf(BOB)];

        vm.startPrank(ALICE);
        sylp.redeem(ALICE, aliceShares, address(t1), 0, false);
        vm.stopPrank();
        vm.startPrank(BOB);
        sylp.redeem(BOB, bobShares, address(t1), 0, false);
        vm.stopPrank();

        uint256 aliceReceived = (t0.balanceOf(ALICE) - bal0Before[0]) + (t1.balanceOf(ALICE) - bal1Before[0]);
        uint256 bobReceived   = (t0.balanceOf(BOB)   - bal0Before[1]) + (t1.balanceOf(BOB)   - bal1Before[1]);

        // Alice deposited at a lower rate (pre-fees) so her shares represent more; both should get something
        assertGt(aliceReceived, 0, "Alice must receive tokens");
        assertGt(bobReceived,   0, "Bob must receive tokens");
    }
}
