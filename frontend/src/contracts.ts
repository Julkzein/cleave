import deployments from './deployments.json'

export const ADDRESSES = {
  POOL_MANAGER:    deployments.poolManager   as `0x${string}`,
  TOKEN0:          deployments.token0        as `0x${string}`,
  TOKEN1:          deployments.token1        as `0x${string}`,
  HOOK:            deployments.hook          as `0x${string}`,
  SYLP:            deployments.sylp          as `0x${string}`,
  SWAP_SIMULATOR:  deployments.swapSimulator as `0x${string}`,
  YIELD_CONTRACT:  (deployments as any).yieldContract as `0x${string}` | undefined,
  PTLP:            (deployments as any).ptlp          as `0x${string}` | undefined,
  YTLP:            (deployments as any).ytlp          as `0x${string}` | undefined,
} as const

export const CHAIN_ID = deployments.chainId
export const MATURITY = BigInt(deployments.maturity)

export const HOOK_ABI = [
  { name: 'exchangeRate',   type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'getWatermark',   type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'maturity',       type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'matured',        type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'bool'    }] },
  { name: 'totalSYSupply',  type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'liquidityOwned', type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint128' }] },
  { name: 'collectedFee0',  type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'collectedFee1',  type: 'function', stateMutability: 'view',       inputs: [],                                                                       outputs: [{ type: 'uint256' }] },
  { name: 'settle',         type: 'function', stateMutability: 'nonpayable', inputs: [],                                                                       outputs: [] },
  { name: 'pokeWatermark',  type: 'function', stateMutability: 'nonpayable', inputs: [],                                                                       outputs: [] },
] as const

export const SYLP_ABI = [
  { name: 'balanceOf',   type: 'function', stateMutability: 'view',       inputs: [{ name: 'account', type: 'address' }],                                                                                             outputs: [{ type: 'uint256' }] },
  { name: 'totalSupply', type: 'function', stateMutability: 'view',       inputs: [],                                                                                                                                   outputs: [{ type: 'uint256' }] },
  { name: 'yieldIndex',  type: 'function', stateMutability: 'view',       inputs: [],                                                                                                                                   outputs: [{ type: 'uint256' }] },
  { name: 'allowance',   type: 'function', stateMutability: 'view',       inputs: [{ name: 'owner', type: 'address' }, { name: 'spender', type: 'address' }],                                                         outputs: [{ type: 'uint256' }] },
  { name: 'approve',     type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'spender', type: 'address' }, { name: 'amount', type: 'uint256' }],                                                        outputs: [{ type: 'bool' }] },
  { name: 'depositPair', type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'receiver', type: 'address' }, { name: 'amount0', type: 'uint256' }, { name: 'amount1', type: 'uint256' }, { name: 'minSharesOut', type: 'uint256' }], outputs: [{ type: 'uint256' }] },
  { name: 'redeem',      type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'receiver', type: 'address' }, { name: 'amountSharesToRedeem', type: 'uint256' }, { name: 'tokenOut', type: 'address' }, { name: 'minTokenOut', type: 'uint256' }, { name: 'burnFromInternalBalance', type: 'bool' }], outputs: [{ type: 'uint256' }] },
] as const

export const ERC20_ABI = [
  { name: 'balanceOf',  type: 'function', stateMutability: 'view',       inputs: [{ name: 'account', type: 'address' }],                                                                                             outputs: [{ type: 'uint256' }] },
  { name: 'allowance',  type: 'function', stateMutability: 'view',       inputs: [{ name: 'owner',   type: 'address' }, { name: 'spender', type: 'address' }],                                                       outputs: [{ type: 'uint256' }] },
  { name: 'approve',    type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'spender', type: 'address' }, { name: 'amount',  type: 'uint256' }],                                                       outputs: [{ type: 'bool'    }] },
  { name: 'symbol',     type: 'function', stateMutability: 'view',       inputs: [],                                                                                                                                   outputs: [{ type: 'string'  }] },
  { name: 'mint',       type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'to', type: 'address' }, { name: 'amount', type: 'uint256' }],                                                              outputs: [] },
] as const

export const SWAP_SIMULATOR_ABI = [
  { name: 'simulateSmallSwap', type: 'function', stateMutability: 'nonpayable', inputs: [],                                          outputs: [] },
  { name: 'simulateLargeSwap', type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'zeroForOne', type: 'bool' }],      outputs: [] },
] as const

export const YIELD_CONTRACT_ABI = [
  { name: 'settled',          type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'bool'    }] },
  { name: 'finalRate',        type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'uint256' }] },
  { name: 'finalYieldIndex',  type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'uint256' }] },
  { name: 'syEscrowed',       type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'uint256' }] },
  { name: 'ptlp',             type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'address' }] },
  { name: 'ytlp',             type: 'function', stateMutability: 'view',       inputs: [],                                                              outputs: [{ type: 'address' }] },
  { name: 'mintPYFromSY',     type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'syAmount', type: 'uint256' }],                         outputs: [{ name: 'ptOut', type: 'uint256' }, { name: 'ytOut', type: 'uint256' }] },
  { name: 'redeemPYToSY',     type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'amount',   type: 'uint256' }],                         outputs: [{ name: 'syOut', type: 'uint256' }] },
  { name: 'settleAtMaturity', type: 'function', stateMutability: 'nonpayable', inputs: [],                                                              outputs: [] },
  { name: 'redeemPT',         type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'ptAmount', type: 'uint256' }],                         outputs: [{ name: 'syOut', type: 'uint256' }] },
  { name: 'redeemYT',         type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'ytAmount', type: 'uint256' }],                         outputs: [{ name: 'syOut', type: 'uint256' }] },
] as const

export const PTLP_ABI = [
  { name: 'balanceOf',  type: 'function', stateMutability: 'view',       inputs: [{ name: 'account', type: 'address' }],                                                             outputs: [{ type: 'uint256' }] },
  { name: 'totalSupply',type: 'function', stateMutability: 'view',       inputs: [],                                                                                                   outputs: [{ type: 'uint256' }] },
  { name: 'allowance',  type: 'function', stateMutability: 'view',       inputs: [{ name: 'owner', type: 'address' }, { name: 'spender', type: 'address' }],                         outputs: [{ type: 'uint256' }] },
  { name: 'approve',    type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'spender', type: 'address' }, { name: 'amount', type: 'uint256' }],                        outputs: [{ type: 'bool'    }] },
] as const

export const YTLP_ABI = [
  { name: 'balanceOf',      type: 'function', stateMutability: 'view',       inputs: [{ name: 'account', type: 'address' }],                                                         outputs: [{ type: 'uint256' }] },
  { name: 'totalSupply',    type: 'function', stateMutability: 'view',       inputs: [],                                                                                               outputs: [{ type: 'uint256' }] },
  { name: 'allowance',      type: 'function', stateMutability: 'view',       inputs: [{ name: 'owner', type: 'address' }, { name: 'spender', type: 'address' }],                     outputs: [{ type: 'uint256' }] },
  { name: 'approve',        type: 'function', stateMutability: 'nonpayable', inputs: [{ name: 'spender', type: 'address' }, { name: 'amount', type: 'uint256' }],                    outputs: [{ type: 'bool'    }] },
  { name: 'accruedYield',   type: 'function', stateMutability: 'view',       inputs: [{ name: 'user',    type: 'address' }],                                                          outputs: [{ type: 'uint256' }] },
  { name: 'userYieldIndex', type: 'function', stateMutability: 'view',       inputs: [{ name: 'user',    type: 'address' }],                                                          outputs: [{ type: 'uint256' }] },
] as const
