import { useReadContracts } from 'wagmi'
import { ADDRESSES, ERC20_ABI, SYLP_ABI } from '../contracts'

export function useTokenBalances(account: `0x${string}` | undefined) {
  const tok0 = { address: ADDRESSES.TOKEN0, abi: ERC20_ABI } as const
  const tok1 = { address: ADDRESSES.TOKEN1, abi: ERC20_ABI } as const
  const sylp = { address: ADDRESSES.SYLP,   abi: SYLP_ABI  } as const

  const enabled = !!account

  const { data, isLoading, refetch } = useReadContracts({
    contracts: [
      { ...tok0, functionName: 'balanceOf',  args: [account ?? '0x0000000000000000000000000000000000000000'] },
      { ...tok1, functionName: 'balanceOf',  args: [account ?? '0x0000000000000000000000000000000000000000'] },
      { ...sylp, functionName: 'balanceOf',  args: [account ?? '0x0000000000000000000000000000000000000000'] },
      { ...tok0, functionName: 'allowance',  args: [account ?? '0x0000000000000000000000000000000000000000', ADDRESSES.SYLP] },
      { ...tok1, functionName: 'allowance',  args: [account ?? '0x0000000000000000000000000000000000000000', ADDRESSES.SYLP] },
      { ...sylp, functionName: 'allowance',  args: [account ?? '0x0000000000000000000000000000000000000000', ADDRESSES.SYLP] },
    ] as const,
    query: { refetchInterval: 5000, enabled },
  })

  return {
    balance0:    (data?.[0]?.result ?? undefined) as bigint | undefined,
    balance1:    (data?.[1]?.result ?? undefined) as bigint | undefined,
    sylpBalance: (data?.[2]?.result ?? undefined) as bigint | undefined,
    allowance0:  (data?.[3]?.result ?? undefined) as bigint | undefined,
    allowance1:  (data?.[4]?.result ?? undefined) as bigint | undefined,
    isLoading,
    refetch,
  }
}
