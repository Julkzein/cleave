// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";

contract ExchangeRateTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE);
    }

    function test_exchangeRate_initiallyOneE18WhenNoSupply() public view {
        assertEq(hook.exchangeRate(), 1e18);
    }

    function test_exchangeRate_alwaysPositive() public view {
        assertGt(hook.exchangeRate(), 0);
    }
}
