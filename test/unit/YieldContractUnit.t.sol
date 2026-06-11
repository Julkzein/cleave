// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PTLP} from "../../src/PTLP.sol";
import {YTLP} from "../../src/YTLP.sol";

contract YieldContractUnitTest is HookTestBase {
    SYLP          internal sylp;
    YieldContract internal yc;
    MockERC20     internal t0;
    MockERC20     internal t1;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    uint256 constant DEPOSIT         = 100e18;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);

        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
        yc = new YieldContract(address(sylp), address(hook));

        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());

        // Give this contract SYLP so we can test YieldContract functions
        _mintSYLP(address(this), DEPOSIT);
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _mintSYLP(address to, uint256 amt) internal {
        t0.mint(to, amt);
        t1.mint(to, amt);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        sylp.depositPair(to, amt, amt, 0);
    }

    // ── Construction ──────────────────────────────────────────────────────────

    function test_constructor_deploysPTLPandYTLP() public view {
        assertNotEq(address(yc.ptlp()), address(0));
        assertNotEq(address(yc.ytlp()), address(0));
        assertEq(yc.ptlp().yieldContract(), address(yc));
        assertEq(yc.ytlp().yieldContract(), address(yc));
        assertEq(yc.ytlp().sylp(), address(sylp));
    }

    function test_constructor_initialStateIsUnSettled() public view {
        assertFalse(yc.settled());
        assertEq(yc.syEscrowed(), 0);
        assertEq(yc.finalRate(), 0);
    }

    // ── mintPYFromSY ──────────────────────────────────────────────────────────

    function test_mintPYFromSY_mintsEqualPTandYT() public {
        uint256 amt = 10e18;
        sylp.approve(address(yc), amt);

        (uint256 ptOut, uint256 ytOut) = yc.mintPYFromSY(amt);

        assertEq(ptOut, amt);
        assertEq(ytOut, amt);
        assertEq(yc.ptlp().balanceOf(address(this)), amt);
        assertEq(yc.ytlp().balanceOf(address(this)), amt);
        assertEq(yc.syEscrowed(), amt);
        assertEq(sylp.balanceOf(address(yc)), amt);
    }

    function test_mintPYFromSY_invariantHolds() public {
        uint256 amt = 10e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        assertEq(yc.syEscrowed(), yc.ptlp().totalSupply());
        assertEq(yc.syEscrowed(), yc.ytlp().totalSupply());
    }

    function test_mintPYFromSY_revertsOnZero() public {
        vm.expectRevert(YieldContract.ZeroAmount.selector);
        yc.mintPYFromSY(0);
    }

    function test_mintPYFromSY_revertsAfterMaturity() public {
        vm.warp(hook.maturity());
        hook.settle();

        sylp.approve(address(yc), 1e18);
        vm.expectRevert(YieldContract.AlreadyMatured.selector);
        yc.mintPYFromSY(1e18);
    }

    // ── redeemPYToSY ──────────────────────────────────────────────────────────

    function test_redeemPYToSY_returnsExactSYLP() public {
        uint256 amt = 10e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        uint256 sylpBefore = sylp.balanceOf(address(this));
        uint256 syOut = yc.redeemPYToSY(amt);

        assertEq(syOut, amt);
        assertEq(sylp.balanceOf(address(this)), sylpBefore + amt);
        assertEq(yc.ptlp().balanceOf(address(this)), 0);
        assertEq(yc.ytlp().balanceOf(address(this)), 0);
        assertEq(yc.syEscrowed(), 0);
    }

    function test_redeemPYToSY_revertsOnZero() public {
        vm.expectRevert(YieldContract.ZeroAmount.selector);
        yc.redeemPYToSY(0);
    }

    function test_redeemPYToSY_revertsAfterMaturity() public {
        uint256 amt = 5e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        vm.warp(hook.maturity());
        hook.settle();

        vm.expectRevert(YieldContract.AlreadyMatured.selector);
        yc.redeemPYToSY(amt);
    }

    // ── settleAtMaturity ──────────────────────────────────────────────────────

    function test_settleAtMaturity_revertsBeforeMaturity() public {
        vm.expectRevert(YieldContract.NotMatured.selector);
        yc.settleAtMaturity();
    }

    function test_settleAtMaturity_succeedsAfterMaturity() public {
        vm.warp(hook.maturity());
        hook.settle();

        yc.settleAtMaturity();

        assertTrue(yc.settled());
        assertGt(yc.finalRate(), 0);
        assertGt(yc.finalYieldIndex(), 0);
    }

    function test_settleAtMaturity_idempotent() public {
        vm.warp(hook.maturity());
        hook.settle();

        yc.settleAtMaturity();
        // Calling again must not revert (internal _settle returns early if settled)
        yc.settleAtMaturity();
        assertTrue(yc.settled());
    }

    // ── redeemPT reverts before maturity ─────────────────────────────────────

    function test_redeemPT_revertsBeforeMaturity() public {
        uint256 amt = 5e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        vm.expectRevert(YieldContract.NotMatured.selector);
        yc.redeemPT(amt);
    }

    // ── YTLP accumulator wires into SYLP.yieldIndex ───────────────────────────

    function test_ytlp_userYieldIndexInitialisedOnMint() public {
        uint256 amt = 5e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        // userYieldIndex should equal current sylp.yieldIndex (no retroactive yield)
        assertEq(yc.ytlp().userYieldIndex(address(this)), sylp.yieldIndex());
    }

    function test_ytlp_accruedYieldViewIsNonNegative() public {
        uint256 amt = 5e18;
        sylp.approve(address(yc), amt);
        yc.mintPYFromSY(amt);

        // No swaps yet; accrued yield should be zero
        assertEq(yc.ytlp().accruedYield(address(this)), 0);
    }
}
