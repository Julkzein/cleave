// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IStandardizedYield} from "./interfaces/IStandardizedYield.sol";
import {IPendleLPHook} from "./interfaces/IPendleLPHook.sol";

contract SYLP is ERC20, IStandardizedYield {
    using SafeERC20 for IERC20;

    IPendleLPHook public immutable hook;
    address        public immutable token0;
    address        public immutable token1;

    // MasterChef-style yield index: grows when rate > watermark (updated by hook.afterSwap)
    uint256 public yieldIndex;
    mapping(address => uint256) public userYieldIndex;
    mapping(address => uint256) public userAccruedYield;

    error InvalidTokenIn(address token);
    error InvalidTokenOut(address token);
    error NotMatured();
    error SlippageTooHigh();
    error OnlyHook();

    constructor(address _hook) ERC20("SY-LP", "SYLP") {
        hook   = IPendleLPHook(_hook);
        token0 = IPendleLPHook(_hook).token0();
        token1 = IPendleLPHook(_hook).token1();
        yieldIndex = 1e18;
    }

    // ── Primary deposit: balanced token0 + token1 pair ───────────────────────
    function depositPair(
        address receiver,
        uint256 amount0,
        uint256 amount1,
        uint256 minSharesOut
    ) external returns (uint256 sharesOut) {
        IERC20(token0).safeTransferFrom(msg.sender, address(this), amount0);
        IERC20(token1).safeTransferFrom(msg.sender, address(this), amount1);
        IERC20(token0).approve(address(hook), amount0);
        IERC20(token1).approve(address(hook), amount1);

        (uint256 syOut,) = hook.mintSY(amount0, amount1, address(this));
        if (syOut < minSharesOut) revert SlippageTooHigh();

        _updateUserYield(receiver);
        _mint(receiver, syOut);
        sharesOut = syOut;
        emit Deposit(msg.sender, receiver, address(0), amount0 + amount1, syOut);
    }

    // ── ERC-5115: single-token deposit ────────────────────────────────────────
    function deposit(
        address receiver,
        address tokenIn,
        uint256 amountTokenToDeposit,
        uint256 minSharesOut
    ) external payable override returns (uint256 sharesOut) {
        if (tokenIn != token0 && tokenIn != token1) revert InvalidTokenIn(tokenIn);
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountTokenToDeposit);

        uint256 a0 = tokenIn == token0 ? amountTokenToDeposit : 0;
        uint256 a1 = tokenIn == token1 ? amountTokenToDeposit : 0;
        IERC20(token0).approve(address(hook), a0);
        IERC20(token1).approve(address(hook), a1);

        (uint256 syOut,) = hook.mintSY(a0, a1, address(this));
        if (syOut < minSharesOut) revert SlippageTooHigh();

        _updateUserYield(receiver);
        _mint(receiver, syOut);
        sharesOut = syOut;
        emit Deposit(msg.sender, receiver, tokenIn, amountTokenToDeposit, syOut);
    }

    // ── ERC-5115: redeem (post-maturity only) ─────────────────────────────────
    function redeem(
        address receiver,
        uint256 amountSharesToRedeem,
        address tokenOut,
        uint256 minTokenOut,
        bool burnFromInternalBalance
    ) external override returns (uint256 amountTokenOut) {
        if (!hook.matured()) revert NotMatured();
        if (tokenOut != token0 && tokenOut != token1) revert InvalidTokenOut(tokenOut);

        address from = burnFromInternalBalance ? address(this) : msg.sender;
        _updateUserYield(from);
        _burn(from, amountSharesToRedeem);

        (uint256 out0, uint256 out1) = hook.redeemSY(amountSharesToRedeem, address(this));

        amountTokenOut = tokenOut == token0 ? out0 : out1;
        if (amountTokenOut < minTokenOut) revert SlippageTooHigh();

        if (out0 > 0) IERC20(token0).safeTransfer(receiver, out0);
        if (out1 > 0) IERC20(token1).safeTransfer(receiver, out1);

        emit Redeem(msg.sender, receiver, tokenOut, amountSharesToRedeem, amountTokenOut);
    }

    // ── ERC-5115: exchange rate delegates to hook ─────────────────────────────
    function exchangeRate() external view override returns (uint256) {
        return hook.exchangeRate();
    }

    // ── ERC-5115: preview ─────────────────────────────────────────────────────
    function previewDeposit(address tokenIn, uint256 amountTokenToDeposit) external view override returns (uint256) {
        if (tokenIn != token0 && tokenIn != token1) revert InvalidTokenIn(tokenIn);
        uint256 supply = totalSupply();
        if (supply == 0) return amountTokenToDeposit;
        return (amountTokenToDeposit * 1e18) / hook.exchangeRate();
    }

    function previewRedeem(uint256 amountSharesToRedeem, address tokenOut) external view override returns (uint256) {
        if (tokenOut != token0 && tokenOut != token1) revert InvalidTokenOut(tokenOut);
        return (amountSharesToRedeem * hook.exchangeRate()) / 1e18;
    }

    // ── ERC-5115: token lists ─────────────────────────────────────────────────
    function getTokensIn() external view override returns (address[] memory r) {
        r = new address[](2); r[0] = token0; r[1] = token1;
    }

    function getTokensOut() external view override returns (address[] memory r) {
        r = new address[](2); r[0] = token0; r[1] = token1;
    }

    function isValidTokenIn(address token) external view override returns (bool) {
        return token == token0 || token == token1;
    }

    function isValidTokenOut(address token) external view override returns (bool) {
        return token == token0 || token == token1;
    }

    // ── ERC-5115: asset info ──────────────────────────────────────────────────
    function yieldToken() external view override returns (address) { return address(hook); }

    function assetInfo() external view override returns (AssetType, address, uint8) {
        return (AssetType.LIQUIDITY, address(hook), 18);
    }

    // ── ERC-5115: rewards (yield index accounting — no token transfer in v1) ──
    function getRewardTokens() external view override returns (address[] memory r) {
        r = new address[](1); r[0] = token1;
    }

    function rewardIndexesStored() external view override returns (uint256[] memory r) {
        r = new uint256[](1); r[0] = yieldIndex;
    }

    function rewardIndexesCurrent() external override returns (uint256[] memory r) {
        r = new uint256[](1); r[0] = yieldIndex;
    }

    function accruedRewards(address user) external view override returns (address[] memory tokens, uint256[] memory amounts) {
        tokens = new address[](1); tokens[0] = token1;
        amounts = new uint256[](1); amounts[0] = _pendingYield(user);
    }

    function claimRewards(address user) external override returns (uint256[] memory amounts) {
        _updateUserYield(user);
        amounts = new uint256[](1);
        amounts[0] = userAccruedYield[user];
        userAccruedYield[user] = 0;
        // v1: accounting only; actual distribution via PT/YT on Pendle/Spectra
    }

    // ── Called by hook.afterSwap when rate exceeds watermark ──────────────────
    function updateYieldIndex(uint256 newRate) external {
        if (msg.sender != address(hook)) revert OnlyHook();
        if (newRate > yieldIndex) yieldIndex = newRate;
    }

    // ── ERC-20 override: snapshot yield on every transfer/mint/burn ───────────
    function _update(address from, address to, uint256 amount) internal override {
        if (from != address(0)) _updateUserYield(from);
        if (to   != address(0)) _updateUserYield(to);
        super._update(from, to, amount);
    }

    // ── Internal yield accumulator ────────────────────────────────────────────
    function _pendingYield(address user) internal view returns (uint256) {
        return userAccruedYield[user] + (balanceOf(user) * (yieldIndex - userYieldIndex[user]) / 1e18);
    }

    function _updateUserYield(address user) internal {
        if (balanceOf(user) > 0) {
            userAccruedYield[user] += balanceOf(user) * (yieldIndex - userYieldIndex[user]) / 1e18;
        }
        userYieldIndex[user] = yieldIndex;
    }
}
