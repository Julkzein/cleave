import { useReadContracts } from 'wagmi'
import { ADDRESSES, YIELD_CONTRACT_ABI, PTLP_ABI, YTLP_ABI } from '../contracts'

const ZERO = '0x0000000000000000000000000000000000000000' as `0x${string}`

export function useYieldState(account: `0x${string}` | undefined) {
  const ycAddr  = ADDRESSES.YIELD_CONTRACT
  const ptAddr  = ADDRESSES.PTLP
  const ytAddr  = ADDRESSES.YTLP
  const enabled = !!(ycAddr && ptAddr && ytAddr)
  const acc     = account ?? ZERO

  const { data, isLoading, refetch } = useReadContracts({
    contracts: enabled ? [
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'settled'         },
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'finalRate'       },
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'finalYieldIndex' },
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'syEscrowed'      },
      { address: ptAddr!, abi: PTLP_ABI,           functionName: 'balanceOf',  args: [acc] },
      { address: ytAddr!, abi: YTLP_ABI,           functionName: 'balanceOf',  args: [acc] },
      { address: ytAddr!, abi: YTLP_ABI,           functionName: 'accruedYield', args: [acc] },
      { address: ptAddr!, abi: PTLP_ABI,           functionName: 'totalSupply' },
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'ptlp'        },
      { address: ycAddr!, abi: YIELD_CONTRACT_ABI, functionName: 'ytlp'        },
      { address: ptAddr!, abi: PTLP_ABI,           functionName: 'allowance', args: [acc, ycAddr!] },
      { address: ytAddr!, abi: YTLP_ABI,           functionName: 'allowance', args: [acc, ycAddr!] },
    ] as const : [],
    query: { refetchInterval: 5000, enabled: enabled && !!account },
  })

  if (!enabled) {
    return {
      deployed: false, settled: false, finalRate: undefined, finalYieldIndex: undefined,
      syEscrowed: undefined, ptBalance: undefined, ytBalance: undefined,
      accruedYield: undefined, ptTotalSupply: undefined,
      ptAllowance: undefined, ytAllowance: undefined,
      isLoading: false, refetch: () => {},
    }
  }

  return {
    deployed:        true,
    settled:         data?.[0]?.result as boolean | undefined,
    finalRate:       data?.[1]?.result as bigint  | undefined,
    finalYieldIndex: data?.[2]?.result as bigint  | undefined,
    syEscrowed:      data?.[3]?.result as bigint  | undefined,
    ptBalance:       data?.[4]?.result as bigint  | undefined,
    ytBalance:       data?.[5]?.result as bigint  | undefined,
    accruedYield:    data?.[6]?.result as bigint  | undefined,
    ptTotalSupply:   data?.[7]?.result as bigint  | undefined,
    ptAllowance:     data?.[10]?.result as bigint | undefined,
    ytAllowance:     data?.[11]?.result as bigint | undefined,
    isLoading,
    refetch,
  }
}
