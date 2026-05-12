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

contract PendleLPHook is BaseHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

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

    function exchangeRate() external pure returns (uint256) { return 1e18; } // stub
    function getWatermark() external view returns (uint256) { return watermarkRate; }
    function updateYieldIndex(uint256) external {} // stub — called by afterSwap later
}
