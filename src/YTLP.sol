// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface ISYLP {
    function yieldIndex() external view returns (uint256);
}

/// @notice Yield Token – LP (YT-LP).
///         Consumes SYLP.yieldIndex as the global interest accumulator —
///         identical pattern to SYLP's internal per-user accounting.
///         Every transfer/mint/burn snapshots accrued yield before the
///         balance changes so holders never lose or gain yield retroactively.
///
///         accruedYield is denominated in token1 units (same unit as
///         SYLP.yieldIndex growth). Actual SYLP paid at redeemYT is
///         computed by YieldContract using finalRate.
contract YTLP is ERC20 {
    address public immutable yieldContract;
    address public immutable sylp;

    // MasterChef-style accumulator — mirrors SYLP._updateUserYield exactly.
    mapping(address => uint256) public userYieldIndex;
    mapping(address => uint256) public userAccruedYield;

    error OnlyYieldContract();

    modifier onlyYieldContract() {
        if (msg.sender != yieldContract) revert OnlyYieldContract();
        _;
    }

    constructor(address _yieldContract, address _sylp) ERC20("YT-LP", "YTLP") {
        yieldContract = _yieldContract;
        sylp          = _sylp;
    }

    // ── Mint / burn (YieldContract only) ─────────────────────────────────────
    function mint(address to, uint256 amount) external onlyYieldContract {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyYieldContract {
        _burn(from, amount);
    }

    // ── Yield view ────────────────────────────────────────────────────────────
    /// @notice Theoretical yield accrued by `user` in token1 units.
    ///         Used for frontend display; actual SYLP redeemed is determined
    ///         by finalRate in YieldContract.redeemYT().
    function accruedYield(address user) external view returns (uint256) {
        uint256 globalIndex = ISYLP(sylp).yieldIndex();
        uint256 delta       = globalIndex - userYieldIndex[user];
        return userAccruedYield[user] + (balanceOf(user) * delta / 1e18);
    }

    // ── ERC-20 override: snapshot yield before every balance change ───────────
    function _update(address from, address to, uint256 amount) internal override {
        if (from != address(0)) _snapshotYield(from);
        if (to   != address(0)) _snapshotYield(to);
        super._update(from, to, amount);
    }

    function _snapshotYield(address user) internal {
        uint256 globalIndex = ISYLP(sylp).yieldIndex();
        uint256 bal         = balanceOf(user);
        if (bal > 0) {
            userAccruedYield[user] += bal * (globalIndex - userYieldIndex[user]) / 1e18;
        }
        userYieldIndex[user] = globalIndex;
    }
}
