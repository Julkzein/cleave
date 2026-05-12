// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "./base/BaseHook.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core-test/utils/LiquidityAmounts.sol";

contract PendleLPHook is BaseHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;

    // ── Immutable market parameters ──────────────────────────────────────────
    uint256 public immutable maturity;
    int24   public immutable tickLower;
    int24   public immutable tickUpper;
    address public immutable accountingAsset; // must equal token1

    // ── Lifecycle ─────────────────────────────────────────────────────────────
    bool    public matured;
    address public syWrapper;

    // ── Pool identity (set in afterInitialize) ────────────────────────────────
    PoolKey public poolKey;
    PoolId  public poolId;

    // ── Position accounting ───────────────────────────────────────────────────
    uint128 public liquidityOwned;
    uint256 public totalSYSupply;

    // ── Collected fees (from modifyLiquidity callbacks) ───────────────────────
    uint256 public collectedFee0;
    uint256 public collectedFee1;

    // ── Watermark ─────────────────────────────────────────────────────────────
    uint256 public watermarkRate;

    // ── Events ────────────────────────────────────────────────────────────────
    event ExchangeRateUpdated(uint256 newRate, uint256 watermark);
    event SYMinted(address indexed to, uint128 liquidityAdded, uint256 syOut);
    event SYBurned(address indexed from, uint128 liquidityRemoved, uint256 syIn);
    event Matured(uint256 finalRate, uint256 finalWatermark);

    // ── Errors ────────────────────────────────────────────────────────────────
    error ExternalLiquidityBlocked();
    error MarketMatured();
    error NotMatured();
    error OnlyWrapper();
    error WrongPool();
    error AlreadySet();
    error AlreadyMatured();

    constructor(
        IPoolManager _poolManager,
        uint256 _maturity,
        int24   _tickLower,
        int24   _tickUpper,
        address _accountingAsset
    ) BaseHook(_poolManager) {
        maturity        = _maturity;
        tickLower       = _tickLower;
        tickUpper       = _tickUpper;
        accountingAsset = _accountingAsset;
        // Validate hook address encodes correct flags
        Hooks.validateHookPermissions(IHooks(address(this)), getHookPermissions());
    }

    // ── Hook permissions ──────────────────────────────────────────────────────
    function getHookPermissions() public pure returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize:               true,
            afterInitialize:                true,
            beforeAddLiquidity:             true,
            afterAddLiquidity:              false,
            beforeRemoveLiquidity:          true,
            afterRemoveLiquidity:           false,
            beforeSwap:                     false,
            afterSwap:                      true,
            beforeDonate:                   false,
            afterDonate:                    false,
            beforeSwapReturnDelta:          false,
            afterSwapReturnDelta:           false,
            afterAddLiquidityReturnDelta:   false,
            afterRemoveLiquidityReturnDelta:false
        });
    }

    // ── Callbacks (stubs — bodies filled in later tasks) ─────────────────────
    function beforeInitialize(address, PoolKey calldata _key, uint160)
        external
        override
        onlyPoolManager
        returns (bytes4)
    {
        if (Currency.unwrap(_key.currency1) != accountingAsset) revert WrongPool();
        return IHooks.beforeInitialize.selector;
    }

    function afterInitialize(address, PoolKey calldata _key, uint160, int24)
        external
        override
        onlyPoolManager
        returns (bytes4)
    {
        poolKey = _key;
        poolId  = _key.toId();
        watermarkRate = 1e18;
        return IHooks.afterInitialize.selector;
    }

    function beforeAddLiquidity(
        address sender,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert ExternalLiquidityBlocked();
        if (matured) revert MarketMatured();
        return IHooks.beforeAddLiquidity.selector;
    }

    function beforeRemoveLiquidity(
        address sender,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert ExternalLiquidityBlocked();
        return IHooks.beforeRemoveLiquidity.selector;
    }

    function afterSwap(
        address,
        PoolKey calldata,
        SwapParams calldata,
        BalanceDelta,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4, int128) {
        return (IHooks.afterSwap.selector, 0);
    }

    // ── unlockCallback stub ───────────────────────────────────────────────────
    function unlockCallback(bytes calldata) external override returns (bytes memory) {
        require(msg.sender == address(poolManager));
        return "";
    }

    // ── Accessors for SYLP wrapper ────────────────────────────────────────────
    function token0() external view returns (address) { return Currency.unwrap(poolKey.currency0); }
    function token1() external view returns (address) { return Currency.unwrap(poolKey.currency1); }

    function setSYWrapper(address _wrapper) external {
        if (syWrapper != address(0)) revert AlreadySet();
        syWrapper = _wrapper;
    }

    // ── Internal helpers ──────────────────────────────────────────────────────
    function _computePendingFees() internal view returns (uint256 pending0, uint256 pending1) {
        if (liquidityOwned == 0) return (0, 0);
        (uint256 fgInside0, uint256 fgInside1) = poolManager.getFeeGrowthInside(poolId, tickLower, tickUpper);
        (, uint256 fgLast0, uint256 fgLast1) = poolManager.getPositionInfo(poolId, address(this), tickLower, tickUpper, bytes32(0));
        pending0 = FullMath.mulDiv(fgInside0 - fgLast0, liquidityOwned, FixedPoint128.Q128);
        pending1 = FullMath.mulDiv(fgInside1 - fgLast1, liquidityOwned, FixedPoint128.Q128);
    }

    function _computeSYExchangeRate() internal view returns (uint256) {
        if (totalSYSupply == 0) return 1e18;
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
        (uint256 amount0, uint256 amount1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            liquidityOwned
        );
        (uint256 pending0, uint256 pending1) = _computePendingFees();
        amount0 += collectedFee0 + pending0;
        amount1 += collectedFee1 + pending1;
        uint256 amount0InToken1 = FullMath.mulDiv(FullMath.mulDiv(amount0, sqrtPriceX96, 1 << 96), sqrtPriceX96, 1 << 96);
        uint256 lpValueInToken1 = amount0InToken1 + amount1;
        return FullMath.mulDiv(lpValueInToken1, 1e18, totalSYSupply);
    }

    function exchangeRate() external view returns (uint256) {
        return _computeSYExchangeRate();
    }

    function getWatermark() external view returns (uint256) { return watermarkRate; }
    function updateYieldIndex(uint256) external {} // stub — called by afterSwap later
}
