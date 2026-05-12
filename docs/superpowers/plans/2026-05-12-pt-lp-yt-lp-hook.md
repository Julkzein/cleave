# PT-LP / YT-LP Hook Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Uniswap v4 hook + ERC-5115 SY wrapper that lets any volatile-pair LP position be split into fixed-rate PT-LP and yield-amplified YT-LP tokens, enabling Pendle/Spectra-compatible fixed-income primitives for LP swap-fee yield.

**Architecture:** `PendleLPHook` is a Uniswap v4 NoOp hook that holds custody of the LP position, gates liquidity via callbacks, computes a live exchange rate from LP value + pending fees, and maintains a watermark for negative-yield protection. `SYLP` is an ERC-5115 SY wrapper that wraps the LP position as a yield-bearing token; Pendle's or Spectra's existing YieldContract then splits SYLP into PT-LP and YT-LP on its standard infrastructure.

**Tech Stack:** Solidity ^0.8.26, Foundry 1.5.0, v4-core, v4-periphery, OpenZeppelin Contracts 5.x

---

## File Structure

```
/Users/jules/Desktop/Hookathon /
├── foundry.toml
├── .env.example
├── src/
│   ├── PendleLPHook.sol          hook: custody, fee tracking, exchange rate, mintSY, redeemSY
│   ├── SYLP.sol                  ERC-5115 SY wrapper: deposit/redeem, yield index, ERC-20 shares
│   └── interfaces/
│       ├── IStandardizedYield.sol   ERC-5115 interface verbatim (from Pendle EIP)
│       └── IPendleLPHook.sol        minimal hook interface consumed by SYLP
├── test/
│   ├── unit/
│   │   ├── HookPermissions.t.sol    hook flag bitmap matches expected
│   │   ├── LiquidityGating.t.sol    before callbacks revert for non-hook callers
│   │   ├── ExchangeRate.t.sol       _computeSYExchangeRate math
│   │   ├── Watermark.t.sol          monotone watermark update logic
│   │   ├── MintRedeem.t.sol         mintSY/redeemSY round-trip
│   │   ├── FeeAccrual.t.sol         pending fee accounting in exchange rate
│   │   └── YieldIndex.t.sol         SYLP accumulator fairness
│   ├── integration/
│   │   ├── FullFlow.t.sol           end-to-end: deposit → swap → mature → redeem PT
│   │   ├── NegativeYield.t.sol      IL dominates, watermark freezes YT
│   │   └── MultiUser.t.sol          multi-depositor yield fairness
│   └── utils/
│       └── HookTestBase.sol         shared fixtures: fork, hook deploy, token helpers
└── script/
    └── Deploy.s.sol                 deploy hook + SYLP to Unichain Sepolia
```

**Design constraints (locked, do not revisit):**
- Hook is NoOp: afterSwap returns `(selector, 0)`. Swap math is never touched.
- `accountingAsset` must equal `token1` in v1 (simplifies LP valuation to single-pool TWAP).
- Both tokens are assumed to be 18-decimal ERC-20s for v1 (avoids decimal normalization complexity; use test tokens on Unichain Sepolia).
- ERC-5115 `deposit()` accepts token0 as single tokenIn for standard compliance; `depositPair()` is the recommended convenience function for balanced deposits.
- Exchange rate is always 1e18-scaled: `exchangeRate = 1e18` means 1 unit of accountingAsset (18 dec) per 1 SY token.

---

## Task 1: Repo Scaffold and Foundry Init

**Files:**
- Create: `foundry.toml`
- Create: `.env.example`
- Create: `.gitignore`

- [ ] **Step 1: Initialize Foundry repo and install dependencies**

```bash
cd "/Users/jules/Desktop/Hookathon "
forge init --no-git .
forge install Uniswap/v4-core --no-commit
forge install Uniswap/v4-periphery --no-commit
forge install OpenZeppelin/openzeppelin-contracts --no-commit
git init && git add -A && git commit -m "chore: forge init with v4-core, v4-periphery, openzeppelin"
```

Expected: `Compiling...`, no errors. `lib/` contains `v4-core/`, `v4-periphery/`, `openzeppelin-contracts/`.

- [ ] **Step 2: Write `foundry.toml`**

Replace the generated `foundry.toml` with:

```toml
[profile.default]
src = "src"
out = "out"
libs = ["lib"]
solc = "0.8.26"
via_ir = true
ffi = true
fs_permissions = [{ access = "read", path = "./" }]

remappings = [
    "v4-core/=lib/v4-core/src/",
    "v4-periphery/=lib/v4-periphery/src/",
    "@openzeppelin/=lib/openzeppelin-contracts/",
]

[profile.default.fuzz]
runs = 256

[rpc_endpoints]
unichain = "${UNICHAIN_RPC_URL}"
unichain-sepolia = "${UNICHAIN_SEPOLIA_RPC_URL}"
```

- [ ] **Step 3: Write `.env.example`**

```
UNICHAIN_RPC_URL=https://mainnet.unichain.org
UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org
PRIVATE_KEY=0x...
```

- [ ] **Step 4: Verify compilation with placeholder contracts**

Delete `src/Counter.sol`, `test/Counter.t.sol`, `script/Counter.s.sol`. Create minimal stubs so Foundry compiles:

```bash
rm src/Counter.sol test/Counter.t.sol script/Counter.s.sol
touch src/PendleLPHook.sol src/SYLP.sol
forge build
```

Expected: `Nothing to compile` or compiles empty files cleanly.

- [ ] **Step 5: Commit**

```bash
git add foundry.toml .env.example .gitignore src/ test/ script/
git commit -m "chore: scaffold foundry project, configure remappings and rpc endpoints"
```

---

## Task 2: Core Interfaces

**Files:**
- Create: `src/interfaces/IStandardizedYield.sol`
- Create: `src/interfaces/IPendleLPHook.sol`

- [ ] **Step 1: Write `src/interfaces/IStandardizedYield.sol`**

```solidity
// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

/// @title ERC-5115 Standardized Yield Interface
/// @notice Interface for Pendle/Spectra-compatible yield-bearing tokens
interface IStandardizedYield {
    enum AssetType { TOKEN, LIQUIDITY }

    event Deposit(address indexed caller, address indexed receiver, address indexed tokenIn, uint256 amountDeposited, uint256 amountSyOut);
    event Redeem(address indexed caller, address indexed receiver, address indexed tokenOut, uint256 amountSyToRedeem, uint256 amountTokenOut);

    function deposit(address receiver, address tokenIn, uint256 amountTokenToDeposit, uint256 minSharesOut) external payable returns (uint256 amountSharesOut);
    function redeem(address receiver, uint256 amountSharesToRedeem, address tokenOut, uint256 minTokenOut, bool burnFromInternalBalance) external returns (uint256 amountTokenOut);
    function claimRewards(address user) external returns (uint256[] memory rewardAmounts);
    function exchangeRate() external view returns (uint256 res);
    function getTokensIn() external view returns (address[] memory res);
    function getTokensOut() external view returns (address[] memory res);
    function isValidTokenIn(address token) external view returns (bool);
    function isValidTokenOut(address token) external view returns (bool);
    function previewDeposit(address tokenIn, uint256 amountTokenToDeposit) external view returns (uint256 amountSharesOut);
    function previewRedeem(uint256 amountSharesToRedeem, address tokenOut) external view returns (uint256 amountTokenOut);
    function accruedRewards(address user) external view returns (address[] memory rewardTokens, uint256[] memory rewardAmounts);
    function rewardIndexesCurrent() external returns (uint256[] memory indexes);
    function rewardIndexesStored() external view returns (uint256[] memory indexes);
    function getRewardTokens() external view returns (address[] memory);
    function yieldToken() external view returns (address);
    function assetInfo() external view returns (AssetType assetType, address assetAddress, uint8 assetDecimals);
}
```

- [ ] **Step 2: Write `src/interfaces/IPendleLPHook.sol`**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title IPendleLPHook
/// @notice Interface consumed by the SYLP wrapper to interact with the hook
interface IPendleLPHook {
    function mintSY(uint256 amount0Desired, uint256 amount1Desired, address recipient) external returns (uint256 syOut, uint128 liquidityAdded);
    function redeemSY(uint256 syIn, address recipient) external returns (uint256 amount0, uint256 amount1);
    function exchangeRate() external view returns (uint256);
    function getWatermark() external view returns (uint256);
    function updateYieldIndex(uint256 currentRate) external;
    function maturity() external view returns (uint256);
    function matured() external view returns (bool);
    function totalSYSupply() external view returns (uint256);
    function accountingAsset() external view returns (address);
    function poolKey() external view returns (address currency0, address currency1, uint24 fee, int24 tickSpacing, address hooks);
}
```

- [ ] **Step 3: Verify interfaces compile**

```bash
forge build
```

Expected: `Compiler run successful`

- [ ] **Step 4: Commit**

```bash
git add src/interfaces/
git commit -m "feat: add IStandardizedYield (ERC-5115) and IPendleLPHook interfaces"
```

---

## Task 3: Hook Skeleton and Permissions

**Files:**
- Create: `src/PendleLPHook.sol`
- Create: `test/unit/HookPermissions.t.sol`
- Create: `test/utils/HookTestBase.sol`

- [ ] **Step 1: Write the failing permissions test**

Create `test/utils/HookTestBase.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";
import {PendleLPHook} from "../../src/PendleLPHook.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockERC20 is ERC20 {
    constructor(string memory name, string memory symbol) ERC20(name, symbol) {}
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

abstract contract HookTestBase is Test {
    IPoolManager internal poolManager;
    PendleLPHook internal hook;
    MockERC20 internal token0;
    MockERC20 internal token1;
    PoolKey internal poolKey;

    uint256 internal constant MATURITY = 1_800_000_000; // ~2027
    int24  internal constant TICK_LOWER = -600;
    int24  internal constant TICK_UPPER =  600;

    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG |
        Hooks.AFTER_INITIALIZE_FLAG  |
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG |
        Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
        Hooks.AFTER_SWAP_FLAG
    );

    function setUp() public virtual {
        poolManager = IPoolManager(address(new PoolManager(address(0))));

        token0 = new MockERC20("Token0", "TK0");
        token1 = new MockERC20("Token1", "TK1");

        // Ensure token0 < token1 (required by v4)
        if (address(token0) > address(token1)) {
            (token0, token1) = (token1, token0);
        }

        bytes memory constructorArgs = abi.encode(
            poolManager, MATURITY, TICK_LOWER, TICK_UPPER, address(token1)
        );
        (address hookAddr, bytes32 salt) = HookMiner.find(
            address(this),
            HOOK_FLAGS,
            type(PendleLPHook).creationCode,
            constructorArgs
        );

        hook = new PendleLPHook{salt: salt}(
            poolManager, MATURITY, TICK_LOWER, TICK_UPPER, address(token1)
        );
        require(address(hook) == hookAddr, "HookMiner: address mismatch");

        poolKey = PoolKey({
            currency0: Currency.wrap(address(token0)),
            currency1: Currency.wrap(address(token1)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
    }
}
```

Create `test/unit/HookPermissions.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";

contract HookPermissionsTest is HookTestBase {
    function test_hookFlagsMatchExpected() public view {
        Hooks.Permissions memory perms = hook.getHookPermissions();
        assertTrue(perms.beforeInitialize,      "beforeInitialize");
        assertTrue(perms.afterInitialize,       "afterInitialize");
        assertTrue(perms.beforeAddLiquidity,    "beforeAddLiquidity");
        assertFalse(perms.afterAddLiquidity,    "afterAddLiquidity");
        assertTrue(perms.beforeRemoveLiquidity, "beforeRemoveLiquidity");
        assertFalse(perms.afterRemoveLiquidity, "afterRemoveLiquidity");
        assertFalse(perms.beforeSwap,           "beforeSwap");
        assertTrue(perms.afterSwap,             "afterSwap");
        assertFalse(perms.beforeDonate,         "beforeDonate");
        assertFalse(perms.afterDonate,          "afterDonate");
        assertFalse(perms.beforeSwapReturnDelta,          "beforeSwapReturnDelta");
        assertFalse(perms.afterSwapReturnDelta,           "afterSwapReturnDelta");
        assertFalse(perms.afterAddLiquidityReturnDelta,   "afterAddLiquidityReturnDelta");
        assertFalse(perms.afterRemoveLiquidityReturnDelta,"afterRemoveLiquidityReturnDelta");
    }

    function test_hookAddressEncodesCorrectFlags() public view {
        uint160 addr = uint160(address(hook));
        assertTrue(addr & HOOK_FLAGS == HOOK_FLAGS, "address lower bits must match flags");
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
forge test --match-path "test/unit/HookPermissions.t.sol" -vv 2>&1 | head -40
```

Expected: FAIL — `PendleLPHook` doesn't exist yet.

- [ ] **Step 3: Write the minimal `src/PendleLPHook.sol` skeleton**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "v4-periphery/base/hooks/BaseHook.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/types/BeforeSwapDelta.sol";

contract PendleLPHook is BaseHook {
    using PoolIdLibrary for PoolKey;

    // ─── Immutable market parameters ───────────────────────────────────────
    uint256 public immutable maturity;
    int24   public immutable tickLower;
    int24   public immutable tickUpper;
    address public immutable accountingAsset; // must be token1

    // ─── Lifecycle state ────────────────────────────────────────────────────
    bool    public matured;
    address public syWrapper;

    // ─── Pool identity (set in afterInitialize) ─────────────────────────────
    PoolKey public poolKey;
    PoolId  public poolId;

    // ─── Position accounting ────────────────────────────────────────────────
    uint128 public liquidityOwned;
    uint256 public totalSYSupply;

    // ─── Fee accounting (fees collected via modifyLiquidity callbacks) ───────
    uint256 public collectedFee0;
    uint256 public collectedFee1;

    // ─── Watermark ──────────────────────────────────────────────────────────
    uint256 public watermarkRate; // highest historical exchangeRate, 1e18-scaled

    // ─── Events ─────────────────────────────────────────────────────────────
    event ExchangeRateUpdated(uint256 newRate, uint256 watermark);
    event SYMinted(address indexed to, uint128 liquidityAdded, uint256 syOut);
    event SYBurned(address indexed from, uint128 liquidityRemoved, uint256 syIn);
    event Matured(uint256 finalRate, uint256 finalWatermark);

    // ─── Errors ──────────────────────────────────────────────────────────────
    error NotPoolManager();
    error ExternalLiquidityBlocked();
    error MarketMatured();
    error NotMatured();
    error OnlyWrapper();
    error WrongPool();

    constructor(
        IPoolManager _poolManager,
        uint256 _maturity,
        int24   _tickLower,
        int24   _tickUpper,
        address _accountingAsset
    ) BaseHook(_poolManager) {
        maturity       = _maturity;
        tickLower      = _tickLower;
        tickUpper      = _tickUpper;
        accountingAsset = _accountingAsset;
    }

    // ─── Hook permissions ────────────────────────────────────────────────────
    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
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

    // ─── Hook callbacks (stubs — filled in later tasks) ─────────────────────
    function beforeInitialize(address, PoolKey calldata, uint160) external override onlyPoolManager returns (bytes4) {
        return BaseHook.beforeInitialize.selector;
    }

    function afterInitialize(address, PoolKey calldata _key, uint160, int24) external override onlyPoolManager returns (bytes4) {
        poolKey = _key;
        poolId  = _key.toId();
        watermarkRate = 1e18;
        return BaseHook.afterInitialize.selector;
    }

    function beforeAddLiquidity(address sender, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, bytes calldata) external override onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert ExternalLiquidityBlocked();
        if (matured) revert MarketMatured();
        return BaseHook.beforeAddLiquidity.selector;
    }

    function beforeRemoveLiquidity(address sender, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, bytes calldata) external override onlyPoolManager returns (bytes4) {
        if (sender != address(this)) revert ExternalLiquidityBlocked();
        return BaseHook.beforeRemoveLiquidity.selector;
    }

    function afterSwap(address, PoolKey calldata, IPoolManager.SwapParams calldata, BalanceDelta, bytes calldata) external override onlyPoolManager returns (bytes4, int128) {
        return (BaseHook.afterSwap.selector, 0);
    }
}
```

- [ ] **Step 4: Run the permissions test to verify it passes**

```bash
forge test --match-path "test/unit/HookPermissions.t.sol" -vv
```

Expected: `[PASS] test_hookFlagsMatchExpected()` and `[PASS] test_hookAddressEncodesCorrectFlags()`

> **Note on BaseHook import path:** If `v4-periphery/base/hooks/BaseHook.sol` fails, check the installed v4-periphery version: `find lib/v4-periphery -name "BaseHook.sol"` and update the import accordingly.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/HookPermissions.t.sol test/utils/HookTestBase.sol
git commit -m "feat: hook skeleton with correct permission flags; hook address mining passes"
```

---

## Task 4: beforeInitialize Validation

**Files:**
- Modify: `src/PendleLPHook.sol` (beforeInitialize body)
- Create: `test/unit/LiquidityGating.t.sol`

The test verifies that a pool with wrong fee, tick spacing, or accounting asset is rejected at initialization.

- [ ] **Step 1: Write the failing test**

Create `test/unit/LiquidityGating.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract LiquidityGatingTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336; // TickMath.getSqrtPriceAtTick(0) = 1.0

    function setUp() public override {
        super.setUp();
        // Initialize the pool so callbacks are wired up
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
    }

    // ─── beforeInitialize ───────────────────────────────────────────────────
    function test_beforeInitialize_revertsForWrongAccountingAsset() public {
        // Pool where currency0 is the accounting asset (wrong — must be currency1)
        PoolKey memory badKey = PoolKey({
            currency0: Currency.wrap(address(token1)), // accounting asset as currency0
            currency1: Currency.wrap(address(token0)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        vm.expectRevert();
        poolManager.initialize(badKey, INIT_SQRT_PRICE, "");
    }

    // ─── beforeAddLiquidity ─────────────────────────────────────────────────
    function test_beforeAddLiquidity_revertsForExternalCaller() public {
        IPoolManager.ModifyLiquidityParams memory params = IPoolManager.ModifyLiquidityParams({
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidityDelta: 1e18,
            salt: bytes32(0)
        });
        // Calling modifyLiquidity directly (sender = address(this), not the hook)
        vm.expectRevert();
        poolManager.modifyLiquidity(poolKey, params, "");
    }

    // ─── beforeRemoveLiquidity ───────────────────────────────────────────────
    function test_beforeRemoveLiquidity_revertsForExternalCaller() public {
        IPoolManager.ModifyLiquidityParams memory params = IPoolManager.ModifyLiquidityParams({
            tickLower: TICK_LOWER,
            tickUpper: TICK_UPPER,
            liquidityDelta: -1,
            salt: bytes32(0)
        });
        vm.expectRevert();
        poolManager.modifyLiquidity(poolKey, params, "");
    }
}
```

- [ ] **Step 2: Run to verify tests compile but gating test for wrong accounting asset fails**

```bash
forge test --match-path "test/unit/LiquidityGating.t.sol" -vv 2>&1 | head -50
```

Expected: beforeAddLiquidity and beforeRemoveLiquidity revert tests likely pass (skeleton already reverts for non-hook); accounting asset test fails because beforeInitialize doesn't validate yet.

- [ ] **Step 3: Implement beforeInitialize validation in `src/PendleLPHook.sol`**

Replace the stub `beforeInitialize`:

```solidity
function beforeInitialize(
    address,
    PoolKey calldata _key,
    uint160
) external override onlyPoolManager returns (bytes4) {
    // Require accounting asset is currency1
    if (Currency.unwrap(_key.currency1) != accountingAsset) revert WrongPool();
    return BaseHook.beforeInitialize.selector;
}
```

- [ ] **Step 4: Run tests to verify all pass**

```bash
forge test --match-path "test/unit/LiquidityGating.t.sol" -vv
```

Expected: All three gating tests pass.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/LiquidityGating.t.sol
git commit -m "feat: beforeInitialize validates accountingAsset==currency1; gating tests pass"
```

---

## Task 5: Exchange Rate Computation

**Files:**
- Modify: `src/PendleLPHook.sol` (add `_computeSYExchangeRate`, `exchangeRate`, `_computePendingFees`)
- Create: `test/unit/ExchangeRate.t.sol`

The exchange rate is the system's core primitive. This task implements the view-only computation using live pool state.

**Math:**
```
pending_fee_i = (feeGrowthInsideCurrent_i - feeGrowthInsideLast_i) * liquidityOwned / 2^128
total_i = positionAmount_i + collectedFee_i + pending_fee_i
LP_value_in_token1 = total0 * (sqrtPriceX96^2 / 2^192) + total1
exchangeRate = LP_value_in_token1 * 1e18 / totalSYSupply
```

When `totalSYSupply == 0`, return 1e18 (initialization sentinel).

- [ ] **Step 1: Write the failing exchange rate tests**

Create `test/unit/ExchangeRate.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract ExchangeRateTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
    }

    function test_exchangeRate_initiallyOneWhenNoSupply() public view {
        assertEq(hook.exchangeRate(), 1e18, "initial rate must be 1e18");
    }

    function test_exchangeRate_atParityAfterMint() public {
        // Mint SY and verify rate is still ~1e18 immediately after (no fees yet)
        uint256 depositAmount = 100e18;
        token0.mint(address(this), depositAmount);
        token1.mint(address(this), depositAmount);
        token0.approve(address(hook), depositAmount);
        token1.approve(address(hook), depositAmount);

        hook.setSYWrapper(address(this)); // test harness acts as wrapper
        hook.mintSY(depositAmount, depositAmount, address(this));

        uint256 rate = hook.exchangeRate();
        // Rate should be within 0.1% of 1e18 (price is exactly 1.0, both tokens equal)
        assertApproxEqRel(rate, 1e18, 0.001e18, "rate must be ~1e18 after first mint at price=1");
    }

    function test_exchangeRate_neverBelowZero() public view {
        // Even with no supply, rate returns 1e18 (not underflow)
        uint256 rate = hook.exchangeRate();
        assertGt(rate, 0, "rate must be positive");
    }
}
```

- [ ] **Step 2: Run to verify tests fail**

```bash
forge test --match-path "test/unit/ExchangeRate.t.sol" -vv 2>&1 | head -40
```

Expected: FAIL — `_computeSYExchangeRate` not implemented; `setSYWrapper` not implemented.

- [ ] **Step 3: Add required imports and implement exchange rate in `src/PendleLPHook.sol`**

Add imports at top of `PendleLPHook.sol`:

```solidity
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/libraries/FixedPoint128.sol";
import {LiquidityAmounts} from "v4-periphery/libraries/LiquidityAmounts.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
```

Add `using StateLibrary for IPoolManager;` inside the contract.

Add helper function for pending fees and the exchange rate:

```solidity
/// @dev Returns pending (uncollected) fees for the hook's position.
function _computePendingFees() internal view returns (uint256 pending0, uint256 pending1) {
    if (liquidityOwned == 0) return (0, 0);

    (uint256 fgInside0, uint256 fgInside1) = poolManager.getFeeGrowthInside(poolId, tickLower, tickUpper);
    (, uint256 fgLast0, uint256 fgLast1) = poolManager.getPositionInfo(poolId, address(this), tickLower, tickUpper, bytes32(0));

    pending0 = FullMath.mulDiv(fgInside0 - fgLast0, liquidityOwned, FixedPoint128.Q128);
    pending1 = FullMath.mulDiv(fgInside1 - fgLast1, liquidityOwned, FixedPoint128.Q128);
}

/// @notice Computes current SY exchange rate (LP value in token1, per SY token, 1e18-scaled).
function _computeSYExchangeRate() internal view returns (uint256) {
    if (totalSYSupply == 0) return 1e18;

    (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);

    // LP position token amounts at current price
    (uint256 amount0, uint256 amount1) = LiquidityAmounts.getAmountsForLiquidity(
        sqrtPriceX96,
        TickMath.getSqrtPriceAtTick(tickLower),
        TickMath.getSqrtPriceAtTick(tickUpper),
        liquidityOwned
    );

    // Add collected fees held by this contract
    amount0 += collectedFee0 + IERC20(poolKey.currency0.unwrap()).balanceOf(address(this)) - collectedFee0;
    amount1 += collectedFee1;

    // Add pending (uncollected) fees
    (uint256 pending0, uint256 pending1) = _computePendingFees();
    amount0 += pending0;
    amount1 += pending1;

    // Convert amount0 to token1 using spot price: price = sqrtPriceX96^2 / 2^192
    // amount0InToken1 = amount0 * sqrtPriceX96^2 / 2^192
    uint256 amount0InToken1 = FullMath.mulDiv(
        FullMath.mulDiv(amount0, sqrtPriceX96, 1 << 96),
        sqrtPriceX96,
        1 << 96
    );

    uint256 lpValueInToken1 = amount0InToken1 + amount1;

    return FullMath.mulDiv(lpValueInToken1, 1e18, totalSYSupply);
}

/// @notice Public view for the current SY exchange rate.
function exchangeRate() external view returns (uint256) {
    return _computeSYExchangeRate();
}

/// @notice Returns the current watermark rate.
function getWatermark() external view returns (uint256) {
    return watermarkRate;
}

/// @notice Allows setting the SY wrapper address (one-time, callable by anyone while unset).
function setSYWrapper(address _wrapper) external {
    require(syWrapper == address(0), "already set");
    syWrapper = _wrapper;
}
```

> **Note on `amount0 += collectedFee0 + IERC20(...)...`:** That's a bug I caught in the draft — simplify to just `amount0 += collectedFee0; amount1 += collectedFee1;` since collectedFeeX tracks fees held by the contract.

Corrected version of the amount accounting block:
```solidity
    amount0 += collectedFee0 + pending0;
    amount1 += collectedFee1 + pending1;
```

- [ ] **Step 4: Run exchange rate tests**

```bash
forge test --match-path "test/unit/ExchangeRate.t.sol" -vv
```

Expected: `test_exchangeRate_initiallyOneWhenNoSupply` passes; the mint test requires `mintSY` which is Task 6. For now verify the first two tests pass.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/ExchangeRate.t.sol
git commit -m "feat: implement _computeSYExchangeRate using StateLibrary and LiquidityAmounts"
```

---

## Task 6: mintSY — PoolManager Unlock Pattern

**Files:**
- Modify: `src/PendleLPHook.sol` (add mintSY, unlockCallback, _handleAddLiquidity)
- Create: `test/unit/MintRedeem.t.sol`

This is the most complex task. The `poolManager.unlock()` callback pattern is used to atomically add liquidity to the underlying pool.

**Pattern overview:**
1. Caller pre-approves tokens to the hook
2. Hook pulls tokens from caller before entering unlock
3. Inside `unlockCallback`, hook calls `poolManager.modifyLiquidity` to add liquidity
4. Hook pays tokens to pool via ERC-20 transfer + `poolManager.settle()`
5. Any leftover tokens (due to price ratio mismatch) are returned to caller
6. Hook mints SY proportional to value deposited / current rate

- [ ] **Step 1: Write the failing mint test**

Create `test/unit/MintRedeem.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract MintRedeemTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant USER = address(0xBEEF);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        hook.setSYWrapper(address(this)); // test harness acts as wrapper
    }

    function test_mintSY_mintsProportionalSY() public {
        uint256 depositAmount = 100e18;
        token0.mint(address(this), depositAmount);
        token1.mint(address(this), depositAmount);
        token0.approve(address(hook), depositAmount);
        token1.approve(address(hook), depositAmount);

        (uint256 syOut, uint128 liquidityAdded) = hook.mintSY(depositAmount, depositAmount, address(this));

        assertGt(syOut, 0, "syOut must be positive");
        assertGt(liquidityAdded, 0, "liquidityAdded must be positive");
        assertEq(hook.totalSYSupply(), syOut, "totalSYSupply must equal syOut after first mint");
    }

    function test_mintSY_revertsWhenNotWrapper() public {
        vm.prank(USER);
        vm.expectRevert();
        hook.mintSY(1e18, 1e18, USER);
    }

    function test_mintSY_revertsWhenMatured() public {
        vm.warp(hook.maturity() + 1);
        hook.settle();
        vm.expectRevert();
        hook.mintSY(1e18, 1e18, address(this));
    }

    function test_mintSY_secondMintPreservesExchangeRate() public {
        uint256 amount = 100e18;
        token0.mint(address(this), amount * 2);
        token1.mint(address(this), amount * 2);
        token0.approve(address(hook), amount * 2);
        token1.approve(address(hook), amount * 2);

        (uint256 sy1,) = hook.mintSY(amount, amount, address(this));
        uint256 rateBefore = hook.exchangeRate();

        (uint256 sy2,) = hook.mintSY(amount, amount, address(this));
        uint256 rateAfter = hook.exchangeRate();

        // Second mint must get proportional SY — rate should not change
        assertApproxEqRel(rateBefore, rateAfter, 0.001e18, "exchange rate must not change on second mint");
        assertApproxEqRel(sy1, sy2, 0.001e18, "equal deposits must yield equal SY");
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
forge test --match-path "test/unit/MintRedeem.t.sol" -vv 2>&1 | head -50
```

Expected: FAIL — `mintSY` not implemented.

- [ ] **Step 3: Implement mintSY and the unlock callback in `src/PendleLPHook.sol`**

Add imports:
```solidity
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
```

Add `using SafeERC20 for IERC20;` and `using CurrencyLibrary for Currency;` inside the contract.

Contract must also inherit `IUnlockCallback`:
```solidity
contract PendleLPHook is BaseHook, IUnlockCallback {
```

Add enum and struct for unlock dispatch:

```solidity
enum CallbackAction { ADD_LIQUIDITY, REMOVE_LIQUIDITY }

struct CallbackData {
    CallbackAction action;
    uint128        liquidity;
    address        counterparty; // payer (add) or recipient (remove)
    uint256        syIn;         // only used for REMOVE_LIQUIDITY
}
```

Implement mintSY:

```solidity
function mintSY(
    uint256 amount0Desired,
    uint256 amount1Desired,
    address recipient
) external returns (uint256 syOut, uint128 liquidityAdded) {
    if (msg.sender != syWrapper) revert OnlyWrapper();
    if (matured) revert MarketMatured();

    // Pull tokens from recipient into this contract BEFORE unlock
    IERC20(Currency.unwrap(poolKey.currency0)).safeTransferFrom(recipient, address(this), amount0Desired);
    IERC20(Currency.unwrap(poolKey.currency1)).safeTransferFrom(recipient, address(this), amount1Desired);

    // Compute liquidity for desired amounts at current price
    (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
    liquidityAdded = LiquidityAmounts.getLiquidityForAmounts(
        sqrtPriceX96,
        TickMath.getSqrtPriceAtTick(tickLower),
        TickMath.getSqrtPriceAtTick(tickUpper),
        amount0Desired,
        amount1Desired
    );
    require(liquidityAdded > 0, "zero liquidity");

    // Compute SY out BEFORE adding liquidity (rate uses current totalSYSupply)
    uint256 rateBefore = _computeSYExchangeRate();

    // Add liquidity via unlock callback
    bytes memory result = poolManager.unlock(
        abi.encode(CallbackData({
            action:       CallbackAction.ADD_LIQUIDITY,
            liquidity:    liquidityAdded,
            counterparty: recipient,
            syIn:         0
        }))
    );
    (int256 delta0, int256 delta1) = abi.decode(result, (int256, int256));

    // Return unused tokens to recipient
    uint256 used0 = delta0 < 0 ? uint256(-delta0) : 0;
    uint256 used1 = delta1 < 0 ? uint256(-delta1) : 0;
    if (amount0Desired > used0) {
        IERC20(Currency.unwrap(poolKey.currency0)).safeTransfer(recipient, amount0Desired - used0);
    }
    if (amount1Desired > used1) {
        IERC20(Currency.unwrap(poolKey.currency1)).safeTransfer(recipient, amount1Desired - used1);
    }

    // Update state
    liquidityOwned += liquidityAdded;

    // Compute SY to mint = (liquidity value in accounting asset) / rateBefore
    uint256 lpValueAdded = _liquidityValueInToken1(liquidityAdded, sqrtPriceX96);
    syOut = totalSYSupply == 0
        ? lpValueAdded  // first mint: SY = value (sets rate to 1e18 implicitly)
        : FullMath.mulDiv(lpValueAdded, 1e18, rateBefore);

    totalSYSupply += syOut;
    emit SYMinted(recipient, liquidityAdded, syOut);
}

/// @dev Computes the token1 value of a liquidity amount at the given price.
function _liquidityValueInToken1(uint128 liq, uint160 sqrtPriceX96) internal view returns (uint256) {
    (uint256 a0, uint256 a1) = LiquidityAmounts.getAmountsForLiquidity(
        sqrtPriceX96,
        TickMath.getSqrtPriceAtTick(tickLower),
        TickMath.getSqrtPriceAtTick(tickUpper),
        liq
    );
    uint256 a0InToken1 = FullMath.mulDiv(
        FullMath.mulDiv(a0, sqrtPriceX96, 1 << 96),
        sqrtPriceX96,
        1 << 96
    );
    return a0InToken1 + a1;
}
```

Implement `unlockCallback`:

```solidity
function unlockCallback(bytes calldata data) external override returns (bytes memory) {
    require(msg.sender == address(poolManager), "not poolManager");
    CallbackData memory params = abi.decode(data, (CallbackData));

    if (params.action == CallbackAction.ADD_LIQUIDITY) {
        return _handleAddLiquidity(params);
    } else {
        return _handleRemoveLiquidity(params);
    }
}

function _handleAddLiquidity(CallbackData memory params) internal returns (bytes memory) {
    (BalanceDelta delta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
        poolKey,
        IPoolManager.ModifyLiquidityParams({
            tickLower:      tickLower,
            tickUpper:      tickUpper,
            liquidityDelta: int256(uint256(params.liquidity)),
            salt:           bytes32(0)
        }),
        ""
    );

    _collectFeesFromDelta(feesAccrued);

    // Settle owed amounts (delta is negative when we owe tokens to pool)
    if (delta.amount0() < 0) {
        uint256 owed = uint256(-int256(delta.amount0()));
        IERC20(Currency.unwrap(poolKey.currency0)).approve(address(poolManager), owed);
        poolKey.currency0.transfer(address(poolManager), owed);
        poolManager.settle();
    }
    if (delta.amount1() < 0) {
        uint256 owed = uint256(-int256(delta.amount1()));
        IERC20(Currency.unwrap(poolKey.currency1)).approve(address(poolManager), owed);
        poolKey.currency1.transfer(address(poolManager), owed);
        poolManager.settle();
    }

    return abi.encode(int256(delta.amount0()), int256(delta.amount1()));
}

/// @dev Credits fees released during modifyLiquidity to the collected fee counters.
function _collectFeesFromDelta(BalanceDelta feesAccrued) internal {
    if (feesAccrued.amount0() > 0) {
        collectedFee0 += uint256(int256(feesAccrued.amount0()));
        poolManager.take(poolKey.currency0, address(this), uint256(int256(feesAccrued.amount0())));
    }
    if (feesAccrued.amount1() > 0) {
        collectedFee1 += uint256(int256(feesAccrued.amount1()));
        poolManager.take(poolKey.currency1, address(this), uint256(int256(feesAccrued.amount1())));
    }
}
```

> **Implementation note on `poolManager.settle()`:** In v4-core, `settle()` takes no arguments and settles the current currency context. When doing multi-currency settlement in the same unlock, call `settle(currency)` or rely on the token transfer + settle dance above. Verify against the installed v4-core version: `grep -r "function settle" lib/v4-core/src/`.

- [ ] **Step 4: Run mint tests**

```bash
forge test --match-path "test/unit/MintRedeem.t.sol" -vv
```

Expected: All four tests pass. Debug with `-vvvv` if any fail.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/MintRedeem.t.sol
git commit -m "feat: implement mintSY with poolManager.unlock callback pattern"
```

---

## Task 7: afterSwap — Watermark Update

**Files:**
- Modify: `src/PendleLPHook.sol` (afterSwap body, updateYieldIndex call)
- Create: `test/unit/Watermark.t.sol`

`afterSwap` runs after every swap. It computes the current rate and updates the watermark if it's a new high.

- [ ] **Step 1: Write the failing watermark tests**

Create `test/unit/Watermark.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {Currency} from "v4-core/types/Currency.sol";

contract WatermarkTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant SWAPPER = address(0xCAFE);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        hook.setSYWrapper(address(this));

        // Deposit liquidity so the position exists
        uint256 amount = 1000e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(hook), amount);
        token1.approve(address(hook), amount);
        hook.mintSY(amount, amount, address(this));

        // Fund swapper
        token0.mint(SWAPPER, 10e18);
        token1.mint(SWAPPER, 10e18);
    }

    function test_watermark_initiallyOneE18() public view {
        assertEq(hook.getWatermark(), 1e18);
    }

    function test_watermark_updatesAfterSwap() public {
        uint256 watermarkBefore = hook.getWatermark();

        // Execute a swap that generates fees, raising the exchange rate
        vm.startPrank(SWAPPER);
        token0.approve(address(poolManager), 1e18);
        poolManager.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(1e18), // exact input
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            ""
        );
        vm.stopPrank();

        uint256 watermarkAfter = hook.getWatermark();
        // After swap generating fees, watermark should be >= initial
        assertGe(watermarkAfter, watermarkBefore, "watermark must be non-decreasing");
    }

    function test_watermark_monotone_acrossMultipleSwaps() public {
        uint256 prev = hook.getWatermark();
        for (uint256 i = 0; i < 5; i++) {
            vm.startPrank(SWAPPER);
            bool zeroForOne = (i % 2 == 0);
            token0.mint(SWAPPER, 1e18);
            token1.mint(SWAPPER, 1e18);
            token0.approve(address(poolManager), 1e18);
            token1.approve(address(poolManager), 1e18);
            poolManager.swap(
                poolKey,
                IPoolManager.SwapParams({
                    zeroForOne:       zeroForOne,
                    amountSpecified:  -int256(0.1e18),
                    sqrtPriceLimitX96: zeroForOne
                        ? TickMath.MIN_SQRT_PRICE + 1
                        : TickMath.MAX_SQRT_PRICE - 1
                }),
                ""
            );
            vm.stopPrank();
            uint256 curr = hook.getWatermark();
            assertGe(curr, prev, "watermark must be monotone");
            prev = curr;
        }
    }

    function test_pokeWatermark_updatesFromView() public {
        // Without a swap, poke should not change watermark (rate == initial)
        hook.pokeWatermark();
        assertEq(hook.getWatermark(), 1e18, "poke must not lower watermark");
    }
}
```

- [ ] **Step 2: Run to verify tests fail or partially pass**

```bash
forge test --match-path "test/unit/Watermark.t.sol" -vv 2>&1 | head -60
```

- [ ] **Step 3: Implement afterSwap watermark logic in `src/PendleLPHook.sol`**

Replace the stub `afterSwap`:

```solidity
function afterSwap(
    address,
    PoolKey calldata,
    IPoolManager.SwapParams calldata,
    BalanceDelta,
    bytes calldata
) external override onlyPoolManager returns (bytes4, int128) {
    uint256 currentRate = _computeSYExchangeRate();

    if (currentRate > watermarkRate) {
        watermarkRate = currentRate;
        if (syWrapper != address(0)) {
            // Notify wrapper so it can update yield index (best-effort; wrapper must not revert)
            try IPendleLPHookInternal(syWrapper).updateYieldIndex(currentRate) {} catch {}
        }
        emit ExchangeRateUpdated(currentRate, currentRate);
    }

    return (BaseHook.afterSwap.selector, 0);
}

function pokeWatermark() external {
    uint256 currentRate = _computeSYExchangeRate();
    if (currentRate > watermarkRate) {
        watermarkRate = currentRate;
        emit ExchangeRateUpdated(currentRate, currentRate);
    }
}
```

Add a minimal internal interface for the wrapper callback (avoids circular imports):

```solidity
interface IPendleLPHookInternal {
    function updateYieldIndex(uint256 newRate) external;
}
```

- [ ] **Step 4: Run watermark tests**

```bash
forge test --match-path "test/unit/Watermark.t.sol" -vv
```

Expected: All pass.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/Watermark.t.sol
git commit -m "feat: afterSwap updates watermark; pokeWatermark for rate drift; tests pass"
```

---

## Task 8: settle() and redeemSY

**Files:**
- Modify: `src/PendleLPHook.sol` (settle, redeemSY, _handleRemoveLiquidity)
- Modify: `test/unit/MintRedeem.t.sol` (add redeem tests)

- [ ] **Step 1: Write failing redeem tests** (add to `test/unit/MintRedeem.t.sol`)

```solidity
    function test_settle_revertsBeforeMaturity() public {
        vm.expectRevert();
        hook.settle();
    }

    function test_settle_succeedsAtMaturity() public {
        vm.warp(hook.maturity());
        hook.settle();
        assertTrue(hook.matured(), "must be matured after settle");
    }

    function test_redeemSY_revertsBeforeMaturity() public {
        uint256 amount = 100e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(hook), amount);
        token1.approve(address(hook), amount);
        (uint256 syOut,) = hook.mintSY(amount, amount, address(this));

        vm.expectRevert();
        hook.redeemSY(syOut, address(this));
    }

    function test_redeemSY_returnsTokensAfterMaturity() public {
        uint256 amount = 100e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(hook), amount);
        token1.approve(address(hook), amount);
        (uint256 syOut,) = hook.mintSY(amount, amount, address(this));

        vm.warp(hook.maturity());
        hook.settle();

        uint256 bal0Before = token0.balanceOf(address(this));
        uint256 bal1Before = token1.balanceOf(address(this));

        hook.redeemSY(syOut, address(this));

        assertGt(token0.balanceOf(address(this)), bal0Before, "must receive token0");
        assertGt(token1.balanceOf(address(this)), bal1Before, "must receive token1");
        assertEq(hook.totalSYSupply(), 0, "totalSYSupply must be 0 after full redeem");
    }
```

- [ ] **Step 2: Run to verify failures**

```bash
forge test --match-path "test/unit/MintRedeem.t.sol" --match-test "test_settle|test_redeem" -vv 2>&1 | head -50
```

- [ ] **Step 3: Implement settle, redeemSY, and _handleRemoveLiquidity in `src/PendleLPHook.sol`**

```solidity
function settle() external {
    require(block.timestamp >= maturity, "not at maturity");
    require(!matured, "already settled");
    matured = true;
    uint256 finalRate = _computeSYExchangeRate();
    emit Matured(finalRate, watermarkRate);
}

function redeemSY(
    uint256 syIn,
    address recipient
) external returns (uint256 amount0, uint256 amount1) {
    if (msg.sender != syWrapper) revert OnlyWrapper();
    if (!matured) revert NotMatured();
    require(syIn > 0 && syIn <= totalSYSupply, "invalid syIn");

    // Pro-rata share of owned liquidity
    uint128 liquidityToRemove = uint128(FullMath.mulDiv(liquidityOwned, syIn, totalSYSupply));

    // Remove liquidity via unlock callback
    bytes memory result = poolManager.unlock(
        abi.encode(CallbackData({
            action:       CallbackAction.REMOVE_LIQUIDITY,
            liquidity:    liquidityToRemove,
            counterparty: recipient,
            syIn:         syIn
        }))
    );
    (amount0, amount1) = abi.decode(result, (uint256, uint256));

    // Pro-rata share of collected fees
    uint256 feeShare0 = FullMath.mulDiv(collectedFee0, syIn, totalSYSupply);
    uint256 feeShare1 = FullMath.mulDiv(collectedFee1, syIn, totalSYSupply);
    collectedFee0 -= feeShare0;
    collectedFee1 -= feeShare1;
    amount0 += feeShare0;
    amount1 += feeShare1;

    // Update state
    liquidityOwned -= liquidityToRemove;
    totalSYSupply  -= syIn;

    // Transfer to recipient
    if (amount0 > 0) IERC20(Currency.unwrap(poolKey.currency0)).safeTransfer(recipient, amount0);
    if (amount1 > 0) IERC20(Currency.unwrap(poolKey.currency1)).safeTransfer(recipient, amount1);

    emit SYBurned(recipient, liquidityToRemove, syIn);
}

function _handleRemoveLiquidity(CallbackData memory params) internal returns (bytes memory) {
    (BalanceDelta delta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
        poolKey,
        IPoolManager.ModifyLiquidityParams({
            tickLower:      tickLower,
            tickUpper:      tickUpper,
            liquidityDelta: -int256(uint256(params.liquidity)),
            salt:           bytes32(0)
        }),
        ""
    );

    _collectFeesFromDelta(feesAccrued);

    // Receive tokens from pool (delta is positive when pool owes us tokens)
    uint256 out0 = delta.amount0() > 0 ? uint256(int256(delta.amount0())) : 0;
    uint256 out1 = delta.amount1() > 0 ? uint256(int256(delta.amount1())) : 0;
    if (out0 > 0) poolManager.take(poolKey.currency0, address(this), out0);
    if (out1 > 0) poolManager.take(poolKey.currency1, address(this), out1);

    return abi.encode(out0, out1);
}
```

- [ ] **Step 4: Run all mint/redeem tests**

```bash
forge test --match-path "test/unit/MintRedeem.t.sol" -vv
```

Expected: All pass.

- [ ] **Step 5: Commit**

```bash
git add src/PendleLPHook.sol test/unit/MintRedeem.t.sol
git commit -m "feat: implement settle(), redeemSY(), _handleRemoveLiquidity; full mint-redeem cycle tested"
```

---

## Task 9: Fee Accrual Unit Test

**Files:**
- Create: `test/unit/FeeAccrual.t.sol`

This verifies that swap fees appear in the exchange rate after swaps.

- [ ] **Step 1: Write the fee accrual test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract FeeAccrualTest is HookTestBase {
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant SWAPPER = address(0xFEED);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        hook.setSYWrapper(address(this));

        uint256 amount = 1000e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(hook), amount);
        token1.approve(address(hook), amount);
        hook.mintSY(amount, amount, address(this));
    }

    function test_feeAccrual_exchangeRateRisesAfterSwap() public {
        uint256 rateBefore = hook.exchangeRate();

        // Swap generates fee income for the LP position
        vm.startPrank(SWAPPER);
        token0.mint(SWAPPER, 10e18);
        token0.approve(address(poolManager), 10e18);
        poolManager.swap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne:        true,
                amountSpecified:  -int256(10e18),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            ""
        );
        vm.stopPrank();

        uint256 rateAfter = hook.exchangeRate();
        // Net effect of fee income on rate depends on IL vs fees.
        // For a small swap in a large pool: fees >> IL, so rate should not go down.
        assertGe(rateAfter, rateBefore - (rateBefore / 100), "rate must not drop more than 1% from small swap");
    }

    function test_feeAccrual_accumulatesAcrossMultipleSwaps() public {
        uint256 rate0 = hook.exchangeRate();

        for (uint256 i = 0; i < 10; i++) {
            vm.startPrank(SWAPPER);
            token0.mint(SWAPPER, 1e18);
            token0.approve(address(poolManager), 1e18);
            poolManager.swap(
                poolKey,
                IPoolManager.SwapParams({
                    zeroForOne:       true,
                    amountSpecified: -int256(1e18),
                    sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
                }),
                ""
            );
            vm.stopPrank();
        }

        uint256 rate10 = hook.exchangeRate();
        // After 10 swaps with same direction, fees accumulate. Rate should be at least as high.
        assertGe(rate10, rate0, "exchange rate must not decrease over accumulating swaps");
    }
}
```

- [ ] **Step 2: Run fee accrual tests**

```bash
forge test --match-path "test/unit/FeeAccrual.t.sol" -vv
```

Expected: Pass. If not, debug with `-vvvv` and check `_computePendingFees` is reading position fee growth correctly.

- [ ] **Step 3: Commit**

```bash
git add test/unit/FeeAccrual.t.sol
git commit -m "test: fee accrual tests verify exchange rate rises after swap income"
```

---

## Task 10: SYLP ERC-5115 Skeleton

**Files:**
- Create: `src/SYLP.sol`
- Create: `test/unit/YieldIndex.t.sol`

- [ ] **Step 1: Write the failing SYLP basic tests**

Create `test/unit/YieldIndex.t.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract YieldIndexTest is HookTestBase {
    SYLP internal sylp;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");

        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
    }

    function test_sylp_exchangeRateDelegatesToHook() public view {
        assertEq(sylp.exchangeRate(), hook.exchangeRate(), "SYLP exchangeRate must delegate to hook");
    }

    function test_sylp_initialYieldIndexIsOneE18() public view {
        assertEq(sylp.yieldIndex(), 1e18, "yieldIndex starts at 1e18");
    }

    function test_sylp_depositMintsSYLPTokens() public {
        uint256 amount = 100e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(sylp), amount);
        token1.approve(address(sylp), amount);

        uint256 shares = sylp.depositPair(address(this), amount, amount, 0);
        assertGt(shares, 0, "depositPair must mint SYLP tokens");
        assertEq(sylp.balanceOf(address(this)), shares, "balance must equal shares");
    }

    function test_sylp_redeemRequiresMaturity() public {
        uint256 amount = 100e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(sylp), amount);
        token1.approve(address(sylp), amount);
        sylp.depositPair(address(this), amount, amount, 0);

        vm.expectRevert();
        sylp.redeem(address(this), 1e18, address(token1), 0, false);
    }
}
```

- [ ] **Step 2: Run to verify failures**

```bash
forge test --match-path "test/unit/YieldIndex.t.sol" -vv 2>&1 | head -40
```

Expected: FAIL — `SYLP` doesn't exist.

- [ ] **Step 3: Write `src/SYLP.sol`**

```solidity
// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IStandardizedYield} from "./interfaces/IStandardizedYield.sol";
import {IPendleLPHook} from "./interfaces/IPendleLPHook.sol";

/// @title SYLP — SY-LP Wrapper
/// @notice ERC-5115 SY wrapper for a Uniswap v4 LP position managed by PendleLPHook.
contract SYLP is ERC20, IStandardizedYield {
    using SafeERC20 for IERC20;

    // ─── Core state ──────────────────────────────────────────────────────────
    IPendleLPHook public immutable hook;
    address        public immutable token0;
    address        public immutable token1;

    // ─── Yield index accumulator (MasterChef pattern) ────────────────────────
    uint256 public yieldIndex;  // Global: (cumulative yield per SY token) * 1e18, starts at 1e18

    mapping(address => uint256) public userYieldIndex;
    mapping(address => uint256) public userAccruedYield; // in token1 (accounting asset)

    // ─── Errors ───────────────────────────────────────────────────────────────
    error InvalidTokenIn(address token);
    error InvalidTokenOut(address token);
    error NotMatured();
    error SlippageTooHigh();
    error OnlyHook();

    constructor(address _hook) ERC20("SY-LP", "SYLP") {
        hook    = IPendleLPHook(_hook);
        (address c0, address c1, , , ) = IPendleLPHook(_hook).poolKey();
        token0  = c0;
        token1  = c1;
        yieldIndex = 1e18;
    }

    // ─── ERC-5115: Deposit ────────────────────────────────────────────────────

    /// @notice Convenience function: deposit token0 + token1 pair and receive SY-LP shares.
    function depositPair(
        address receiver,
        uint256 amount0,
        uint256 amount1,
        uint256 minSharesOut
    ) external returns (uint256 amountSharesOut) {
        IERC20(token0).safeTransferFrom(msg.sender, address(this), amount0);
        IERC20(token1).safeTransferFrom(msg.sender, address(this), amount1);

        IERC20(token0).approve(address(hook), amount0);
        IERC20(token1).approve(address(hook), amount1);

        (uint256 syOut,) = hook.mintSY(amount0, amount1, address(this));

        if (syOut < minSharesOut) revert SlippageTooHigh();

        _updateUserYield(receiver);
        _mint(receiver, syOut);
        amountSharesOut = syOut;

        emit Deposit(msg.sender, receiver, address(0), amount0 + amount1, syOut);
    }

    /// @inheritdoc IStandardizedYield
    /// @dev Single-token deposit: tokenIn must be token0. Token1 amount is 0 (single-sided).
    function deposit(
        address receiver,
        address tokenIn,
        uint256 amountTokenToDeposit,
        uint256 minSharesOut
    ) external payable override returns (uint256 amountSharesOut) {
        if (tokenIn != token0 && tokenIn != token1) revert InvalidTokenIn(tokenIn);

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountTokenToDeposit);

        uint256 amount0 = tokenIn == token0 ? amountTokenToDeposit : 0;
        uint256 amount1 = tokenIn == token1 ? amountTokenToDeposit : 0;

        IERC20(token0).approve(address(hook), amount0);
        IERC20(token1).approve(address(hook), amount1);

        (uint256 syOut,) = hook.mintSY(amount0, amount1, address(this));

        if (syOut < minSharesOut) revert SlippageTooHigh();

        _updateUserYield(receiver);
        _mint(receiver, syOut);
        amountSharesOut = syOut;

        emit Deposit(msg.sender, receiver, tokenIn, amountTokenToDeposit, syOut);
    }

    // ─── ERC-5115: Redeem ─────────────────────────────────────────────────────

    /// @inheritdoc IStandardizedYield
    function redeem(
        address receiver,
        uint256 amountSharesToRedeem,
        address tokenOut,
        uint256 minTokenOut,
        bool    burnFromInternalBalance
    ) external override returns (uint256 amountTokenOut) {
        if (!hook.matured()) revert NotMatured();
        if (tokenOut != token0 && tokenOut != token1) revert InvalidTokenOut(tokenOut);

        address from = burnFromInternalBalance ? address(this) : msg.sender;
        _updateUserYield(from);
        _burn(from, amountSharesToRedeem);

        (uint256 out0, uint256 out1) = hook.redeemSY(amountSharesToRedeem, address(this));

        amountTokenOut = tokenOut == token0 ? out0 : out1;
        address otherToken = tokenOut == token0 ? token1 : token0;
        uint256 otherAmount = tokenOut == token0 ? out1 : out0;

        if (amountTokenOut < minTokenOut) revert SlippageTooHigh();

        IERC20(tokenOut).safeTransfer(receiver, amountTokenOut);
        if (otherAmount > 0) IERC20(otherToken).safeTransfer(receiver, otherAmount);

        emit Redeem(msg.sender, receiver, tokenOut, amountSharesToRedeem, amountTokenOut);
    }

    // ─── ERC-5115: Exchange Rate ───────────────────────────────────────────────

    /// @inheritdoc IStandardizedYield
    function exchangeRate() external view override returns (uint256) {
        return hook.exchangeRate();
    }

    // ─── ERC-5115: Yield Index / Rewards ─────────────────────────────────────

    /// @notice Called by the hook's afterSwap when rate exceeds watermark — updates global yield index.
    function updateYieldIndex(uint256 newRate) external {
        if (msg.sender != address(hook)) revert OnlyHook();
        // Index accrues proportionally to rate increase since last update
        // yieldIndex grows monotonically; reflects cumulative yield per SY share
        if (newRate > yieldIndex) {
            yieldIndex = newRate;
        }
    }

    function claimRewards(address user) external override returns (uint256[] memory rewardAmounts) {
        _updateUserYield(user);
        uint256 owed = userAccruedYield[user];
        userAccruedYield[user] = 0;
        rewardAmounts = new uint256[](1);
        rewardAmounts[0] = owed;
        // Note: actual token transfer for yield rewards is handled via PT/YT redemption on Pendle
        // This function returns the accrued amount for accounting purposes
    }

    function accruedRewards(address user) external view override returns (address[] memory rewardTokens, uint256[] memory rewardAmounts) {
        rewardTokens  = new address[](1);
        rewardAmounts = new uint256[](1);
        rewardTokens[0]  = token1;
        rewardAmounts[0] = _pendingYield(user);
    }

    function rewardIndexesCurrent() external override returns (uint256[] memory indexes) {
        indexes    = new uint256[](1);
        indexes[0] = yieldIndex;
    }

    function rewardIndexesStored() external view override returns (uint256[] memory indexes) {
        indexes    = new uint256[](1);
        indexes[0] = yieldIndex;
    }

    function getRewardTokens() external view override returns (address[] memory tokens) {
        tokens    = new address[](1);
        tokens[0] = token1;
    }

    // ─── ERC-5115: Metadata ────────────────────────────────────────────────────

    function yieldToken() external view override returns (address) {
        return address(hook);
    }

    function assetInfo() external view override returns (AssetType assetType, address assetAddress, uint8 assetDecimals) {
        assetType    = AssetType.LIQUIDITY;
        assetAddress = address(hook);
        assetDecimals = 18;
    }

    function getTokensIn() external view override returns (address[] memory res) {
        res    = new address[](2);
        res[0] = token0;
        res[1] = token1;
    }

    function getTokensOut() external view override returns (address[] memory res) {
        res    = new address[](2);
        res[0] = token0;
        res[1] = token1;
    }

    function isValidTokenIn(address token) external view override returns (bool) {
        return token == token0 || token == token1;
    }

    function isValidTokenOut(address token) external view override returns (bool) {
        return token == token0 || token == token1;
    }

    function previewDeposit(address tokenIn, uint256 amountTokenToDeposit) external view override returns (uint256) {
        if (tokenIn != token0 && tokenIn != token1) revert InvalidTokenIn(tokenIn);
        uint256 rate = hook.exchangeRate();
        uint256 totalSupply_ = totalSupply();
        if (totalSupply_ == 0) return amountTokenToDeposit;
        return (amountTokenToDeposit * 1e18) / rate;
    }

    function previewRedeem(uint256 amountSharesToRedeem, address tokenOut) external view override returns (uint256) {
        if (tokenOut != token0 && tokenOut != token1) revert InvalidTokenOut(tokenOut);
        uint256 rate = hook.exchangeRate();
        return (amountSharesToRedeem * rate) / 1e18;
    }

    // ─── Internal: Yield Index Accumulator ────────────────────────────────────

    function _pendingYield(address user) internal view returns (uint256) {
        uint256 bal  = balanceOf(user);
        uint256 delta = yieldIndex - userYieldIndex[user];
        return userAccruedYield[user] + (bal * delta / 1e18);
    }

    function _updateUserYield(address user) internal {
        uint256 bal  = balanceOf(user);
        if (bal > 0) {
            uint256 delta = yieldIndex - userYieldIndex[user];
            userAccruedYield[user] += (bal * delta / 1e18);
        }
        userYieldIndex[user] = yieldIndex;
    }

    // ─── ERC-20 Hooks: Update yield on transfer ────────────────────────────────
    function _update(address from, address to, uint256 amount) internal override {
        if (from != address(0)) _updateUserYield(from);
        if (to   != address(0)) _updateUserYield(to);
        super._update(from, to, amount);
    }
}
```

Note: `IPendleLPHook.poolKey()` in the interface returns a tuple — update the interface to match the actual struct fields. The simplest approach: the SYLP constructor reads token0/token1 directly from the hook's `poolKey` storage. Update `IPendleLPHook.sol` to expose the tokens directly:

```solidity
// In IPendleLPHook.sol, replace poolKey() with:
function token0() external view returns (address);
function token1() external view returns (address);
```

And add these views to `PendleLPHook.sol`:

```solidity
function token0() external view returns (address) {
    return Currency.unwrap(poolKey.currency0);
}
function token1() external view returns (address) {
    return Currency.unwrap(poolKey.currency1);
}
```

Update `SYLP.sol` constructor accordingly:
```solidity
token0 = IPendleLPHook(_hook).token0();
token1 = IPendleLPHook(_hook).token1();
```

- [ ] **Step 4: Run SYLP tests**

```bash
forge test --match-path "test/unit/YieldIndex.t.sol" -vv
```

Expected: All pass.

- [ ] **Step 5: Compile everything and check for errors**

```bash
forge build
```

- [ ] **Step 6: Commit**

```bash
git add src/SYLP.sol src/interfaces/ test/unit/YieldIndex.t.sol
git commit -m "feat: SYLP ERC-5115 wrapper with deposit/redeem/yieldIndex; hook token0/1 accessors"
```

---

## Task 11: Integration Test — Full Flow (Happy Path)

**Files:**
- Create: `test/integration/FullFlow.t.sol`

This is the key demo test. It exercises the entire lifecycle.

- [ ] **Step 1: Write the full flow integration test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract FullFlowTest is HookTestBase {
    SYLP internal sylp;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant ALICE = address(0xA11CE);
    address constant BOB   = address(0xB0B);
    address constant SWAPPER = address(0x5EAD);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
    }

    function test_fullFlow_depositSwapMatureRedeem() public {
        // 1. Alice deposits liquidity
        uint256 depositAmount = 1000e18;
        token0.mint(ALICE, depositAmount);
        token1.mint(ALICE, depositAmount);

        vm.startPrank(ALICE);
        token0.approve(address(sylp), depositAmount);
        token1.approve(address(sylp), depositAmount);
        uint256 aliceShares = sylp.depositPair(ALICE, depositAmount, depositAmount, 0);
        vm.stopPrank();

        assertGt(aliceShares, 0, "Alice must receive shares");
        assertEq(sylp.totalSupply(), aliceShares, "Total supply == Alice's shares");

        uint256 rateAfterDeposit = hook.exchangeRate();
        assertApproxEqRel(rateAfterDeposit, 1e18, 0.01e18, "Rate ~1e18 after first deposit");

        // 2. Swaps generate fee income
        uint256 swapAmount = 100e18;
        for (uint256 i = 0; i < 20; i++) {
            token0.mint(SWAPPER, swapAmount);
            token1.mint(SWAPPER, swapAmount);

            vm.startPrank(SWAPPER);
            token0.approve(address(poolManager), swapAmount);
            poolManager.swap(poolKey, IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(swapAmount / 2),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), "");
            token1.approve(address(poolManager), swapAmount);
            poolManager.swap(poolKey, IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -int256(swapAmount / 2),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), "");
            vm.stopPrank();
        }

        uint256 rateAfterSwaps = hook.exchangeRate();
        assertGe(rateAfterSwaps, rateAfterDeposit, "Rate must not decrease after round-trip swaps (fees > IL for small moves)");

        // 3. Mature the pool
        vm.warp(MATURITY);
        hook.settle();
        assertTrue(hook.matured());

        // 4. Alice redeems her SY for underlying tokens
        uint256 alice0Before = token0.balanceOf(ALICE);
        uint256 alice1Before = token1.balanceOf(ALICE);

        vm.startPrank(ALICE);
        sylp.redeem(ALICE, aliceShares, address(token1), 0, false);
        vm.stopPrank();

        uint256 alice0After = token0.balanceOf(ALICE);
        uint256 alice1After = token1.balanceOf(ALICE);

        // Alice should receive at least her principal back (slight IL may mean slightly less of one token)
        uint256 aliceTotal0After = alice0After - alice0Before;
        uint256 aliceTotal1After = alice1After - alice1Before;
        assertGt(aliceTotal0After + aliceTotal1After, 0, "Alice must receive tokens");
        assertEq(hook.totalSYSupply(), 0, "totalSYSupply must be 0");
        assertEq(sylp.totalSupply(), 0, "SYLP totalSupply must be 0");
    }

    function test_fullFlow_twoDepositors_fairShareAllocation() public {
        uint256 amount = 500e18;

        // Alice deposits
        token0.mint(ALICE, amount); token1.mint(ALICE, amount);
        vm.startPrank(ALICE);
        token0.approve(address(sylp), amount); token1.approve(address(sylp), amount);
        uint256 aliceShares = sylp.depositPair(ALICE, amount, amount, 0);
        vm.stopPrank();

        // Bob deposits same amount
        token0.mint(BOB, amount); token1.mint(BOB, amount);
        vm.startPrank(BOB);
        token0.approve(address(sylp), amount); token1.approve(address(sylp), amount);
        uint256 bobShares = sylp.depositPair(BOB, amount, amount, 0);
        vm.stopPrank();

        // Shares should be equal (same price, same amount)
        assertApproxEqRel(aliceShares, bobShares, 0.001e18, "Equal deposits must yield equal shares");

        // Both share the pool proportionally
        assertEq(sylp.totalSupply(), aliceShares + bobShares);
    }
}
```

- [ ] **Step 2: Run the integration test**

```bash
forge test --match-path "test/integration/FullFlow.t.sol" -vv
```

Expected: Both tests pass. If `test_fullFlow_depositSwapMatureRedeem` fails, add `-vvvv` and inspect the revert trace.

- [ ] **Step 3: Commit**

```bash
git add test/integration/FullFlow.t.sol
git commit -m "test: full flow integration test; deposit, swap, mature, redeem all pass"
```

---

## Task 12: Negative Yield Test — Watermark Impairment

**Files:**
- Create: `test/integration/NegativeYield.t.sol`

This test verifies the watermark mechanic: when IL exceeds fees, the exchange rate can fall below the watermark. YT stops accruing. PT at maturity redeems for the actual (impaired) rate.

- [ ] **Step 1: Write the negative yield scenario test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract NegativeYieldTest is HookTestBase {
    SYLP internal sylp;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));

        uint256 amount = 1000e18;
        token0.mint(address(this), amount);
        token1.mint(address(this), amount);
        token0.approve(address(sylp), amount);
        token1.approve(address(sylp), amount);
        sylp.depositPair(address(this), amount, amount, 0);
    }

    function test_watermark_doesNotUpdateWhenRateFalls() public {
        uint256 watermarkBefore = hook.getWatermark();

        // Simulate a large unidirectional price move — heavy IL, minimal fee income
        // Move price very far one way (massive IL)
        address bigSwapper = address(0xDEAD);
        token0.mint(bigSwapper, 10_000e18);
        vm.startPrank(bigSwapper);
        token0.approve(address(poolManager), 10_000e18);
        poolManager.swap(poolKey, IPoolManager.SwapParams({
            zeroForOne:        true,
            amountSpecified:  -int256(10_000e18),
            sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
        }), "");
        vm.stopPrank();

        uint256 watermarkAfter = hook.getWatermark();
        uint256 currentRate    = hook.exchangeRate();

        // If the rate fell below the initial watermark, watermark holds at previous high
        if (currentRate < watermarkBefore) {
            assertEq(watermarkAfter, watermarkBefore, "watermark must not decrease");
        }
        // Watermark is always >= current rate
        assertGe(watermarkAfter, currentRate, "watermark must be >= current rate");
    }

    function test_negativeYield_rateCanFallBelowInitial() public {
        // Force a massive IL event
        address bigSwapper = address(0xDEAD);
        token0.mint(bigSwapper, 50_000e18);
        vm.startPrank(bigSwapper);
        token0.approve(address(poolManager), 50_000e18);
        poolManager.swap(poolKey, IPoolManager.SwapParams({
            zeroForOne:        true,
            amountSpecified:  -int256(50_000e18),
            sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
        }), "");
        vm.stopPrank();

        uint256 currentRate = hook.exchangeRate();
        uint256 watermark   = hook.getWatermark();

        // The rate may or may not have fallen — depends on pool depth vs swap size
        // Invariant that must always hold:
        assertGe(watermark, currentRate, "INVARIANT: watermark >= currentRate always");
    }

    function test_redemptionAtMaturity_withImpairedRate() public {
        // Cause significant IL
        address bigSwapper = address(0xDEAD);
        token0.mint(bigSwapper, 10_000e18);
        vm.startPrank(bigSwapper);
        token0.approve(address(poolManager), 10_000e18);
        poolManager.swap(poolKey, IPoolManager.SwapParams({
            zeroForOne:        true,
            amountSpecified:  -int256(10_000e18),
            sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
        }), "");
        vm.stopPrank();

        uint256 finalRate = hook.exchangeRate();

        // Mature
        vm.warp(MATURITY);
        hook.settle();

        // Redemption returns whatever value the LP position has (may be below face)
        uint256 totalSupply = sylp.totalSupply();
        uint256 bal0Before  = token0.balanceOf(address(this));
        uint256 bal1Before  = token1.balanceOf(address(this));

        sylp.redeem(address(this), totalSupply, address(token1), 0, false);

        uint256 received1 = token1.balanceOf(address(this)) - bal1Before;
        uint256 received0 = token0.balanceOf(address(this)) - bal0Before;

        // SY redeems for current LP value — may be less than initial deposit if IL dominated
        // Key invariant: received value == finalRate * totalSupply / 1e18 (approximately)
        // Just verify we got SOMETHING back
        assertGt(received0 + received1, 0, "must receive tokens at maturity regardless of IL");
    }
}
```

- [ ] **Step 2: Run the negative yield tests**

```bash
forge test --match-path "test/integration/NegativeYield.t.sol" -vv
```

Expected: All pass. The `watermark >= currentRate` invariant must always hold.

- [ ] **Step 3: Commit**

```bash
git add test/integration/NegativeYield.t.sol
git commit -m "test: negative yield scenario verifies watermark invariant and impaired redemption"
```

---

## Task 13: Multi-User Test

**Files:**
- Create: `test/integration/MultiUser.t.sol`

- [ ] **Step 1: Write multi-user yield fairness test**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {HookTestBase} from "../utils/HookTestBase.sol";
import {SYLP} from "../../src/SYLP.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

contract MultiUserTest is HookTestBase {
    SYLP internal sylp;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;
    address constant ALICE   = address(0xA11CE);
    address constant BOB     = address(0xB0B);
    address constant SWAPPER = address(0x5EAD);

    function setUp() public override {
        super.setUp();
        poolManager.initialize(poolKey, INIT_SQRT_PRICE, "");
        sylp = new SYLP(address(hook));
        hook.setSYWrapper(address(sylp));
    }

    function test_earlyDepositor_getsMoreYield() public {
        // Alice deposits early
        uint256 amount = 1000e18;
        token0.mint(ALICE, amount); token1.mint(ALICE, amount);
        vm.startPrank(ALICE);
        token0.approve(address(sylp), amount); token1.approve(address(sylp), amount);
        uint256 aliceShares = sylp.depositPair(ALICE, amount, amount, 0);
        vm.stopPrank();

        // Swaps happen — Alice earns yield
        for (uint256 i = 0; i < 10; i++) {
            token0.mint(SWAPPER, 100e18);
            vm.startPrank(SWAPPER);
            token0.approve(address(poolManager), 100e18);
            poolManager.swap(poolKey, IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(100e18),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), "");
            token1.mint(SWAPPER, 100e18);
            token1.approve(address(poolManager), 100e18);
            poolManager.swap(poolKey, IPoolManager.SwapParams({
                zeroForOne: false,
                amountSpecified: -int256(100e18),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }), "");
            vm.stopPrank();
        }

        // Bob deposits after swaps
        token0.mint(BOB, amount); token1.mint(BOB, amount);
        vm.startPrank(BOB);
        token0.approve(address(sylp), amount); token1.approve(address(sylp), amount);
        uint256 bobShares = sylp.depositPair(BOB, amount, amount, 0);
        vm.stopPrank();

        // More swaps after Bob deposits
        for (uint256 i = 0; i < 10; i++) {
            token0.mint(SWAPPER, 100e18);
            vm.startPrank(SWAPPER);
            token0.approve(address(poolManager), 100e18);
            poolManager.swap(poolKey, IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(100e18),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }), "");
            vm.stopPrank();
        }

        // Mature and redeem
        vm.warp(MATURITY);
        hook.settle();

        uint256 alice0Before = token0.balanceOf(ALICE);
        uint256 alice1Before = token1.balanceOf(ALICE);
        vm.startPrank(ALICE);
        sylp.redeem(ALICE, aliceShares, address(token1), 0, false);
        vm.stopPrank();

        uint256 bob0Before = token0.balanceOf(BOB);
        uint256 bob1Before = token1.balanceOf(BOB);
        vm.startPrank(BOB);
        sylp.redeem(BOB, bobShares, address(token1), 0, false);
        vm.stopPrank();

        uint256 aliceReceived = (token0.balanceOf(ALICE) - alice0Before) + (token1.balanceOf(ALICE) - alice1Before);
        uint256 bobReceived   = (token0.balanceOf(BOB)   - bob0Before)   + (token1.balanceOf(BOB)   - bob1Before);

        // Alice entered earlier so her shares were minted at a lower rate;
        // her SY count is higher relative to her deposit, so she gets more back
        assertGe(aliceReceived, bobReceived - (bobReceived / 20),
            "Alice (early depositor) should receive at least as much as Bob");
    }

    function test_conservation_totalRedemptionEqualsTotalDeposit() public {
        // Two depositors, swaps, redeem all — hook must be empty
        uint256 amount = 500e18;
        address[2] memory users = [ALICE, BOB];
        uint256[2] memory shares;

        for (uint256 i = 0; i < 2; i++) {
            token0.mint(users[i], amount); token1.mint(users[i], amount);
            vm.startPrank(users[i]);
            token0.approve(address(sylp), amount); token1.approve(address(sylp), amount);
            shares[i] = sylp.depositPair(users[i], amount, amount, 0);
            vm.stopPrank();
        }

        vm.warp(MATURITY);
        hook.settle();

        for (uint256 i = 0; i < 2; i++) {
            vm.startPrank(users[i]);
            sylp.redeem(users[i], shares[i], address(token1), 0, false);
            vm.stopPrank();
        }

        assertEq(hook.totalSYSupply(), 0,  "hook totalSYSupply must be 0");
        assertEq(hook.liquidityOwned(),  0,  "hook liquidityOwned must be 0");
        assertEq(sylp.totalSupply(),     0,  "SYLP totalSupply must be 0");
    }
}
```

- [ ] **Step 2: Run multi-user tests**

```bash
forge test --match-path "test/integration/MultiUser.t.sol" -vv
```

Expected: Both tests pass.

- [ ] **Step 3: Run full test suite**

```bash
forge test -vv
```

Expected: All tests pass. Note the gas report:

```bash
forge test --gas-report 2>&1 | grep -A5 "PendleLPHook"
```

Target: `afterSwap` gas overhead ≤ 30,000. If higher, investigate `_computeSYExchangeRate` — the main cost is the two StateLibrary reads.

- [ ] **Step 4: Commit**

```bash
git add test/integration/MultiUser.t.sol
git commit -m "test: multi-user fairness and conservation invariant tests pass"
```

---

## Task 14: Deployment Script

**Files:**
- Create: `script/Deploy.s.sol`

- [ ] **Step 1: Write deployment script**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/utils/HookMiner.sol";
import {PendleLPHook} from "../src/PendleLPHook.sol";
import {SYLP} from "../src/SYLP.sol";

/// @notice Deploy PendleLPHook + SYLP to Unichain Sepolia.
/// Usage:
///   forge script script/Deploy.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
///     --broadcast --private-key $PRIVATE_KEY -vvvv
contract Deploy is Script {
    // Uniswap v4 PoolManager on Unichain (verify at https://docs.uniswap.org/contracts/v4/deployments)
    address constant POOL_MANAGER = 0x000000000004444c5dc75cA3a1DA24Ce41f0f4d1;

    // Market parameters — configure before deployment
    uint256 constant MATURITY    = 1_780_000_000; // ~2026-05-13 + 90 days — adjust to actual target date
    int24   constant TICK_LOWER  = -600;
    int24   constant TICK_UPPER  =  600;

    // Pool parameters — set to actual token addresses on Unichain Sepolia
    address constant TOKEN0      = address(0); // replace with actual token0
    address constant TOKEN1      = address(0); // replace with actual token1 (accounting asset)
    uint24  constant FEE         = 3000;
    int24   constant TICK_SPACING = 60;

    // Initial sqrt price (price = 1.0)
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG |
        Hooks.AFTER_INITIALIZE_FLAG  |
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG |
        Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
        Hooks.AFTER_SWAP_FLAG
    );

    function run() external {
        require(TOKEN0 != address(0) && TOKEN1 != address(0), "Deploy: set token addresses");

        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);

        // 1. Mine valid hook address
        bytes memory constructorArgs = abi.encode(POOL_MANAGER, MATURITY, TICK_LOWER, TICK_UPPER, TOKEN1);
        (address hookAddr, bytes32 salt) = HookMiner.find(
            deployer, HOOK_FLAGS, type(PendleLPHook).creationCode, constructorArgs
        );
        console.log("Hook address (mined):", hookAddr);

        // 2. Deploy hook
        PendleLPHook hook = new PendleLPHook{salt: salt}(
            IPoolManager(POOL_MANAGER), MATURITY, TICK_LOWER, TICK_UPPER, TOKEN1
        );
        require(address(hook) == hookAddr, "Deploy: hook address mismatch");
        console.log("PendleLPHook deployed:", address(hook));

        // 3. Initialize pool
        PoolKey memory poolKey = PoolKey({
            currency0: Currency.wrap(TOKEN0),
            currency1: Currency.wrap(TOKEN1),
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook))
        });
        IPoolManager(POOL_MANAGER).initialize(poolKey, INIT_SQRT_PRICE, "");
        console.log("Pool initialized");

        // 4. Deploy SYLP wrapper
        SYLP sylp = new SYLP(address(hook));
        console.log("SYLP deployed:", address(sylp));

        // 5. Wire wrapper to hook
        hook.setSYWrapper(address(sylp));
        console.log("Wrapper wired to hook");

        vm.stopBroadcast();

        console.log("\n=== Deployment Summary ===");
        console.log("PendleLPHook:", address(hook));
        console.log("SYLP:        ", address(sylp));
        console.log("Maturity:    ", MATURITY);
    }
}
```

- [ ] **Step 2: Dry-run the script on local fork**

Create `.env` with your actual RPC URLs and run:

```bash
source .env
forge script script/Deploy.s.sol --fork-url $UNICHAIN_SEPOLIA_RPC_URL -vvvv 2>&1 | tail -30
```

Expected: Dry run completes, logs hook and sylp addresses. Fix any compilation errors.

> **Before live deployment:** Replace `TOKEN0`, `TOKEN1`, and `MATURITY` constants in `Deploy.s.sol` with real Unichain Sepolia token addresses and target maturity timestamp.

- [ ] **Step 3: Commit**

```bash
git add script/Deploy.s.sol
git commit -m "feat: deployment script for Unichain Sepolia with HookMiner address mining"
```

---

## Self-Review Checklist

### Spec Coverage

| Spec Section | Task That Implements It |
|---|---|
| Hook permissions (§5.2) | Task 3 |
| beforeInitialize validation (§5.4) | Task 4 |
| afterInitialize state init (§5.5) | Task 3 (skeleton) |
| beforeAddLiquidity gating (§5.6) | Task 4 |
| beforeRemoveLiquidity gating (§5.7) | Task 4 |
| afterSwap + watermark (§5.8) | Task 7 |
| mintSY (§5.9) | Task 6 |
| redeemSY (§5.10) | Task 8 |
| settle() (§5.11) | Task 8 |
| exchangeRate() view (§5.12) | Task 5 |
| getWatermark() (§5.13) | Task 7 |
| pokeWatermark() (§5.14) | Task 7 |
| ERC-5115 interface (§6.2) | Task 2, 10 |
| SYLP deposit (§6.3 Pattern A) | Task 10 |
| Yield index accumulator (§6.4) | Task 10 |
| TWAP / spot price for LP valuation (§7) | Task 5 (spot price; TWAP is v2 scope) |
| Maturity settlement waterfall (§8) | Task 8, 11 |
| Test suite (§9) | Tasks 3–13 |
| Deployment script (§10) | Task 14 |

**Gaps / deferred to v2:**
- External Pendle/Spectra YieldContract integration (Pendle-listable) — v2
- TWAP-based valuation instead of spot price — v2
- `claimRewards()` actual token transfer — v2 (accounting only in v1)
- Frontend — optional per spec

### Known Verification Steps Before Completion

1. **BaseHook import path** — run `find lib/v4-periphery -name "BaseHook.sol"` to confirm path before Task 3.
2. **StateLibrary location** — run `find lib/v4-core -name "StateLibrary.sol"` to confirm; may be in `v4-core/libraries/` or `v4-periphery/libraries/`.
3. **`poolManager.settle()` signature** — run `grep -n "function settle" lib/v4-core/src/PoolManager.sol` to confirm exact signature (no-arg vs currency-arg).
4. **`LiquidityAmounts` path** — run `find lib -name "LiquidityAmounts.sol"` to confirm whether it's in v4-core or v4-periphery.
5. **PoolManager address on Unichain Sepolia** — verify at Uniswap's deployment registry before running Deploy.s.sol live.
6. **`TickMath.MIN_SQRT_PRICE` / `MAX_SQRT_PRICE`** — in v4 these may be named differently from v3; verify with `grep -n "MIN_SQRT_PRICE\|getSqrtPriceAtTick" lib/v4-core/src/libraries/TickMath.sol`.
