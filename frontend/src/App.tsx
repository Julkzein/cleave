import { ConnectButton } from '@rainbow-me/rainbowkit'
import { useAccount, useChainId, useSwitchChain } from 'wagmi'
import { PoolStats } from './components/PoolStats'
import { DepositPanel } from './components/DepositPanel'
import { RedeemPanel } from './components/RedeemPanel'
import { SwapPanel } from './components/SwapPanel'
import { SplitPanel } from './components/SplitPanel'
import { DebugPanel } from './components/DebugPanel'
import { CHAIN_ID, ADDRESSES } from './contracts'
import { useState } from 'react'

const TAB_LABELS: Record<string, string> = {
  deposit: 'DEPOSIT',
  swap:    'SWAP',
  split:   'SPLIT',
  redeem:  'REDEEM',
}

export default function App() {
  const { isConnected } = useAccount()
  const chainId = useChainId()
  const { switchChain } = useSwitchChain()
  const [tab, setTab] = useState<'deposit' | 'swap' | 'split' | 'redeem'>('deposit')

  const wrongChain = isConnected && chainId !== CHAIN_ID

  return (
    <div style={{ minHeight: '100vh', display: 'flex', flexDirection: 'column', background: '#000' }}>
      {/* Header */}
      <header style={{
        borderBottom: '1px solid var(--border)',
        borderTop: '2px solid var(--accent)',
        padding: '0 1.5rem',
        height: '52px',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        background: 'var(--surface)',
      }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '1rem' }}>
          <span style={{ color: 'var(--accent)', fontWeight: 700, fontSize: '14px', letterSpacing: '0.08em' }}>
            CLEAVE
          </span>
          <span style={{ color: 'var(--muted)', fontSize: '10px', letterSpacing: '0.1em' }}>
            UNISWAP V4 · UNICHAIN SEPOLIA · ERC-5115
          </span>
        </div>
        <ConnectButton chainStatus="icon" showBalance={false} />
      </header>

      {/* Wrong chain banner */}
      {wrongChain && (
        <div style={{
          background: '#1a0a00',
          borderBottom: '1px solid #3a1a00',
          padding: '0.5rem 1.5rem',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          fontSize: '11px',
          letterSpacing: '0.06em',
        }}>
          <span style={{ color: 'var(--amber)' }}>
            WRONG NETWORK — APP REQUIRES UNICHAIN SEPOLIA (CHAIN {CHAIN_ID})
          </span>
          <button
            style={{ background: '#2a1000', color: 'var(--amber)', borderColor: '#3a1a00', padding: '0.25rem 0.7rem' }}
            onClick={() => switchChain({ chainId: CHAIN_ID })}
          >
            SWITCH
          </button>
        </div>
      )}

      {/* Main */}
      <main style={{
        flex: 1,
        maxWidth: '980px',
        width: '100%',
        margin: '0 auto',
        padding: '1.5rem',
        display: 'grid',
        gridTemplateColumns: isConnected ? '1fr 1fr' : '1fr',
        gap: '1.25rem',
        alignItems: 'start',
      }}>
        <PoolStats />

        {isConnected ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '0.75rem' }}>
            {/* Tab bar */}
            <div style={{ display: 'flex', gap: '0', border: '1px solid var(--border)', borderTop: '2px solid var(--accent)' }}>
              {(['deposit', 'swap', 'split', 'redeem'] as const).map(t => (
                <button
                  key={t}
                  style={{
                    flex: 1,
                    borderRadius: 0,
                    border: 'none',
                    borderRight: t !== 'redeem' ? '1px solid var(--border)' : 'none',
                    background: tab === t ? '#001a22' : 'var(--surface)',
                    color: tab === t ? 'var(--accent)' : 'var(--muted)',
                    fontSize: '11px',
                    padding: '0.5rem 0.25rem',
                    letterSpacing: '0.12em',
                    borderBottom: tab === t ? '2px solid var(--accent)' : '2px solid transparent',
                  }}
                  onClick={() => setTab(t)}
                >
                  {TAB_LABELS[t]}
                </button>
              ))}
            </div>

            {tab === 'deposit' ? <DepositPanel />
              : tab === 'swap'   ? <SwapPanel />
              : tab === 'split'  ? <SplitPanel />
              : <RedeemPanel />}
            <DebugPanel />
          </div>
        ) : (
          <div className="card" style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '1rem', padding: '2.5rem 1.5rem', textAlign: 'center' }}>
            <div style={{ color: 'var(--accent)', fontSize: '24px', letterSpacing: '0.2em', fontWeight: 700 }}>[ DISCONNECTED ]</div>
            <div>
              <div style={{ fontWeight: 700, marginBottom: '0.5rem', letterSpacing: '0.08em', color: 'var(--text)' }}>
                CONNECT WALLET TO INTERACT
              </div>
              <div style={{ fontSize: '12px', color: 'var(--muted)', maxWidth: '260px', lineHeight: 1.7 }}>
                Deposit LP tokens, earn swap-fee yield as ERC-5115 SY shares, and redeem at maturity.
              </div>
            </div>
            <ConnectButton />
          </div>
        )}
      </main>

      {/* Footer */}
      <footer style={{
        borderTop: '1px solid var(--border)',
        padding: '0.6rem 1.5rem',
        fontSize: '10px',
        color: 'var(--muted)',
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
        letterSpacing: '0.08em',
        background: 'var(--surface)',
      }}>
        <span>UHI9 — CLEAVE</span>
        <div style={{ display: 'flex', gap: '1.5rem' }}>
          <a href={`https://sepolia.uniscan.xyz/address/${ADDRESSES.HOOK}`} target="_blank" rel="noreferrer">
            HOOK · BLOCKSCOUT ↗
          </a>
          <a href={`https://sepolia.uniscan.xyz/address/${ADDRESSES.SYLP}`} target="_blank" rel="noreferrer">
            SYLP · BLOCKSCOUT ↗
          </a>
        </div>
      </footer>
    </div>
  )
}
