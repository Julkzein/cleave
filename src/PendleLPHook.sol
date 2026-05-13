// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "./base/BaseHook.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta} from "v4-core/types/BeforeSwapDelta.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {LiquidityAmounts} from "v4-core-test/utils/LiquidityAmounts.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IPendleLPHookInternal {
    function updateYieldIndex(uint256 newRate) external;
}

contract PendleLPHook is BaseHook, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;
    using BalanceDeltaLibrary for BalanceDelta;
    using SafeERC20 for IERC20;

    // ── Unlock callback dispatch ──────────────────────────────────────────────
    enum CallbackAction { ADD_LIQUIDITY, REMOVE_LIQUIDITY }

    struct CallbackData {
        CallbackAction action;
        uint128        liquidity;
        address        counterparty;
    }

    // ── Immutable market parameters ──────────────────────────────────────────
    uint256 public immutable maturity;
    int24   public immutable tickLower;
    int24   public immutable tickUpper;
    address public immutable accountingAsset; // must equal token1

    // ── Lifecycle ─────────────────────────────────────────────────────────────
    bool    public matured;
    address public syWrapper;
    address public immutable deployer;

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
    error OnlyDeployer();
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
        deployer        = msg.sender;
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
        if (totalSYSupply == 0) return (IHooks.afterSwap.selector, 0);
        uint256 currentRate = _computeSYExchangeRate();
        if (currentRate > watermarkRate) {
            watermarkRate = currentRate;
            if (syWrapper != address(0)) {
                // Notify wrapper — ignore failures (wrapper may not be set yet)
                try IPendleLPHookInternal(syWrapper).updateYieldIndex(currentRate) {} catch {}
            }
            emit ExchangeRateUpdated(currentRate, currentRate);
        }
        return (IHooks.afterSwap.selector, 0);
    }

    function pokeWatermark() external {
        if (totalSYSupply == 0) return;
        uint256 currentRate = _computeSYExchangeRate();
        if (currentRate > watermarkRate) {
            watermarkRate = currentRate;
            if (syWrapper != address(0)) {
                try IPendleLPHookInternal(syWrapper).updateYieldIndex(currentRate) {} catch {}
            }
            emit ExchangeRateUpdated(currentRate, currentRate);
        }
    }

    // ── unlockCallback ────────────────────────────────────────────────────────
    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        require(msg.sender == address(poolManager));
        CallbackData memory params = abi.decode(data, (CallbackData));
        if (params.action == CallbackAction.ADD_LIQUIDITY) {
            return _handleAddLiquidity(params);
        } else {
            return _handleRemoveLiquidity(params);
        }
    }

    function _handleAddLiquidity(CallbackData memory params) internal returns (bytes memory) {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            poolKey,
            ModifyLiquidityParams({
                tickLower:      tickLower,
                tickUpper:      tickUpper,
                liquidityDelta: int256(uint256(params.liquidity)),
                salt:           bytes32(0)
            }),
            ""
        );
        // Collect fee tokens explicitly; then settle the principal (callerDelta minus the fees
        // that were already credited inside callerDelta = principalDelta + feesAccrued).
        _collectFeesFromDelta(feesAccrued);

        // After _collectFeesFromDelta the outstanding delta per currency is:
        //   callerDelta[i] - feesAccrued[i]  = principalDelta[i]  (always ≤ 0 for add-liq)
        int256 principal0 = int256(callerDelta.amount0()) - int256(int128(feesAccrued.amount0()));
        int256 principal1 = int256(callerDelta.amount1()) - int256(int128(feesAccrued.amount1()));

        if (principal0 < 0) {
            uint256 owed = uint256(-principal0);
            poolManager.sync(poolKey.currency0);
            IERC20(Currency.unwrap(poolKey.currency0)).safeTransfer(address(poolManager), owed);
            poolManager.settle();
        }
        if (principal1 < 0) {
            uint256 owed = uint256(-principal1);
            poolManager.sync(poolKey.currency1);
            IERC20(Currency.unwrap(poolKey.currency1)).safeTransfer(address(poolManager), owed);
            poolManager.settle();
        }
        // Return the principal (what was actually spent from depositor's tokens),
        // not callerDelta (which is net of collected fees).
        return abi.encode(principal0, principal1);
    }

    function _handleRemoveLiquidity(CallbackData memory params) internal returns (bytes memory) {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            poolKey,
            ModifyLiquidityParams({
                tickLower:      tickLower,
                tickUpper:      tickUpper,
                liquidityDelta: -int256(uint256(params.liquidity)),
                salt:           bytes32(0)
            }),
            ""
        );
        // callerDelta = principalDelta + feesAccrued (already combined by PoolManager).
        // Take the full callerDelta (principal + fees) so that delta = 0 after taking.
        // Track fees in collectedFee0/1 but do NOT call take() again for them.
        uint256 fee0 = feesAccrued.amount0() > 0 ? uint256(uint128(feesAccrued.amount0())) : 0;
        uint256 fee1 = feesAccrued.amount1() > 0 ? uint256(uint128(feesAccrued.amount1())) : 0;
        if (fee0 > 0) collectedFee0 += fee0;
        if (fee1 > 0) collectedFee1 += fee1;

        // Total available to take = principal + fees
        uint256 total0 = callerDelta.amount0() > 0 ? uint256(uint128(callerDelta.amount0())) : 0;
        uint256 total1 = callerDelta.amount1() > 0 ? uint256(uint128(callerDelta.amount1())) : 0;
        if (total0 > 0) poolManager.take(poolKey.currency0, address(this), total0);
        if (total1 > 0) poolManager.take(poolKey.currency1, address(this), total1);

        // Return the principal amounts (callerDelta minus fees) so redeemSY can
        // add fee0Share on top without double-counting.
        uint256 out0 = total0 > fee0 ? total0 - fee0 : total0;
        uint256 out1 = total1 > fee1 ? total1 - fee1 : total1;
        return abi.encode(out0, out1);
    }

    function _collectFeesFromDelta(BalanceDelta feesAccrued) internal {
        if (feesAccrued.amount0() > 0) {
            uint256 amt = uint256(uint128(feesAccrued.amount0()));
            collectedFee0 += amt;
            poolManager.take(poolKey.currency0, address(this), amt);
        }
        if (feesAccrued.amount1() > 0) {
            uint256 amt = uint256(uint128(feesAccrued.amount1()));
            collectedFee1 += amt;
            poolManager.take(poolKey.currency1, address(this), amt);
        }
    }

    // ── mintSY ────────────────────────────────────────────────────────────────
    function mintSY(
        uint256 amount0Desired,
        uint256 amount1Desired,
        address recipient
    ) external returns (uint256 syOut, uint128 liquidityAdded) {
        if (msg.sender != syWrapper) revert OnlyWrapper();
        if (matured) revert MarketMatured();

        IERC20(Currency.unwrap(poolKey.currency0)).safeTransferFrom(recipient, address(this), amount0Desired);
        IERC20(Currency.unwrap(poolKey.currency1)).safeTransferFrom(recipient, address(this), amount1Desired);

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
        liquidityAdded = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            amount0Desired,
            amount1Desired
        );
        require(liquidityAdded > 0, "zero liquidity");

        uint256 rateBefore = _computeSYExchangeRate();

        bytes memory result = poolManager.unlock(
            abi.encode(CallbackData({
                action:       CallbackAction.ADD_LIQUIDITY,
                liquidity:    liquidityAdded,
                counterparty: recipient
            }))
        );
        (int256 used0, int256 used1) = abi.decode(result, (int256, int256));

        // Return unused tokens to recipient
        uint256 u0 = used0 < 0 ? uint256(-used0) : 0;
        uint256 u1 = used1 < 0 ? uint256(-used1) : 0;
        if (amount0Desired > u0) IERC20(Currency.unwrap(poolKey.currency0)).safeTransfer(recipient, amount0Desired - u0);
        if (amount1Desired > u1) IERC20(Currency.unwrap(poolKey.currency1)).safeTransfer(recipient, amount1Desired - u1);

        liquidityOwned += liquidityAdded;

        uint256 lpValue = _liquidityValueInToken1(liquidityAdded, sqrtPriceX96);
        syOut = totalSYSupply == 0
            ? lpValue
            : FullMath.mulDiv(lpValue, 1e18, rateBefore);

        totalSYSupply += syOut;
        emit SYMinted(recipient, liquidityAdded, syOut);
    }

    function _liquidityValueInToken1(uint128 liq, uint160 sqrtPriceX96) internal view returns (uint256) {
        (uint256 a0, uint256 a1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            liq
        );
        uint256 a0InToken1 = FullMath.mulDiv(FullMath.mulDiv(a0, sqrtPriceX96, 1 << 96), sqrtPriceX96, 1 << 96);
        return a0InToken1 + a1;
    }

    // ── settle (maturity) ─────────────────────────────────────────────────────
    function settle() external {
        require(block.timestamp >= maturity, "not at maturity");
        require(!matured, "already settled");
        matured = true;
        emit Matured(_computeSYExchangeRate(), watermarkRate);
    }

    // ── redeemSY ──────────────────────────────────────────────────────────────
    function redeemSY(
        uint256 syIn,
        address recipient
    ) external returns (uint256 amount0Out, uint256 amount1Out) {
        if (msg.sender != syWrapper) revert OnlyWrapper();
        if (!matured) revert NotMatured();
        require(syIn > 0 && syIn <= totalSYSupply, "invalid syIn");

        uint128 liquidityToRemove = uint128(FullMath.mulDiv(liquidityOwned, syIn, totalSYSupply));

        bytes memory result = poolManager.unlock(
            abi.encode(CallbackData({
                action:       CallbackAction.REMOVE_LIQUIDITY,
                liquidity:    liquidityToRemove,
                counterparty: recipient
            }))
        );
        (amount0Out, amount1Out) = abi.decode(result, (uint256, uint256));

        // Pro-rata collected fees
        uint256 fee0Share = FullMath.mulDiv(collectedFee0, syIn, totalSYSupply);
        uint256 fee1Share = FullMath.mulDiv(collectedFee1, syIn, totalSYSupply);
        collectedFee0 -= fee0Share;
        collectedFee1 -= fee1Share;
        amount0Out += fee0Share;
        amount1Out += fee1Share;

        liquidityOwned -= liquidityToRemove;
        totalSYSupply  -= syIn;

        if (amount0Out > 0) IERC20(Currency.unwrap(poolKey.currency0)).safeTransfer(recipient, amount0Out);
        if (amount1Out > 0) IERC20(Currency.unwrap(poolKey.currency1)).safeTransfer(recipient, amount1Out);

        emit SYBurned(recipient, liquidityToRemove, syIn);
    }

    // ── Accessors for SYLP wrapper ────────────────────────────────────────────
    function token0() external view returns (address) { return Currency.unwrap(poolKey.currency0); }
    function token1() external view returns (address) { return Currency.unwrap(poolKey.currency1); }

    function setSYWrapper(address _wrapper) external {
        if (msg.sender != deployer) revert OnlyDeployer();
        if (syWrapper != address(0)) revert AlreadySet();
        syWrapper = _wrapper;
    }

    // ── Internal helpers ──────────────────────────────────────────────────────
    function _computePendingFees() internal view returns (uint256 pending0, uint256 pending1) {
        if (liquidityOwned == 0) return (0, 0);
        (uint256 fgInside0, uint256 fgInside1) = poolManager.getFeeGrowthInside(poolId, tickLower, tickUpper);
        (, uint256 fgLast0, uint256 fgLast1) = poolManager.getPositionInfo(poolId, address(this), tickLower, tickUpper, bytes32(0));
        // Fee growth values are uint256 and wrap by design (v4 uses unchecked arithmetic)
        unchecked {
            pending0 = FullMath.mulDiv(fgInside0 - fgLast0, liquidityOwned, FixedPoint128.Q128);
            pending1 = FullMath.mulDiv(fgInside1 - fgLast1, liquidityOwned, FixedPoint128.Q128);
        }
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
}
