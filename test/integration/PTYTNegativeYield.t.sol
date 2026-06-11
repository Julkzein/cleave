// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PoolSwapTest} from "v4-core/test/PoolSwapTest.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// @notice Negative-yield / IL-impairment scenarios for the PT/YT split.
///         A large unidirectional swap pushes the pool price far out of the
///         narrow tick range, causing the LP to be 100% token0 at a lower
///         price — IL drives finalRate below 1e18.
contract PTYTNegativeYieldTest is HookTestBase {
    SYLP          internal sylp;
    YieldContract internal yc;
    PoolSwapTest  internal swapRouter;
    MockERC20     internal t0;
    MockERC20     internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    uint256 constant DEPOSIT         = 1_000e18;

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

    function _setup_mintAndSplit(uint256 deposit) internal returns (uint256 syAmt) {
        t0.mint(address(this), deposit);
        t1.mint(address(this), deposit);
        t0.approve(address(sylp), deposit);
        t1.approve(address(sylp), deposit);
        syAmt = sylp.depositPair(address(this), deposit, deposit, 0);

        sylp.approve(address(yc), syAmt);
        yc.mintPYFromSY(syAmt);
    }

    /// @dev Blows through tick range with a 10× oversize swap; after this the LP
    ///      is 100% token0 and the price of token0 in token1 terms has collapsed.
    function _forceImpairment() internal {
        uint256 bigSwap = DEPOSIT * 10;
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

    // ── Tests ─────────────────────────────────────────────────────────────────

    /// @notice After IL-driven impairment: watermark ≥ currentRate (pre-existing invariant).
    function test_impaired_watermarkGeCurrentRate() public {
        _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        uint256 watermark   = hook.getWatermark();
        uint256 currentRate = hook.exchangeRate();
        assertGe(watermark, currentRate, "INVARIANT: watermark >= currentRate");
    }

    /// @notice finalRate < 1e18 after the large unidirectional swap.
    function test_impaired_finalRateBelowFace() public {
        _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        vm.warp(MATURITY);
        hook.settle();
        yc.settleAtMaturity();

        assertLt(yc.finalRate(), 1e18, "finalRate should be < 1e18 after heavy IL");
    }

    /// @notice YT redeems for 0 SYLP when impaired (no yield to distribute).
    function test_impaired_ytReturnsZero() public {
        uint256 syAmt = _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        vm.warp(MATURITY);
        hook.settle();

        uint256 ytBal = yc.ytlp().balanceOf(address(this));
        uint256 ytSyOut = yc.redeemYT(ytBal);

        assertEq(ytSyOut, 0, "YT must return 0 SYLP when impaired");
        assertEq(yc.ytlp().balanceOf(address(this)), 0, "YT fully burned");
    }

    /// @notice PT redeems for all 1 SYLP per PT when impaired (not the 1/finalRate fraction).
    function test_impaired_ptReceivesFullSYLP() public {
        uint256 syAmt = _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        vm.warp(MATURITY);
        hook.settle();

        uint256 ptBal   = yc.ptlp().balanceOf(address(this));
        uint256 ptSyOut = yc.redeemPT(ptBal);

        // Impaired: PT should get back 1 SYLP per PT (not 1e18/finalRate which would be > 1)
        assertEq(ptSyOut, ptBal, "impaired PT must return 1 SYLP per PT");
        assertEq(yc.ptlp().balanceOf(address(this)), 0, "PT fully burned");

        // syEscrowed should be 0 after full redemption (YT got 0, PT got all)
        assertEq(yc.syEscrowed(), 0, "syEscrowed must be 0 after impaired full redemption");

        // Sanity: PT received back 1 SYLP per PT (= syAmt total), which is worth < face in token1
        assertEq(ptSyOut, syAmt, "PT should receive exact initial syEscrowed");
        assertLt(yc.finalRate(), 1e18, "confirmed: finalRate was impaired");
    }

    /// @notice PT + YT sum equals syEscrowed even when impaired (invariant).
    function test_impaired_sumOfPayoutsEqualsSyEscrowed() public {
        uint256 syAmt = _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        uint256 escrowedBefore = yc.syEscrowed();
        assertEq(escrowedBefore, syAmt);

        vm.warp(MATURITY);
        hook.settle();

        uint256 ptSyOut = yc.redeemPT(yc.ptlp().balanceOf(address(this)));
        uint256 ytSyOut = yc.redeemYT(yc.ytlp().balanceOf(address(this)));

        assertEq(ptSyOut + ytSyOut, escrowedBefore, "PT + YT must equal syEscrowed in impaired path");
        assertEq(ytSyOut, 0, "YT payout must be 0 in impaired path");
    }

    /// @notice PT holder is impaired: the returned SYLP is worth < face (< 1 token1 per PT).
    ///         This verifies the SYLP can actually be redeemed (post-maturity) and that
    ///         the recovered token1 value is below what was originally deposited.
    function test_impaired_ptValueBelowFace() public {
        _setup_mintAndSplit(DEPOSIT);
        _forceImpairment();

        vm.warp(MATURITY);
        hook.settle();

        uint256 ptBal   = yc.ptlp().balanceOf(address(this));
        uint256 ptSyOut = yc.redeemPT(ptBal);

        // Redeem SYLP → tokens (two-step)
        uint256 t1Before = t1.balanceOf(address(this));
        sylp.redeem(address(this), ptSyOut, address(t1), 0, false);
        uint256 t1Received = t1.balanceOf(address(this)) - t1Before;

        // PT is impaired: recovered token1 value < ptBal (the "face" in token1 at 1e18 rate)
        // (This is the impairment — the LP lost value due to IL)
        assertLt(t1Received, ptBal, "impaired PT must recover < face value in token1");
    }
}
