// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract PTYTHappyPathTest is HookTestBase {
    SYLP          internal sylp;
    YieldContract internal yc;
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
        yc = new YieldContract(address(sylp), address(hook));
        swapRouter = new PoolSwapTest(poolManager);

        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _depositSYLP(address user, uint256 amt) internal returns (uint256 shares) {
        t0.mint(user, amt);
        t1.mint(user, amt);
        vm.startPrank(user);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        shares = sylp.depositPair(user, amt, amt, 0);
        vm.stopPrank();
    }

    function _roundTripSwaps(uint256 numRounds, uint256 swapAmt) internal {
        for (uint256 i = 0; i < numRounds; i++) {
            t0.mint(SWAPPER, swapAmt);
            t1.mint(SWAPPER, swapAmt);
            vm.startPrank(SWAPPER);
            t0.approve(address(swapRouter), swapAmt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne:        true,
                amountSpecified:   -int256(swapAmt),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            t1.approve(address(swapRouter), swapAmt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne:        false,
                amountSpecified:   -int256(swapAmt),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            vm.stopPrank();
        }
    }

    // ── Happy-path: deposit → split → swaps → mature → redeemPT + redeemYT ──

    function test_happyPath_fullCycle() public {
        uint256 deposit = 500e18;

        // 1. Alice gets SYLP
        uint256 aliceSYLP = _depositSYLP(ALICE, deposit);

        // 2. Alice splits SYLP into PT + YT
        vm.startPrank(ALICE);
        sylp.approve(address(yc), aliceSYLP);
        (uint256 ptOut, uint256 ytOut) = yc.mintPYFromSY(aliceSYLP);
        vm.stopPrank();

        assertEq(ptOut, aliceSYLP);
        assertEq(ytOut, aliceSYLP);
        assertEq(yc.syEscrowed(), aliceSYLP);

        // 3. Round-trip swaps generate fees → exchange rate grows → yieldIndex advances
        _roundTripSwaps(10, 50e18);

        uint256 rateAfterSwaps = hook.exchangeRate();
        assertGe(rateAfterSwaps, 1e18, "rate must be >= 1e18 after round-trip swaps");

        // 4. Mature + settle
        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        uint256 fr = yc.finalRate();
        assertGe(fr, 1e18, "finalRate should be >= 1e18 in happy path");

        // 5. Alice redeems PT
        uint256 ptBal = yc.ptlp().balanceOf(ALICE);
        vm.startPrank(ALICE);
        uint256 ptSYLPOut = yc.redeemPT(ptBal);
        vm.stopPrank();

        // PT should return slightly less than 1 SYLP per PT (because rate > 1e18)
        uint256 expectedPtSYLP = ptBal * 1e18 / fr;
        assertApproxEqAbs(ptSYLPOut, expectedPtSYLP, 1, "PT redeemed SYLP mismatch");

        // 6. Alice redeems YT
        uint256 ytBal = yc.ytlp().balanceOf(ALICE);
        vm.startPrank(ALICE);
        uint256 ytSYLPOut = yc.redeemYT(ytBal);
        vm.stopPrank();

        assertGt(ytSYLPOut, 0, "YT should redeem > 0 SYLP in happy path");

        uint256 expectedYtSYLP = ytBal * (fr - 1e18) / fr;
        assertApproxEqAbs(ytSYLPOut, expectedYtSYLP, 1, "YT redeemed SYLP mismatch");

        // 7. syEscrowed should be at most 1 (rounding dust)
        assertLe(yc.syEscrowed(), 1, "syEscrowed should be empty after full redemption");

        // 8. Alice now redeems SYLP → tokens (the two-step UX)
        uint256 aliceSYLPBalance = sylp.balanceOf(ALICE);
        assertGt(aliceSYLPBalance, 0, "Alice should hold SYLP after redeeming PT+YT");

        vm.startPrank(ALICE);
        sylp.approve(address(sylp), aliceSYLPBalance); // not needed for redeem, but harmless
        sylp.redeem(ALICE, aliceSYLPBalance, address(t1), 0, false);
        vm.stopPrank();

        assertGt(t0.balanceOf(ALICE) + t1.balanceOf(ALICE), 0, "Alice should hold tokens");
    }

    // ── Two depositors: Alice early, Bob late ─────────────────────────────────

    function test_happyPath_twoUsersGetProportionalSplit() public {
        uint256 amt = 500e18;

        uint256 aliceSYLP = _depositSYLP(ALICE, amt);
        uint256 bobSYLP   = _depositSYLP(BOB, amt);

        vm.startPrank(ALICE);
        sylp.approve(address(yc), aliceSYLP);
        yc.mintPYFromSY(aliceSYLP);
        vm.stopPrank();

        vm.startPrank(BOB);
        sylp.approve(address(yc), bobSYLP);
        yc.mintPYFromSY(bobSYLP);
        vm.stopPrank();

        _roundTripSwaps(5, 50e18);

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        uint256 fr = yc.finalRate();

        // Alice PT
        vm.startPrank(ALICE);
        uint256 aPtSy = yc.redeemPT(yc.ptlp().balanceOf(ALICE));
        uint256 aYtSy = yc.redeemYT(yc.ytlp().balanceOf(ALICE));
        vm.stopPrank();

        // Bob PT+YT
        vm.startPrank(BOB);
        uint256 bPtSy = yc.redeemPT(yc.ptlp().balanceOf(BOB));
        uint256 bYtSy = yc.redeemYT(yc.ytlp().balanceOf(BOB));
        vm.stopPrank();

        // Both deposited same amount → should receive approximately equal SYLP back
        assertApproxEqRel(aPtSy + aYtSy, bPtSy + bYtSy, 0.001e18, "equal depositors, equal payouts");

        // If rate > 1e18, yield is positive for both
        if (fr > 1e18) {
            assertGt(aYtSy, 0, "Alice YT should be positive");
            assertGt(bYtSy, 0, "Bob YT should be positive");
        }
    }

    // ── Invariant: PT payout + YT payout == syEscrowed_before ────────────────

    function test_happyPath_sumOfPayoutsEqualsSyEscrowed() public {
        uint256 deposit = 200e18;
        uint256 syAmt = _depositSYLP(address(this), deposit);

        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);

        uint256 escrowedBefore = yc.syEscrowed();

        _roundTripSwaps(5, 30e18);

        vm.warp(MATURITY);
        hook.settle();

        uint256 ptSyOut = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSyOut = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        // Sum should equal initial escrow (within 1 wei rounding)
        assertLe(ptSyOut + ytSyOut, escrowedBefore, "cannot redeem more than escrowed");
        assertGe(ptSyOut + ytSyOut + 1, escrowedBefore, "must redeem at least escrowed - 1 (rounding)");
    }

    // ── YTLP accumulator tracks yield growth ──────────────────────────────────

    function test_ytlp_accruedYieldGrowsAfterSwaps() public {
        uint256 deposit = 200e18;
        uint256 syAmt = _depositSYLP(address(this), deposit);

        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);

        uint256 accruedBefore = yc.ytlp().accruedYield(address(this));

        _roundTripSwaps(5, 30e18);

        uint256 accruedAfter = yc.ytlp().accruedYield(address(this));
        assertGe(accruedAfter, accruedBefore, "accrued yield must not decrease");
    }

    // ── redeemPYToSY (pre-maturity reversibility) ─────────────────────────────

    function test_redeemPYToSY_exactReversal() public {
        uint256 syAmt = _depositSYLP(address(this), 200e18);
        uint256 sylpBefore = sylp.balanceOf(address(this));

        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);
        yc.redeemPYToSY(syAmt);

        assertEq(sylp.balanceOf(address(this)), sylpBefore, "must get exact SYLP back");
        assertEq(yc.syEscrowed(), 0);
        assertEq(yc.ptlp().totalSupply(), 0);
        assertEq(yc.ytlp().totalSupply(), 0);
    }
}
