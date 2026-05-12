// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";

contract HookPermissions is HookTestBase {
    /// @notice Verifies that getHookPermissions() returns the exact booleans we expect
    function test_hookFlagsMatchExpected() public view {
        Hooks.Permissions memory p = hook.getHookPermissions();

        assertTrue(p.beforeInitialize,               "beforeInitialize should be true");
        assertTrue(p.afterInitialize,                "afterInitialize should be true");
        assertTrue(p.beforeAddLiquidity,             "beforeAddLiquidity should be true");
        assertFalse(p.afterAddLiquidity,             "afterAddLiquidity should be false");
        assertTrue(p.beforeRemoveLiquidity,          "beforeRemoveLiquidity should be true");
        assertFalse(p.afterRemoveLiquidity,          "afterRemoveLiquidity should be false");
        assertFalse(p.beforeSwap,                    "beforeSwap should be false");
        assertTrue(p.afterSwap,                      "afterSwap should be true");
        assertFalse(p.beforeDonate,                  "beforeDonate should be false");
        assertFalse(p.afterDonate,                   "afterDonate should be false");
        assertFalse(p.beforeSwapReturnDelta,         "beforeSwapReturnDelta should be false");
        assertFalse(p.afterSwapReturnDelta,          "afterSwapReturnDelta should be false");
        assertFalse(p.afterAddLiquidityReturnDelta,  "afterAddLiquidityReturnDelta should be false");
        assertFalse(p.afterRemoveLiquidityReturnDelta, "afterRemoveLiquidityReturnDelta should be false");
    }

    /// @notice Verifies that the hook address encodes the expected permission bits
    function test_hookAddressEncodesCorrectFlags() public view {
        uint160 addrBits = uint160(address(hook));
        assertEq(
            addrBits & HOOK_FLAGS,
            HOOK_FLAGS,
            "hook address must encode all expected permission flags"
        );
    }
}
