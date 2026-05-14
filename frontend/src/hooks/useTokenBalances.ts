import { useReadContracts } from 'wagmi'
import { ADDRESSES, ERC20_ABI, SYLP_ABI } from '../contracts'

export function useTokenBalances(account: `0x${string}` | undefined) {
  const tok0 = { address: ADDRESSES.TOKEN0, abi: ERC20_ABI } as const
  const tok1 = { address: ADDRESSES.TOKEN1, abi: ERC20_ABI } as const
  const sylp = { address: ADDRESSES.SYLP,   abi: SYLP_ABI  } as const

  const { data, isLoading, refetch } = useReadContracts({
    contracts: account ? [
      { ...tok0, functionName: 'balanceOf',  args: [account] },
      { ...tok1, functionName: 'balanceOf',  args: [account] },
      { ...sylp, functionName: 'balanceOf',  args: [account] },
      { ...tok0, functionName: 'allowance',  args: [account, ADDRESSES.SYLP] },
      { ...tok1, functionName: 'allowance',  args: [account, ADDRESSES.SYLP] },
      { ...sylp, functionName: 'allowance',  args: [account, ADDRESSES.SYLP] },
    ] : [],
    query: { refetchInterval: 5000, enabled: !!account },
  })

  return {
    balance0:   data?.[0].result as bigint | undefined,
    balance1:   data?.[1].result as bigint | undefined,
    sylpBalance:data?.[2].result as bigint | undefined,
    allowance0: data?.[3].result as bigint | undefined,
    allowance1: data?.[4].result as bigint | undefined,
    isLoading,
    refetch,
  }
}
