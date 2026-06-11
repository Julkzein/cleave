# Cleave

Cleave is a Uniswap V4 hook that brings Pendle-style yield tokenization to volatile-pair AMM liquidity positions.

A depositor wraps their LP position as an ERC-5115 Standardized Yield token (SYLP). A companion yield contract then splits SYLP into two tradeable instruments:

**PT-LP** — Principal Token. Redeems for face value at maturity, regardless of impermanent loss.

**YT-LP** — Yield Token. Captures all swap-fee yield accumulated above face value over the market's lifetime.

This lets LPs separate, trade, and hedge the two independent sources of LP return: principal and yield.

Live demo: https://cleave.vercel.app  
Network: Unichain Sepolia (chain 1301)


## Architecture

```
User
 |
 +-- depositPair(token0, token1)
          |
          v
     +---------+   mintSY()    +------------------+
     |  SYLP   |<------------>|  PendleLPHook    |
     | ERC-5115|               |  (V4 NoOp Hook)  |
     +---------+               |                  |
          |                    | holds full-range  |
          | mintPYFromSY()     | LP position       |
          v                    | tracks fees via   |
     +----------------+        | exchangeRate      |
     | YieldContract  |        | watermark =       |
     |                |        | max(rate ever)    |
     | PT-LP -> face  |        +------------------+
     | YT-LP -> yield |
     +----------------+
          |
          v
     At maturity: settle() -> redeemPT() + redeemYT() -> SYLP -> tokens
```

The hook is strictly NoOp: it never modifies swap math. The `afterSwap` callback only reads pool state to update `exchangeRate`, which is defined as total LP value divided by SYLP supply. The watermark is the monotone maximum of all historical exchange rates and freezes when impermanent loss exceeds accumulated fees.


## Impairment

When `exchangeRate < watermark` (IL has exceeded fees), the pool is impaired:

PT-LP redeems 1:1 with SYLP (principal protected).  
YT-LP redeems for zero (yield wiped out).

The UI shows an amber IMPAIRED badge in pool stats and a warning on the Split tab whenever this condition holds.


## Contracts

### Deployed on Unichain Sepolia, maturity 2026-07-11

| Contract | Address |
|---|---|
| PoolManager | 0x00B036B58a818B1BC34d502D3fE730Db729e62AC |
| mUSDC (token0) | 0x479c2f47Bb5FdBae741E398e32c1645853a3aD61 |
| mWETH (token1) | 0x7B89f06645f980ac281eE33758Abd8c2EdD6e302 |
| PendleLPHook | 0x11E498CBc1828c5Ec6F6454F707F61885b393A40 |
| SYLP | 0x20D657e60b9D5CCc20a195F3E9d223417D03FDc2 |
| SwapSimulator | 0x8EDe39fc48eCE9413AA13db1E54E9A68134D535C |
| YieldContract | 0xC8220b751ac4FF5F71eA6214159690a26feC8Bba |
| PT-LP | 0x39831b60CFcaD2a814DbaC2bE3f517a23d33C5c2 |
| YT-LP | 0x006640daad2D43624F61a4537482FD304dCCcfb9 |

The full deployment record is at `deployments/unichain_sepolia.json`.

### Source layout

```
src/
    PendleLPHook.sol        V4 hook: LP custody, fee tracking, exchange rate
    SYLP.sol                ERC-5115 SY wrapper: mints and burns LP shares
    YieldContract.sol       Splits SYLP into PT-LP and YT-LP, settles at maturity
    PTLP.sol                Principal Token (ERC-20, minted by YieldContract only)
    YTLP.sol                Yield Token (ERC-20, MasterChef-style yield index)
    SwapSimulator.sol       Demo helper: self-funded swaps to generate fees or IL
    base/
        BaseHook.sol        V4 hook base (flag declarations, callback routing)
    interfaces/
        IPendleLPHook.sol
        IStandardizedYield.sol    ERC-5115 interface (Pendle spec)
```


## Getting started

### Prerequisites

Foundry: https://book.getfoundry.sh/getting-started/installation  
Node.js 20 or later (frontend only)

### Clone and install

```bash
git clone https://github.com/delforgej/cleave
cd cleave
forge install
```

### Environment

```bash
cp .env.example .env
```

Fill in the following values:

```
PRIVATE_KEY                deployer wallet private key (0x-prefixed)
UNICHAIN_SEPOLIA_RPC_URL   Unichain Sepolia RPC endpoint
ARBITRUM_RPC_URL           Arbitrum One RPC (optional, for Pendle fork tests only)
```


## Building and testing

```bash
forge build
```

```bash
# Unit tests, no network required
forge test --match-path 'test/unit/*' -vv

# Integration tests against live Unichain Sepolia deployment
forge test --match-path test/integration/UnichainSepoliaSmoke.t.sol \
  --fork-url $UNICHAIN_SEPOLIA_RPC_URL -vv

# ERC-5115 compatibility check against Pendle infrastructure on Arbitrum One
forge test --match-path test/integration/PendleMainnetFork.t.sol \
  --fork-url https://arbitrum-one.publicnode.com -vv
```

### Test coverage

| Suite | Tests | Notes |
|---|---|---|
| test/unit/ | ~59 across 10 files | No network, runs in under 5 seconds |
| UnichainSepoliaSmoke.t.sol | 14 | Live Unichain Sepolia fork |
| PendleMainnetFork.t.sol | 7 | Arbitrum One fork |

**Note on Pendle fork tests.** `createYieldContract` is globally locked on Pendle V5 and V6 factories on Arbitrum One and reverts for all callers, including real Pendle SYs. This is a Pendle protocol-level gate, not an interface issue. The fork tests document this finding and verify that SYLP is ERC-5115 conformant at the selector and ABI level.


## Deploying

`DeployFresh.s.sol` redeploys all six contracts against the existing mock tokens and writes `deployments/unichain_sepolia.json`.

```bash
source .env
forge script script/DeployFresh.s.sol \
  --rpc-url $UNICHAIN_SEPOLIA_RPC_URL \
  --broadcast --private-key $PRIVATE_KEY -vvvv
```

Hook addresses must encode specific permission flags in their lower bytes (Uniswap V4 requirement). The script mines a CREATE2 salt automatically via the Arachnid factory.

Flags used: `BEFORE_INITIALIZE | AFTER_INITIALIZE | BEFORE_ADD_LIQUIDITY | BEFORE_REMOVE_LIQUIDITY | AFTER_SWAP`

After deploying, copy the deployment file to the frontend:

```bash
cp deployments/unichain_sepolia.json frontend/src/deployments.json
```

Skipping this step will leave the frontend pointing at the old contracts. It has happened before.


## Frontend

The frontend is a React and Vite application using wagmi v2 and RainbowKit. Contract addresses are read from `frontend/src/deployments.json` at build time.

```bash
cd frontend
npm install
npm run dev        # development server at localhost:5173
npm run build      # production build into dist/
```

### Deploying to Vercel

```bash
cd frontend
vercel --prod
```

The Vercel project (`cleave`) is already linked at `frontend/.vercel/project.json`. The production URL is https://cleave.vercel.app.

Full redeploy sequence:

```bash
# 1. Deploy contracts
source .env
forge script script/DeployFresh.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL --broadcast --private-key $PRIVATE_KEY -vvvv

# 2. Sync deployment file
cp deployments/unichain_sepolia.json frontend/src/deployments.json

# 3. Build and ship
cd frontend && npm run build && vercel --prod
```

### UI tabs

| Tab | Purpose |
|---|---|
| Deposit | Mint test tokens via faucet, approve, deposit token0 and token1 to receive SYLP |
| Swap | Trigger small or large swaps via SwapSimulator to generate fees or IL scenarios |
| Split | Approve SYLP to YieldContract, split into PT-LP and YT-LP, or recombine before maturity |
| Redeem | After maturity: settle the market, redeem PT-LP and YT-LP for SYLP, withdraw SYLP for tokens |


## Redemption math

At settlement, `finalRate = hook.exchangeRate()` is recorded. For each PT-LP and YT-LP pair backed by one SYLP:

| Scenario | PT-LP receives | YT-LP receives |
|---|---|---|
| finalRate >= 1e18 (healthy) | 1e18 / finalRate SYLP | (finalRate - 1e18) / finalRate SYLP |
| finalRate < 1e18 (impaired) | 1 SYLP (face value, worth less than 1 token1) | 0 SYLP |

The two outputs always sum to exactly 1 SYLP per pair.


## ERC-5115 conformance

| Function | Status |
|---|---|
| deposit | conformant |
| redeem | conformant |
| previewDeposit | conformant |
| previewRedeem(address tokenOut, uint256 shares) | conformant, arg order matches spec |
| accruedRewards(address) returns (uint256[]) | conformant, return type matches spec |
| rewardIndexesCurrent() view | conformant |
| rewardIndexesStored() view | conformant |
| getTokensIn / getTokensOut | conformant |
| assetInfo returns LIQUIDITY type | conformant |
| exchangeRate | conformant |


## License

Contracts: GPL-3.0-or-later  
Frontend: MIT
