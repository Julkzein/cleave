export const ADDRESSES = {
  POOL_MANAGER: '0x00B036B58a818B1BC34d502D3fE730Db729e62AC' as const,
  TOKEN0:       '0x479c2f47Bb5FdBae741E398e32c1645853a3aD61' as const,
  TOKEN1:       '0x7B89f06645f980ac281eE33758Abd8c2EdD6e302' as const,
  HOOK:         '0x25C138fe55923485a0CB5507B7a65965E049ba40' as const,
  SYLP:         '0x0BD7eA49aa0E401E1d1c8C01C817d8C59fc3ca88' as const,
} as const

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
