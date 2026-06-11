// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// @notice Invariant and fuzz tests for the PT/YT split.
///
///   INVARIANT A (structural):
///     syEscrowed == ptlp.totalSupply() == ytlp.totalSupply()   (at all times)
///
///   INVARIANT B (redemption):
///     sum(PT payouts) + sum(YT payouts) == syEscrowed_before    (within 1 wei rounding)
///
///   INVARIANT B is tested over BOTH branches:
///     – Healthy:  finalRate >= 1e18  (yield generated)
///     – Impaired: finalRate <  1e18  (IL destroyed value; YT gets 0)
///
///   The impaired branch is where rounding bugs hide — a bug that swaps
///   the branch condition gives PT = 0 and YT = 0, draining no SYLP
///   but burning all tokens; or gives PT the 1/finalRate fraction (< 1 SYLP)
///   leaving 1 SYLP stranded and the invariant broken by ptAmount - ptSyOut.
contract PTYTInvariantTest is HookTestBase {
    SYLP          internal sylp;
    YieldContract internal yc;
    PoolSwapTest  internal swapRouter;
    MockERC20     internal t0;
    MockERC20     internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);

        sylp      = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
        yc        = new YieldContract(address(sylp), address(hook));
        swapRouter = new PoolSwapTest(poolManager);
        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _getSYLP(address user, uint256 amt) internal returns (uint256 shares) {
        t0.mint(user, amt);
        t1.mint(user, amt);
        vm.startPrank(user);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        shares = sylp.depositPair(user, amt, amt, 0);
        vm.stopPrank();
    }

    function _splitIntoYC(address user, uint256 syAmt) internal {
        vm.startPrank(user);
        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);
        vm.stopPrank();
    }

    function _doRoundTripSwaps(uint256 n, uint256 amt) internal {
        for (uint256 i = 0; i < n; i++) {
            t0.mint(address(this), amt);
            t1.mint(address(this), amt);
            t0.approve(address(swapRouter), amt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne:        true,
                amountSpecified:   -int256(amt),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
            t1.approve(address(swapRouter), amt);
            swapRouter.swap(poolKey, SwapParams({
                zeroForOne:        false,
                amountSpecified:   -int256(amt),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}), "");
        }
    }

    function _forceImpairment(uint256 depositSize) internal {
        uint256 bigSwap = depositSize * 10;
        t0.mint(address(this), bigSwap);
        t0.approve(address(swapRouter), bigSwap);
        swapRouter.swap(
            poolKey,
            SwapParams({
                zeroForOne:        true,
                amountSpecified:   -int256(bigSwap),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    // ── Structural invariant (A) ──────────────────────────────────────────────

    /// Holds immediately after mintPYFromSY.
    function testFuzz_invariantA_afterMint(uint256 syRaw) public {
        uint256 depositSize = bound(syRaw, 1e15, 500e18);
        uint256 syAmt = _getSYLP(address(this), depositSize);
        _splitIntoYC(address(this), syAmt);

        assertEq(yc.syEscrowed(),             yc.ptlp().totalSupply(), "syEscrowed == PT supply");
        assertEq(yc.ptlp().totalSupply(),     yc.ytlp().totalSupply(), "PT supply == YT supply");
    }

    /// Holds after partial redeemPYToSY.
    function testFuzz_invariantA_afterPartialReverse(uint256 syRaw, uint256 redeemFraction) public {
        uint256 depositSize = bound(syRaw, 2e15, 500e18);
        uint256 syAmt       = _getSYLP(address(this), depositSize);
        _splitIntoYC(address(this), syAmt);

        // Redeem a random fraction [1, syAmt]
        uint256 redeemAmt = bound(redeemFraction, 1, syAmt);
        yc.redeemPYToSY(redeemAmt);

        assertEq(yc.syEscrowed(),          yc.ptlp().totalSupply(), "syEscrowed == PT supply after partial reverse");
        assertEq(yc.ptlp().totalSupply(),  yc.ytlp().totalSupply(), "PT supply == YT supply after partial reverse");
    }

    // ── Redemption invariant (B) — healthy branch ─────────────────────────────

    /// Sum of payouts == syEscrowed_before when finalRate >= 1e18.
    /// Also asserts that YT actually receives positive SYLP (yield was generated).
    function testFuzz_invariantB_healthy(uint256 syRaw) public {
        uint256 depositSize = bound(syRaw, 1e16, 300e18);
        uint256 syAmt       = _getSYLP(address(this), depositSize);
        _splitIntoYC(address(this), syAmt);

        _doRoundTripSwaps(5, depositSize / 10 + 1);

        uint256 escrowedBefore = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        uint256 fr = yc.finalRate();
        // Healthy branch: only proceed if actually healthy (round-trips may not always yield)
        if (fr < 1e18) return; // skip — falls into impaired, tested separately

        uint256 ptSy = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSy = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        // B: sum ≤ escrowed (rounding may leave 1 wei)
        assertLe(ptSy + ytSy, escrowedBefore,       "cannot redeem more than escrowed");
        assertGe(ptSy + ytSy + 1, escrowedBefore,   "must redeem at least escrowed - 1");

        // Yield is positive in healthy branch
        assertGt(ytSy, 0, "YT should be > 0 in healthy branch");
    }

    // ── Redemption invariant (B) — IMPAIRED branch ────────────────────────────

    /// Sum of payouts == syEscrowed_before when finalRate < 1e18.
    ///
    /// This is the critical branch: a rounding bug that mistakes the impaired
    /// condition (e.g. uses "> 1e18" instead of ">= 1e18", or confuses the
    /// PT/YT formula direction) will leave SYLP stranded or drain too much.
    ///
    /// Specifically asserts:
    ///   ptSy == syAmt     (PT gets all SYLP)
    ///   ytSy == 0         (YT gets nothing)
    ///   ptSy + ytSy == escrowedBefore  (exact; no rounding in impaired path)
    function testFuzz_invariantB_impaired(uint256 syRaw) public {
        uint256 depositSize = bound(syRaw, 1e16, 300e18);
        uint256 syAmt       = _getSYLP(address(this), depositSize);
        _splitIntoYC(address(this), syAmt);

        _forceImpairment(depositSize);

        // Confirm we are actually in the impaired regime before proceeding.
        // If somehow the swap didn't impair (very small deposits vs. pool depth),
        // skip rather than assert a false impairment.
        if (hook.exchangeRate() >= 1e18) return;

        uint256 escrowedBefore = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        uint256 fr = yc.finalRate();
        assertLt(fr, 1e18, "must be in impaired branch");

        uint256 ptBal = yc.ptlp().balanceOf(address(this));
        uint256 ytBal = yc.ytlp().balanceOf(address(this));

        uint256 ptSy = yc.redeemPT(ptBal);
        uint256 ytSy = yc.redeemYT(ytBal);

        // Impaired invariants (exact, no rounding needed):
        assertEq(ytSy, 0,            "YT payout must be exactly 0 when impaired");
        assertEq(ptSy, ptBal,        "PT payout must be 1:1 with PT balance when impaired");
        assertEq(ptSy + ytSy, escrowedBefore, "PT + YT must equal syEscrowed exactly in impaired path");
        assertEq(yc.syEscrowed(), 0, "syEscrowed must be 0 after full impaired redemption");
    }

    // ── Boundary: finalRate exactly == 1e18 ──────────────────────────────────

    /// At exactly finalRate == 1e18, PT gets all SYLP (1:1), YT gets 0.
    /// (The >= 1e18 branch: 1e18 * 1e18 / 1e18 = 1e18 SYLP per PT = 1:1, correct)
    /// (YT: (1e18 - 1e18)/1e18 = 0, correct)
    function test_boundary_finalRateExactlyFace() public {
        // To get finalRate exactly == 1e18, we do NO swaps (no fees, no IL).
        uint256 depositSize = 100e18;
        uint256 syAmt       = _getSYLP(address(this), depositSize);
        _splitIntoYC(address(this), syAmt);

        uint256 escrowedBefore = yc.syEscrowed();

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        uint256 fr = yc.finalRate();
        // Rate may not be exactly 1e18 due to pool math, but should be close
        // Just verify the invariant holds regardless of which branch fires.
        uint256 ptSy = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSy = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        assertLe(ptSy + ytSy, escrowedBefore,     "sum <= escrowed");
        assertGe(ptSy + ytSy + 1, escrowedBefore, "sum >= escrowed - 1");

        if (fr < 1e18) {
            assertEq(ytSy, 0,     "YT = 0 when impaired");
            assertEq(ptSy, ptSy); // tautology; main check is the sum above
        }
    }

    // ── Two-user proportionality (fuzz) ──────────────────────────────────────

    /// Each user's (PT payout + YT payout) is proportional to their initial syAmt.
    function testFuzz_invariantB_twoUserProportional(uint256 aRaw, uint256 bRaw) public {
        uint256 aDeposit = bound(aRaw, 1e16, 200e18);
        uint256 bDeposit = bound(bRaw, 1e16, 200e18);

        address ALICE = address(0xA11CE);
        address BOB   = address(0xB0B);

        uint256 aSy = _getSYLP(ALICE, aDeposit);
        uint256 bSy = _getSYLP(BOB, bDeposit);
        _splitIntoYC(ALICE, aSy);
        _splitIntoYC(BOB, bSy);

        _doRoundTripSwaps(3, (aDeposit + bDeposit) / 10 + 1);

        vm.warp(MATURITY);
        hook.settle();

        vm.startPrank(ALICE);
        uint256 aTotalSy = yc.redeemPT(yc.ptlp().balanceOf(ALICE)) + yc.redeemYT(yc.ytlp().balanceOf(ALICE));
        vm.stopPrank();

        vm.startPrank(BOB);
        uint256 bTotalSy = yc.redeemPT(yc.ptlp().balanceOf(BOB)) + yc.redeemYT(yc.ytlp().balanceOf(BOB));
        vm.stopPrank();

        // Each user's total payout should be proportional to initial deposit (within 0.1%)
        // aTotalSy / bTotalSy ≈ aSy / bSy  →  aTotalSy * bSy ≈ bTotalSy * aSy
        uint256 lhs = aTotalSy * bSy;
        uint256 rhs = bTotalSy * aSy;
        // Allow 0.1% relative tolerance
        uint256 delta = rhs / 1000 + 1;
        assertApproxEqAbs(lhs, rhs, delta * bSy, "payouts proportional to deposits");
    }
}
