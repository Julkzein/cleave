// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PTLP} from "./PTLP.sol";
import {YTLP} from "./YTLP.sol";

interface IHookView {
    function matured()      external view returns (bool);
    function exchangeRate() external view returns (uint256);
}

interface ISYLPView {
    function yieldIndex() external view returns (uint256);
}

/// @notice Pendle V2-style YieldContract for LP positions.
///         Splits SYLP (ERC-5115 SY) into:
///           PT-LP — redeems for face value (1 SYLP per PT, in token1 terms) at maturity
///           YT-LP — redeems for accumulated yield above face at maturity
///
///         Invariant: syEscrowed == ptlp.totalSupply() == ytlp.totalSupply() at all times.
///
///         Return type: SYLP (not underlying tokens). Callers redeem SYLP → tokens
///         via SYLP.redeem() separately (matches Pendle V2 convention).
///
///         Split math at maturity (per 1 PT + 1 YT pair backed by 1 SYLP):
///           finalRate ≥ 1e18:
///             PT receives  1e18 / finalRate  SYLP  (face value in token1 = 1)
///             YT receives  (finalRate − 1e18) / finalRate  SYLP  (the yield)
///           finalRate < 1e18  (IL-impaired):
///             PT receives  1 SYLP  (worth < 1 token1 — impaired)
///             YT receives  0 SYLP
///         Sum always equals 1 SYLP per pair. ✓
contract YieldContract {
    using SafeERC20 for IERC20;

    // ── Immutables ────────────────────────────────────────────────────────────
    IERC20    public immutable sylp;
    IHookView public immutable hook;
    PTLP      public immutable ptlp;
    YTLP      public immutable ytlp;

    // ── Settlement state ──────────────────────────────────────────────────────
    bool    public settled;
    uint256 public finalRate;        // hook.exchangeRate() recorded at settlement
    uint256 public finalYieldIndex;  // sylp.yieldIndex() recorded at settlement

    // ── Escrow accounting ─────────────────────────────────────────────────────
    // Invariant: syEscrowed == ptlp.totalSupply() == ytlp.totalSupply()
    uint256 public syEscrowed;

    // ── Events ────────────────────────────────────────────────────────────────
    event PYMinted(address indexed caller, uint256 syIn, uint256 ptOut, uint256 ytOut);
    event PYRedeemed(address indexed caller, uint256 ptIn, uint256 ytIn, uint256 syOut);
    event PTRedeemed(address indexed caller, uint256 ptIn, uint256 syOut);
    event YTRedeemed(address indexed caller, uint256 ytIn, uint256 syOut);
    event Settled(uint256 finalRate, uint256 finalYieldIndex);

    // ── Errors ────────────────────────────────────────────────────────────────
    error NotMatured();
    error AlreadyMatured();
    error AlreadySettled();
    error NotSettled();
    error ZeroAmount();

    constructor(address _sylp, address _hook) {
        sylp = IERC20(_sylp);
        hook = IHookView(_hook);
        // Deploy PT and YT, passing this address so they can gate mint/burn.
        ptlp = new PTLP(address(this));
        ytlp = new YTLP(address(this), _sylp);
    }

    // ── Pre-maturity: split ───────────────────────────────────────────────────

    /// @notice Deposit `syAmount` SYLP and receive an equal amount of PT-LP and YT-LP.
    ///         Reverts after maturity.
    function mintPYFromSY(uint256 syAmount) external returns (uint256 ptOut, uint256 ytOut) {
        if (syAmount == 0) revert ZeroAmount();
        if (hook.matured()) revert AlreadyMatured();

        sylp.safeTransferFrom(msg.sender, address(this), syAmount);
        syEscrowed += syAmount;

        ptlp.mint(msg.sender, syAmount);
        ytlp.mint(msg.sender, syAmount);

        ptOut = syAmount;
        ytOut = syAmount;
        emit PYMinted(msg.sender, syAmount, ptOut, ytOut);
    }

    /// @notice Burn equal amounts of PT-LP and YT-LP to reclaim SYLP.
    ///         Only available before maturity.
    function redeemPYToSY(uint256 amount) external returns (uint256 syOut) {
        if (amount == 0) revert ZeroAmount();
        if (hook.matured()) revert AlreadyMatured();

        ptlp.burn(msg.sender, amount);
        ytlp.burn(msg.sender, amount);
        syEscrowed -= amount;

        sylp.safeTransfer(msg.sender, amount);

        syOut = amount;
        emit PYRedeemed(msg.sender, amount, amount, syOut);
    }

    // ── Settlement ────────────────────────────────────────────────────────────

    /// @notice Record the final exchange rate and yield index.
    ///         Callable by anyone once hook.matured() is true.
    ///         Also auto-called by redeemPT / redeemYT if not yet settled.
    function settleAtMaturity() external {
        _settle();
    }

    function _settle() internal {
        if (settled) return;
        if (!hook.matured()) revert NotMatured();
        finalRate       = hook.exchangeRate();
        finalYieldIndex = ISYLPView(address(sylp)).yieldIndex();
        settled         = true;
        emit Settled(finalRate, finalYieldIndex);
    }

    // ── Post-maturity: redeem ─────────────────────────────────────────────────

    /// @notice Burn `ptAmount` PT-LP and receive SYLP equal to face value.
    ///
    ///         finalRate ≥ 1e18: syOut = ptAmount × 1e18 / finalRate  (< ptAmount SYLP)
    ///         finalRate < 1e18: syOut = ptAmount                      (impaired; full SYLP, worth < face)
    ///
    ///         Returns SYLP. Caller redeems SYLP → tokens via SYLP.redeem().
    function redeemPT(uint256 ptAmount) external returns (uint256 syOut) {
        if (ptAmount == 0) revert ZeroAmount();
        _settle(); // auto-settle; reverts if !hook.matured()

        ptlp.burn(msg.sender, ptAmount);

        if (finalRate >= 1e18) {
            syOut = ptAmount * 1e18 / finalRate;
        } else {
            // Impaired: PT holder takes the full SYLP (which is worth < face in token1)
            syOut = ptAmount;
        }

        syEscrowed -= syOut;
        sylp.safeTransfer(msg.sender, syOut);
        emit PTRedeemed(msg.sender, ptAmount, syOut);
    }

    /// @notice Burn `ytAmount` YT-LP and receive SYLP equal to accumulated yield.
    ///
    ///         finalRate ≥ 1e18: syOut = ytAmount × (finalRate − 1e18) / finalRate
    ///         finalRate < 1e18: syOut = 0  (no yield when IL impairs below face)
    ///
    ///         Returns SYLP. Caller redeems SYLP → tokens via SYLP.redeem().
    function redeemYT(uint256 ytAmount) external returns (uint256 syOut) {
        if (ytAmount == 0) revert ZeroAmount();
        _settle();

        ytlp.burn(msg.sender, ytAmount);

        if (finalRate > 1e18) {
            syOut = ytAmount * (finalRate - 1e18) / finalRate;
        } else {
            syOut = 0;
        }

        if (syOut > 0) {
            syEscrowed -= syOut;
            sylp.safeTransfer(msg.sender, syOut);
        }
        emit YTRedeemed(msg.sender, ytAmount, syOut);
    }
}
