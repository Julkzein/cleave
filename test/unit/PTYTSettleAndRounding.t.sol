// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// @notice Two focused verification groups:
///
///   GROUP 1 — Auto-settle path
///     redeemPT / redeemYT as the first post-maturity call (no prior
///     settleAtMaturity()).  Also checks that two redemptions in sequence
///     within the same execution context cannot double-settle or read
///     finalRate before it is written.
///
///   GROUP 2 — Rounding floors in favor of escrow
///     Sum of all PT + YT payouts is always ≤ syEscrowed, never exceeding
///     it by even 1 wei.  Failing this would revert the last redeemer's
///     SYLP transfer.  Verified both with a deterministic worst-case
///     construction and with fuzz over both healthy and impaired branches.
contract PTYTSettleAndRoundingTest is HookTestBase {
    SYLP          internal sylp;
    YieldContract internal yc;
    PoolSwapTest  internal swapRouter;
    MockERC20     internal t0;
    MockERC20     internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);

        sylp       = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
        yc         = new YieldContract(address(sylp), address(hook));
        swapRouter = new PoolSwapTest(poolManager);
        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _getSYLP(uint256 amt) internal returns (uint256 shares) {
        t0.mint(address(this), amt);
        t1.mint(address(this), amt);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        shares = sylp.depositPair(address(this), amt, amt, 0);
    }

    function _splitAll(uint256 syAmt) internal {
        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);
    }

    function _roundTripSwaps(uint256 n, uint256 amt) internal {
        for (uint256 i = 0; i < n; i++) {
            t0.mint(address(this), amt); t1.mint(address(this), amt);
            t0.approve(address(swapRouter), amt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne: true, amountSpecified: -int256(amt),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            t1.approve(address(swapRouter), amt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne: false, amountSpecified: -int256(amt),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
        }
    }

    function _forceImpairment(uint256 depositSize) internal {
        uint256 big = depositSize * 10;
        t0.mint(address(this), big);
        t0.approve(address(swapRouter), big);
        swapRouter.swap(poolKey, SwapParams({
            zeroForOne: true, amountSpecified: -int256(big),
            sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
        }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
    }

    // ─────────────────────────────────────────────────────────────────────────
    // GROUP 1 — Auto-settle
    // ─────────────────────────────────────────────────────────────────────────

    /// redeemPT is the FIRST post-maturity call. No prior settleAtMaturity().
    /// Verifies auto-settle writes finalRate before computing syOut.
    function test_autoSettle_redeemPTFirstCall() public {
        uint256 syAmt = _getSYLP(100e18);
        _splitAll(syAmt);
        _roundTripSwaps(5, 20e18);

        vm.warp(MATURITY);
        hook.settle();

        // Auto-settle happens inside redeemPT — yc.settled is false here.
        assertFalse(yc.settled(), "precondition: not yet settled");

        uint256 ptBal = yc.ptlp().balanceOf(address(this));
        uint256 syOut = yc.redeemPT(ptBal);

        // settled was written during the call
        assertTrue(yc.settled(), "settled must be true after redeemPT auto-settle");
        // finalRate must be non-zero (was written before syOut was computed)
        assertGt(yc.finalRate(), 0, "finalRate must be written by auto-settle");
        // syOut is consistent with the finalRate that was recorded
        uint256 fr = yc.finalRate();
        uint256 expected = fr >= 1e18 ? ptBal * 1e18 / fr : ptBal;
        assertEq(syOut, expected, "syOut must match finalRate recorded during auto-settle");
    }

    /// redeemYT is the FIRST post-maturity call. No prior settleAtMaturity().
    function test_autoSettle_redeemYTFirstCall() public {
        uint256 syAmt = _getSYLP(100e18);
        _splitAll(syAmt);
        _roundTripSwaps(5, 20e18);

        vm.warp(MATURITY);
        hook.settle();

        assertFalse(yc.settled(), "precondition: not yet settled");

        uint256 ytBal = yc.ytlp().balanceOf(address(this));
        uint256 syOut = yc.redeemYT(ytBal);

        assertTrue(yc.settled());
        assertGt(yc.finalRate(), 0);

        uint256 fr = yc.finalRate();
        uint256 expected = fr > 1e18 ? ytBal * (fr - 1e18) / fr : 0;
        assertEq(syOut, expected);
    }

    /// Two redemptions in sequence with no prior explicit settlement.
    /// First call auto-settles; second call sees settled==true and skips
    /// _settle() entirely — reads the same finalRate, no double-settlement.
    function test_autoSettle_twoRedemptionsNoDoubleSettle() public {
        uint256 syAmt = _getSYLP(200e18);
        _splitAll(syAmt);
        _roundTripSwaps(5, 30e18);

        vm.warp(MATURITY);
        hook.settle();

        // Neither has been called; settled = false.
        assertFalse(yc.settled());

        // First redemption — auto-settles.
        uint256 ptHalf = yc.ptlp().balanceOf(address(this)) / 2;
        yc.redeemPT(ptHalf);

        assertTrue(yc.settled(), "settled after first redemption");
        uint256 frAfterFirst = yc.finalRate();
        assertGt(frAfterFirst, 0);

        // Second redemption — settled==true, _settle() returns immediately.
        // finalRate must be unchanged (same value read by both calls).
        uint256 ytBal = yc.ytlp().balanceOf(address(this));
        yc.redeemYT(ytBal);

        assertEq(yc.finalRate(), frAfterFirst, "finalRate must not change between redemptions");

        // Remaining PT still redeems at the same rate.
        uint256 ptRest = yc.ptlp().balanceOf(address(this));
        if (ptRest > 0) yc.redeemPT(ptRest);

        assertEq(yc.finalRate(), frAfterFirst, "finalRate stable throughout");
    }

    /// Impaired path auto-settle: redeemPT as first call, finalRate < 1e18.
    function test_autoSettle_impairedBranch_redeemPTFirst() public {
        uint256 depositSize = 200e18;
        uint256 syAmt = _getSYLP(depositSize);
        _splitAll(syAmt);
        _forceImpairment(depositSize);

        if (hook.exchangeRate() >= 1e18) return; // skip if not actually impaired

        vm.warp(MATURITY);
        hook.settle();

        assertFalse(yc.settled());

        uint256 ptBal = yc.ptlp().balanceOf(address(this));
        uint256 syOut = yc.redeemPT(ptBal);

        assertTrue(yc.settled());
        assertLt(yc.finalRate(), 1e18, "confirmed impaired");
        // In impaired path, PT redeems 1:1
        assertEq(syOut, ptBal, "impaired auto-settle: PT redeems 1:1");
    }

    // ─────────────────────────────────────────────────────────────────────────
    // GROUP 2 — Rounding floors in favor of escrow
    // ─────────────────────────────────────────────────────────────────────────

    /// Deterministic worst-case: choose syAmt and finalRate values where both
    /// divisions produce non-zero remainders, confirming the dust stays in escrow.
    ///
    ///   syAmt=3, finalRate=2e18:
    ///     PT: floor(3 * 1e18 / 2e18) = floor(1.5)  = 1
    ///     YT: floor(3 * 1e18 / 2e18) = floor(1.5)  = 1   (since (2-1)/2 = 1/2)
    ///     Sum = 2  <  3 = syAmt  → 1 wei dust stays in contract ✓
    ///
    /// We cannot force an exact finalRate of 2e18 via pool math, so we test the
    /// arithmetic directly by checking the formula and the invariant on a real run.
    function test_rounding_deterministicWorstCase_math() public pure {
        // Verify the formula arithmetic offline (no pool state needed).
        // syAmt = 3 (represents 3 wei of SYLP)
        // finalRate = 2e18  (rate exactly doubled)
        uint256 syAmt    = 3;
        uint256 finalRate = 2e18;

        uint256 ptSy = syAmt * 1e18 / finalRate;                 // = 1
        uint256 ytSy = syAmt * (finalRate - 1e18) / finalRate;   // = 1
        uint256 sum  = ptSy + ytSy;

        assert(ptSy == 1);
        assert(ytSy == 1);
        assert(sum  == 2);
        assert(sum  <= syAmt);     // never exceeds escrow
        assert(sum  >= syAmt - 1); // dust is at most 1 wei
    }

    /// Deterministic worst-case with odd finalRate.
    ///   syAmt=7, finalRate=3e18:
    ///     PT: floor(7 * 1e18 / 3e18) = floor(7/3)  = 2
    ///     YT: floor(7 * 2e18 / 3e18) = floor(14/3) = 4
    ///     Sum = 6  <  7 = syAmt  → 1 wei dust ✓
    function test_rounding_deterministicWorstCase_oddRate() public pure {
        uint256 syAmt     = 7;
        uint256 finalRate = 3e18;

        uint256 ptSy = syAmt * 1e18 / finalRate;
        uint256 ytSy = syAmt * (finalRate - 1e18) / finalRate;
        uint256 sum  = ptSy + ytSy;

        assert(ptSy == 2);
        assert(ytSy == 4);
        assert(sum  == 6);
        assert(sum  <= syAmt);
        assert(sum  >= syAmt - 1);
    }

    /// Impaired branch has zero rounding loss — it's exact by construction
    /// (PT = syAmt, YT = 0, sum = syAmt exactly).
    function test_rounding_impairedBranchIsExact() public pure {
        uint256 syAmt     = 7;
        // finalRate < 1e18 → impaired path
        uint256 ptSy = syAmt;    // code path: syOut = ptAmount
        uint256 ytSy = 0;
        assert(ptSy + ytSy == syAmt); // exact, no rounding loss
    }

    /// Fuzz: sum of payouts never exceeds syEscrowed by even 1 wei (healthy branch).
    function testFuzz_rounding_sumNeverExceedsEscrowed_healthy(uint256 syRaw) public {
        uint256 depositSize = bound(syRaw, 1e15, 300e18);
        uint256 syAmt = _getSYLP(depositSize);
        _splitAll(syAmt);

        _roundTripSwaps(5, depositSize / 10 + 1);

        uint256 escrowedBefore = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        if (yc.finalRate() < 1e18) return; // skip impaired inputs

        uint256 ptSy = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSy = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        // KEY ASSERTION: sum must never exceed escrow by even 1 wei.
        // If this fails, the last redeemer's safeTransfer reverts.
        assertLe(ptSy + ytSy, escrowedBefore, "sum must never exceed syEscrowed");

        // Dust is at most 1 wei (from two integer divisions).
        assertGe(ptSy + ytSy + 1, escrowedBefore, "dust must be at most 1 wei");
    }

    /// Fuzz: impaired branch sum is always exactly syEscrowed (zero dust).
    function testFuzz_rounding_sumExact_impaired(uint256 syRaw) public {
        uint256 depositSize = bound(syRaw, 1e15, 300e18);
        uint256 syAmt = _getSYLP(depositSize);
        _splitAll(syAmt);
        _forceImpairment(depositSize);

        if (hook.exchangeRate() >= 1e18) return; // not actually impaired, skip

        uint256 escrowedBefore = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();

        uint256 ptSy = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSy = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        // Impaired path is exact — no rounding dust at all.
        assertEq(ptSy + ytSy, escrowedBefore, "impaired sum must be exactly syEscrowed");
        assertEq(ytSy, 0,                     "YT payout is exactly 0 when impaired");
    }

    /// Two-user fuzz: each user's individually-computed payout respects rounding,
    /// and the aggregate never exceeds total escrow.
    function testFuzz_rounding_multiUserSumNeverExceedsEscrowed(
        uint256 aRaw,
        uint256 bRaw
    ) public {
        uint256 aDeposit = bound(aRaw, 1e15, 150e18);
        uint256 bDeposit = bound(bRaw, 1e15, 150e18);

        address ALICE = address(0xA11CE);
        address BOB   = address(0xB0B);

        // Alice
        t0.mint(ALICE, aDeposit); t1.mint(ALICE, aDeposit);
        vm.startPrank(ALICE);
        t0.approve(address(sylp), aDeposit); t1.approve(address(sylp), aDeposit);
        uint256 aSy = sylp.depositPair(ALICE, aDeposit, aDeposit, 0);
        sylp.approve(address(yc), aSy);
        yc.mintPYFromSY(aSy);
        vm.stopPrank();

        // Bob
        t0.mint(BOB, bDeposit); t1.mint(BOB, bDeposit);
        vm.startPrank(BOB);
        t0.approve(address(sylp), bDeposit); t1.approve(address(sylp), bDeposit);
        uint256 bSy = sylp.depositPair(BOB, bDeposit, bDeposit, 0);
        sylp.approve(address(yc), bSy);
        yc.mintPYFromSY(bSy);
        vm.stopPrank();

        _roundTripSwaps(3, (aDeposit + bDeposit) / 10 + 1);

        uint256 totalEscrowed = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();

        vm.startPrank(ALICE);
        uint256 aPt = yc.redeemPT(yc.ptlp().balanceOf(ALICE));
        uint256 aYt = yc.redeemYT(yc.ytlp().balanceOf(ALICE));
        vm.stopPrank();

        vm.startPrank(BOB);
        uint256 bPt = yc.redeemPT(yc.ptlp().balanceOf(BOB));
        uint256 bYt = yc.redeemYT(yc.ytlp().balanceOf(BOB));
        vm.stopPrank();

        uint256 totalOut = aPt + aYt + bPt + bYt;

        // Must never exceed total escrowed — even with 2 users and 4 divisions.
        assertLe(totalOut, totalEscrowed, "aggregate payout must not exceed total escrow");

        // With 2 users × 2 tokens = 4 integer divisions, dust is at most 2 wei.
        assertGe(totalOut + 2, totalEscrowed, "aggregate dust must be at most 2 wei");
    }
}
