// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase, MockERC20} from "../utils/HookTestBase.sol";

contract WatermarkTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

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

        uint256 amt = 1000e18;
        token0.mint(address(this), amt);
        token1.mint(address(this), amt);
        token0.approve(address(hook), amt);
        token1.approve(address(hook), amt);
        hook.mintSY(amt, amt, address(this));
    }

    // This contract acts as syWrapper — must implement updateYieldIndex
    function updateYieldIndex(uint256) external {}

    function test_watermark_initiallyOneE18() public view {
        assertEq(hook.getWatermark(), 1e18);
    }

    function test_pokeWatermark_doesNotDecrease() public {
        uint256 before = hook.getWatermark();
        hook.pokeWatermark();
        assertGe(hook.getWatermark(), before);
    }
}
