import { getDefaultConfig } from '@rainbow-me/rainbowkit'
import { defineChain } from 'viem'

export const unichainSepolia = defineChain({
  id: 1301,
  name: 'Unichain Sepolia',
  nativeCurrency: { name: 'Ether', symbol: 'ETH', decimals: 18 },
  rpcUrls: {
    default: { http: ['https://unichain-sepolia-rpc.publicnode.com'] },
  },
  blockExplorers: {
    default: { name: 'Uniscan', url: 'https://sepolia.uniscan.xyz' },
  },
  testnet: true,
})

export const wagmiConfig = getDefaultConfig({
  appName: 'PT-LP / YT-LP Hook',
  projectId: 'ptlp-ytlp-hook-demo',
  chains: [unichainSepolia],
  ssr: false,
})
