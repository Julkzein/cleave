// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IFaucetToken {
    function mint(address to, uint256 amount) external;
}

/// @notice Demo-only contract that performs swaps against the hook pool to:
///         (a) generate trading fees so exchange rate grows above watermark, and
///         (b) create IL scenarios that freeze the watermark.
///         Self-funds by calling MockToken.mint — no user approval required.
contract SwapSimulator is IUnlockCallback {
    IPoolManager public immutable poolManager;
    PoolKey       public poolKey;
    address       public token0;
    address       public token1;

    struct SwapCallbackData {
        bool   zeroForOne;
        int256 amountSpecified;
    }

    constructor(
        IPoolManager _pm,
        PoolKey memory _key,
        address _token0,
        address _token1
    ) {
        poolManager = _pm;
        poolKey     = _key;
        token0      = _token0;
        token1      = _token1;
    }

    /// @notice Swap 5 token0 → token1. Generates small fees; likely pushes exchange rate above watermark.
    function simulateSmallSwap() external {
        uint256 amt = 5e18;
        IFaucetToken(token0).mint(address(this), amt);
        _doSwap(true, -int256(amt));
    }

    /// @notice Swap large amount in the chosen direction. Moves price significantly to demo IL / watermark freeze.
    function simulateLargeSwap(bool zeroForOne) external {
        uint256 amt = 50e18;
        IFaucetToken(zeroForOne ? token0 : token1).mint(address(this), amt);
        _doSwap(zeroForOne, -int256(amt));
    }

    function _doSwap(bool zeroForOne, int256 amountSpecified) internal {
        poolManager.unlock(abi.encode(SwapCallbackData({ zeroForOne: zeroForOne, amountSpecified: amountSpecified })));
    }

    // ── IUnlockCallback ───────────────────────────────────────────────────────
    function unlockCallback(bytes calldata rawData) external override returns (bytes memory) {
        require(msg.sender == address(poolManager), "only poolManager");
        SwapCallbackData memory d = abi.decode(rawData, (SwapCallbackData));

        BalanceDelta delta = poolManager.swap(
            poolKey,
            SwapParams({
                zeroForOne:        d.zeroForOne,
                amountSpecified:   d.amountSpecified,
                sqrtPriceLimitX96: d.zeroForOne
                    ? TickMath.MIN_SQRT_PRICE + 1
                    : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );

        int128 d0 = delta.amount0();
        int128 d1 = delta.amount1();

        // Settle debts (negative = we owe pool)
        if (d0 < 0) {
            poolManager.sync(poolKey.currency0);
            IERC20(token0).transfer(address(poolManager), uint256(uint128(-d0)));
            poolManager.settle();
        }
        if (d1 < 0) {
            poolManager.sync(poolKey.currency1);
            IERC20(token1).transfer(address(poolManager), uint256(uint128(-d1)));
            poolManager.settle();
        }
        // Collect credits (positive = pool owes us) — stays in this contract
        if (d0 > 0) poolManager.take(poolKey.currency0, address(this), uint256(uint128(d0)));
        if (d1 > 0) poolManager.take(poolKey.currency1, address(this), uint256(uint128(d1)));

        return abi.encode(delta);
    }
}
