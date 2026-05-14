import { useReadContracts } from 'wagmi'
import { ADDRESSES, HOOK_ABI, SYLP_ABI } from '../contracts'

export function usePoolStats() {
  const hookContract = { address: ADDRESSES.HOOK, abi: HOOK_ABI } as const
  const sylpContract = { address: ADDRESSES.SYLP, abi: SYLP_ABI } as const

  const { data, isLoading, refetch } = useReadContracts({
    contracts: [
      { ...hookContract, functionName: 'exchangeRate'   },
      { ...hookContract, functionName: 'getWatermark'   },
      { ...hookContract, functionName: 'maturity'       },
      { ...hookContract, functionName: 'matured'        },
      { ...hookContract, functionName: 'totalSYSupply'  },
      { ...hookContract, functionName: 'liquidityOwned' },
      { ...hookContract, functionName: 'collectedFee0'  },
      { ...hookContract, functionName: 'collectedFee1'  },
      { ...sylpContract, functionName: 'yieldIndex'     },
      { ...sylpContract, functionName: 'totalSupply'    },
    ],
    query: { refetchInterval: 5000 },
  })

  return {
    exchangeRate:   data?.[0].result as bigint | undefined,
    watermark:      data?.[1].result as bigint | undefined,
    maturity:       data?.[2].result as bigint | undefined,
    matured:        data?.[3].result as boolean | undefined,
    totalSYSupply:  data?.[4].result as bigint | undefined,
    liquidityOwned: data?.[5].result as bigint | undefined,
    collectedFee0:  data?.[6].result as bigint | undefined,
    collectedFee1:  data?.[7].result as bigint | undefined,
    yieldIndex:     data?.[8].result as bigint | undefined,
    sylpSupply:     data?.[9].result as bigint | undefined,
    isLoading,
    refetch,
  }
}
