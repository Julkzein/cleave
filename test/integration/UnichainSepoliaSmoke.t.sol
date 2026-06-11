// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PendleLPHook} from "../../src/PendleLPHook.sol";
import {SYLP} from "../../src/SYLP.sol";
import {SwapSimulator} from "../../src/SwapSimulator.sol";
import {YieldContract} from "../../src/YieldContract.sol";
import {PTLP} from "../../src/PTLP.sol";
import {YTLP} from "../../src/YTLP.sol";

interface IFaucet {
    function mint(address to, uint256 amount) external;
}

/// @notice Fork tests against live Unichain Sepolia deployment.
///         Run with:
///   forge test --match-path test/integration/UnichainSepoliaSmoke.t.sol \
///     --fork-url $UNICHAIN_SEPOLIA_RPC_URL -vv
contract UnichainSepoliaSmoke is Test {
    // Deployed addresses from deployments/unichain_sepolia.json
    address constant POOL_MANAGER  = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address constant TOKEN0        = 0x479c2f47Bb5FdBae741E398e32c1645853a3aD61;
    address constant TOKEN1        = 0x7B89f06645f980ac281eE33758Abd8c2EdD6e302;
    address constant HOOK          = 0x11E498CBc1828c5Ec6F6454F707F61885b393A40;
    address constant SYLP_ADDR     = 0x20D657e60b9D5CCc20a195F3E9d223417D03FDc2;
    address constant SWAP_SIM      = 0x8EDe39fc48eCE9413AA13db1E54E9A68134D535C;
    address constant YIELD_CONTRACT = 0xC8220b751ac4FF5F71eA6214159690a26feC8Bba;
    address constant PTLP_ADDR      = 0x39831b60CFcaD2a814DbaC2bE3f517a23d33C5c2;
    address constant YTLP_ADDR      = 0x006640daad2D43624F61a4537482FD304dCCcfb9;

    PendleLPHook  hook;
    SYLP          sylp;
    SwapSimulator sim;
    YieldContract yc;
    address       alice;

    function setUp() public {
        hook  = PendleLPHook(HOOK);
        sylp  = SYLP(SYLP_ADDR);
        sim   = SwapSimulator(SWAP_SIM);
        alice = makeAddr("alice");
        // yc wired in new-deploy tests below
    }

    function _deployFreshYC() internal returns (YieldContract _yc) {
        _yc = new YieldContract(SYLP_ADDR, HOOK);
    }

    // ── 1. Contract existence ─────────────────────────────────────────────────
    function test_contracts_deployed() public view {
        assertGt(HOOK.code.length,       0, "hook no code");
        assertGt(SYLP_ADDR.code.length,  0, "sylp no code");
        assertGt(SWAP_SIM.code.length,   0, "swapSim no code");
    }

    // ── 2. SY wrapper wired ───────────────────────────────────────────────────
    function test_sy_wrapper_set() public view {
        assertEq(address(hook.syWrapper()), SYLP_ADDR);
    }

    // ── 3. Initial exchange rate = 1e18 ───────────────────────────────────────
    function test_initial_exchange_rate() public view {
        uint256 rate = hook.exchangeRate();
        assertGe(rate, 1e18, "rate below 1");
    }

    // ── 4. Not yet matured ────────────────────────────────────────────────────
    function test_not_matured() public view {
        assertFalse(hook.matured(), "already matured");
    }

    // ── 5. Deposit pair via SYLP ──────────────────────────────────────────────
    function test_deposit_pair() public {
        uint256 amt = 100e18;
        vm.startPrank(alice);

        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);

        uint256 shares = sylp.depositPair(alice, amt, amt, 0);
        assertGt(shares, 0, "no shares minted");
        assertEq(sylp.balanceOf(alice), shares);
        vm.stopPrank();
    }

    // ── 6. Back-and-forth swaps accumulate fees (rate ≥ initial) ─────────────
    function test_swap_fees_accumulate() public {
        // First deposit so there's liquidity
        uint256 amt = 500e18;
        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        sylp.depositPair(alice, amt, amt, 0);
        vm.stopPrank();

        uint256 rateBefore = hook.exchangeRate();

        // Back-and-forth swaps cancel IL but accumulate fees
        for (uint256 i = 0; i < 5; i++) {
            sim.simulateSmallSwap();
        }
        sim.simulateLargeSwap(false); // price back

        uint256 rateAfter = hook.exchangeRate();
        assertGe(rateAfter, rateBefore, "accumulated fees should keep rate >= initial");
        console.log("Rate before:", rateBefore);
        console.log("Rate after: ", rateAfter);
    }

    // ── 7. Watermark monotonically non-decreasing ─────────────────────────────
    function test_watermark_non_decreasing() public {
        uint256 wmBefore = hook.getWatermark();
        sim.simulateSmallSwap();
        uint256 wmAfter = hook.getWatermark();
        assertGe(wmAfter, wmBefore, "watermark decreased");
    }

    // ── 8. Large swap (price shock) ────────────────────────────────────────────
    function test_large_swap_executes() public {
        uint256 amt = 500e18;
        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        sylp.depositPair(alice, amt, amt, 0);
        vm.stopPrank();

        // Should not revert
        sim.simulateLargeSwap(true);
        sim.simulateLargeSwap(false);
    }

    // ── 9. Settle after maturity ──────────────────────────────────────────────
    function test_settle_after_maturity() public {
        // Warp past maturity
        uint256 mat = hook.maturity();
        vm.warp(mat + 1);

        hook.settle();
        assertTrue(hook.matured(), "not matured after settle");
    }

    // ── 10. Redeem after settle ───────────────────────────────────────────────
    function test_redeem_after_settle() public {
        uint256 amt = 100e18;
        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        uint256 shares = sylp.depositPair(alice, amt, amt, 0);
        vm.stopPrank();

        // Settle
        uint256 mat = hook.maturity();
        vm.warp(mat + 1);
        hook.settle();

        // Redeem
        vm.startPrank(alice);
        uint256 out = sylp.redeem(alice, shares, TOKEN1, 0, false);
        assertGt(out, 0, "no tokens redeemed");
        vm.stopPrank();
    }

    // ── 11. YieldContract: deploys with PTLP + YTLP ──────────────────────────
    function test_yc_deploys() public {
        YieldContract _yc = _deployFreshYC();
        assertGt(address(_yc).code.length,          0, "yc no code");
        assertGt(address(_yc.ptlp()).code.length,    0, "ptlp no code");
        assertGt(address(_yc.ytlp()).code.length,    0, "ytlp no code");
        assertEq(_yc.ptlp().yieldContract(), address(_yc));
        assertEq(_yc.ytlp().yieldContract(), address(_yc));
        assertFalse(_yc.settled());
    }

    // ── 12. mintPYFromSY: splits SYLP into PT + YT ───────────────────────────
    function test_yc_mintPYFromSY() public {
        YieldContract _yc = _deployFreshYC();
        uint256 amt = 100e18;

        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        uint256 shares = sylp.depositPair(alice, amt, amt, 0);

        IERC20(SYLP_ADDR).approve(address(_yc), shares);
        (uint256 ptOut, uint256 ytOut) = _yc.mintPYFromSY(shares);
        vm.stopPrank();

        assertEq(ptOut, shares, "ptOut != shares");
        assertEq(ytOut, shares, "ytOut != shares");
        assertEq(_yc.ptlp().balanceOf(alice), shares);
        assertEq(_yc.ytlp().balanceOf(alice), shares);
        assertEq(_yc.syEscrowed(), shares);
    }

    // ── 13. redeemPYToSY: reversal before maturity ───────────────────────────
    function test_yc_redeemPYToSY() public {
        YieldContract _yc = _deployFreshYC();
        uint256 amt = 100e18;

        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        uint256 shares = sylp.depositPair(alice, amt, amt, 0);

        IERC20(SYLP_ADDR).approve(address(_yc), shares);
        _yc.mintPYFromSY(shares);

        uint256 sylpBefore = sylp.balanceOf(alice);
        _yc.redeemPYToSY(shares);
        vm.stopPrank();

        assertEq(sylp.balanceOf(alice), sylpBefore + shares, "SYLP not returned");
        assertEq(_yc.syEscrowed(), 0);
    }

    // ── 14. Post-maturity: redeemPT + redeemYT sum == syEscrowed ─────────────
    function test_yc_redeemPT_redeemYT_postMaturity() public {
        YieldContract _yc = _deployFreshYC();
        uint256 amt = 200e18;

        vm.startPrank(alice);
        IFaucet(TOKEN0).mint(alice, amt);
        IFaucet(TOKEN1).mint(alice, amt);
        IERC20(TOKEN0).approve(SYLP_ADDR, amt);
        IERC20(TOKEN1).approve(SYLP_ADDR, amt);
        uint256 shares = sylp.depositPair(alice, amt, amt, 0);
        IERC20(SYLP_ADDR).approve(address(_yc), shares);
        _yc.mintPYFromSY(shares);
        vm.stopPrank();

        uint256 escrowed = _yc.syEscrowed();

        uint256 mat = hook.maturity();
        vm.warp(mat + 1);
        hook.settle();
        _yc.settleAtMaturity();

        vm.startPrank(alice);
        uint256 ptSy = _yc.redeemPT(_yc.ptlp().balanceOf(alice));
        uint256 ytSy = _yc.redeemYT(_yc.ytlp().balanceOf(alice));
        vm.stopPrank();

        assertLe(ptSy + ytSy, escrowed,     "cannot exceed escrowed");
        assertGe(ptSy + ytSy + 1, escrowed, "must get nearly all back");
        assertGt(ptSy, 0, "PT must return > 0");
        console.log("finalRate:", _yc.finalRate());
        console.log("ptSy:", ptSy, "ytSy:", ytSy);
    }
}
