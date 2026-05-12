// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IPendleLPHook {
    function mintSY(uint256 amount0Desired, uint256 amount1Desired, address recipient) external returns (uint256 syOut, uint128 liquidityAdded);
    function redeemSY(uint256 syIn, address recipient) external returns (uint256 amount0, uint256 amount1);
    function exchangeRate() external view returns (uint256);
    function getWatermark() external view returns (uint256);
    function updateYieldIndex(uint256 currentRate) external;
    function maturity() external view returns (uint256);
    function matured() external view returns (bool);
    function totalSYSupply() external view returns (uint256);
    function token0() external view returns (address);
    function token1() external view returns (address);
}
