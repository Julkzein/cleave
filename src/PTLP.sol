// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Principal Token – LP (PT-LP).
///         Thin ERC-20; all minting and burning is gated to the YieldContract.
///         Represents the right to redeem face value (1 SYLP per PT) at maturity.
contract PTLP is ERC20 {
    address public immutable yieldContract;

    error OnlyYieldContract();

    modifier onlyYieldContract() {
        if (msg.sender != yieldContract) revert OnlyYieldContract();
        _;
    }

    constructor(address _yieldContract) ERC20("PT-LP", "PTLP") {
        yieldContract = _yieldContract;
    }

    function mint(address to, uint256 amount) external onlyYieldContract {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyYieldContract {
        _burn(from, amount);
    }
}
