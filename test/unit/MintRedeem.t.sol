// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";

contract MintRedeemTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant USER = address(0xBEEF);

    // Sorted token references set in setUp
    MockERC20 public token0;
    MockERC20 public token1;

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
    }

    function test_mintSY_mintsPositiveSY() public {
        uint256 amt = 100e18;
        token0.mint(address(this), amt);
        token1.mint(address(this), amt);
        token0.approve(address(hook), amt);
        token1.approve(address(hook), amt);

        (uint256 syOut, uint128 liqAdded) = hook.mintSY(amt, amt, address(this));
        assertGt(syOut, 0, "syOut > 0");
        assertGt(liqAdded, 0, "liquidityAdded > 0");
        assertEq(hook.totalSYSupply(), syOut);
    }

    function test_mintSY_revertsWhenNotWrapper() public {
        vm.prank(USER);
        vm.expectRevert();
        hook.mintSY(1e18, 1e18, USER);
    }

    function test_mintSY_revertsWhenMatured() public {
        vm.warp(hook.maturity() + 1);
        hook.settle();
        vm.expectRevert();
        hook.mintSY(1e18, 1e18, address(this));
    }

    function test_mintSY_secondMintPreservesRate() public {
        uint256 amt = 100e18;
        token0.mint(address(this), amt * 2);
        token1.mint(address(this), amt * 2);
        token0.approve(address(hook), amt * 2);
        token1.approve(address(hook), amt * 2);

        (uint256 sy1,) = hook.mintSY(amt, amt, address(this));
        uint256 rate1 = hook.exchangeRate();
        (uint256 sy2,) = hook.mintSY(amt, amt, address(this));
        uint256 rate2 = hook.exchangeRate();

        assertApproxEqRel(rate1, rate2, 0.005e18, "rate unchanged after second mint");
        assertApproxEqRel(sy1, sy2, 0.005e18, "equal deposits => equal SY");
    }

    function test_settle_revertsBeforeMaturity() public {
        vm.expectRevert();
        hook.settle();
    }

    function test_settle_succeedsAtMaturity() public {
        vm.warp(hook.maturity());
        hook.settle();
        assertTrue(hook.matured());
    }

    function test_redeemSY_revertsBeforeMaturity() public {
        uint256 amt = 100e18;
        token0.mint(address(this), amt);
        token1.mint(address(this), amt);
        token0.approve(address(hook), amt);
        token1.approve(address(hook), amt);
        (uint256 syOut,) = hook.mintSY(amt, amt, address(this));
        vm.expectRevert();
        hook.redeemSY(syOut, address(this));
    }

    function test_redeemSY_returnsTokensAfterMaturity() public {
        uint256 amt = 100e18;
        token0.mint(address(this), amt);
        token1.mint(address(this), amt);
        token0.approve(address(hook), amt);
        token1.approve(address(hook), amt);
        (uint256 syOut,) = hook.mintSY(amt, amt, address(this));

        vm.warp(hook.maturity());
        hook.settle();

        uint256 b0 = token0.balanceOf(address(this));
        uint256 b1 = token1.balanceOf(address(this));
        hook.redeemSY(syOut, address(this));
        assertGt(
            token0.balanceOf(address(this)) + token1.balanceOf(address(this)),
            b0 + b1,
            "must receive tokens back"
        );
        assertEq(hook.totalSYSupply(), 0);
        assertEq(hook.liquidityOwned(), 0);
    }
}
