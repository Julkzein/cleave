// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";

contract YieldIndexTest is HookTestBase {
    SYLP    internal sylp;
    MockERC20 internal t0; // currency0 token (sorted)
    MockERC20 internal t1; // currency1 token (sorted, = accountingAsset)

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);

        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));

        // Resolve sorted token references via the hook
        t0 = MockERC20(hook.token0());
        t1 = MockERC20(hook.token1());
    }

    function test_sylp_exchangeRateDelegatesToHook() public view {
        assertEq(sylp.exchangeRate(), hook.exchangeRate());
    }

    function test_sylp_initialYieldIndexIsOneE18() public view {
        assertEq(sylp.yieldIndex(), 1e18);
    }

    function test_sylp_depositPairMintsSYLP() public {
        uint256 amt = 100e18;
        t0.mint(address(this), amt);
        t1.mint(address(this), amt);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);

        uint256 shares = sylp.depositPair(address(this), amt, amt, 0);
        assertGt(shares, 0, "depositPair must mint shares");
        assertEq(sylp.balanceOf(address(this)), shares);
    }

    function test_sylp_redeemRevertsBeforeMaturity() public {
        uint256 amt = 100e18;
        t0.mint(address(this), amt);
        t1.mint(address(this), amt);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        sylp.depositPair(address(this), amt, amt, 0);

        vm.expectRevert();
        sylp.redeem(address(this), 1, address(t1), 0, false);
    }

    function test_sylp_redeemAfterMaturity() public {
        uint256 amt = 100e18;
        t0.mint(address(this), amt);
        t1.mint(address(this), amt);
        t0.approve(address(sylp), amt);
        t1.approve(address(sylp), amt);
        uint256 shares = sylp.depositPair(address(this), amt, amt, 0);

        vm.warp(hook.maturity());
        hook.settle();

        uint256 b0 = t0.balanceOf(address(this));
        uint256 b1 = t1.balanceOf(address(this));
        sylp.redeem(address(this), shares, address(t1), 0, false);

        assertGt(
            t0.balanceOf(address(this)) + t1.balanceOf(address(this)),
            b0 + b1,
            "must receive tokens back"
        );
        assertEq(sylp.totalSupply(), 0);
    }
}
