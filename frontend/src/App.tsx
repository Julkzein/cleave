import { ConnectButton } from '@rainbow-me/rainbowkit'
import { useAccount } from 'wagmi'
import { PoolStats } from './components/PoolStats'
import { DepositPanel } from './components/DepositPanel'
import { RedeemPanel } from './components/RedeemPanel'
import { useState } from 'react'

export default function App() {
  const { isConnected } = useAccount()
  const [tab, setTab] = useState<'deposit' | 'redeem'>('deposit')

  return (
    <div style={{ minHeight: '100vh', display: 'flex', flexDirection: 'column' }}>
      {/* Header */}
      <header style={{
        borderBottom: '1px solid var(--border)',
        padding: '0 1.5rem',
        height: '60px',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        background: 'var(--surface)',
      }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem' }}>
          <span style={{ fontSize: '22px' }}>🔗</span>
          <div>
            <div style={{ fontWeight: 800, fontSize: '15px', letterSpacing: '-0.01em' }}>PT-LP / YT-LP Hook</div>
            <div style={{ fontSize: '11px', color: 'var(--muted)' }}>Uniswap v4 · Unichain Sepolia · ERC-5115 SY</div>
          </div>
        </div>
        <ConnectButton chainStatus="icon" showBalance={false} />
      </header>

      {/* Main */}
      <main style={{
        flex: 1,
        maxWidth: '960px',
        width: '100%',
        margin: '0 auto',
        padding: '2rem 1.5rem',
        display: 'grid',
        gridTemplateColumns: isConnected ? '1fr 1fr' : '1fr',
        gap: '1.25rem',
        alignItems: 'start',
      }}>
        {/* Left: pool stats always visible */}
        <PoolStats />

        {/* Right: action tabs */}
        {isConnected ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
            <div style={{ display: 'flex', gap: '0', borderRadius: '8px', overflow: 'hidden', border: '1px solid var(--border)' }}>
              {(['deposit', 'redeem'] as const).map(t => (
                <button
                  key={t}
                  style={{
                    flex: 1,
                    borderRadius: 0,
                    background: tab === t ? 'var(--accent)' : 'var(--surface)',
                    color: tab === t ? '#fff' : 'var(--muted)',
                    textTransform: 'capitalize',
                  }}
                  onClick={() => setTab(t)}
                >
                  {t}
                </button>
              ))}
            </div>
            {tab === 'deposit' ? <DepositPanel /> : <RedeemPanel />}
          </div>
        ) : (
          <div className="card" style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '1rem', padding: '2.5rem 1.5rem', textAlign: 'center' }}>
            <div style={{ fontSize: '40px' }}>🔗</div>
            <div>
              <div style={{ fontWeight: 700, marginBottom: '0.4rem' }}>Connect to interact</div>
              <div style={{ fontSize: '13px', color: 'var(--muted)', maxWidth: '260px' }}>
                Connect your wallet to deposit LP tokens as ERC-5115 SY shares,
                earn swap-fee yield, and redeem at maturity.
              </div>
            </div>
            <ConnectButton />
          </div>
        )}
      </main>

      {/* Footer */}
      <footer style={{
        borderTop: '1px solid var(--border)',
        padding: '0.75rem 1.5rem',
        fontSize: '12px',
        color: 'var(--muted)',
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
      }}>
        <span>UHI9 Hackathon — PT-LP / YT-LP Hook</span>
        <div style={{ display: 'flex', gap: '1rem' }}>
          <a href="https://sepolia.uniscan.xyz/address/0x25C138fe55923485a0CB5507B7a65965E049ba40" target="_blank" rel="noreferrer">Hook ↗</a>
          <a href="https://sepolia.uniscan.xyz/address/0x0BD7eA49aa0E401E1d1c8C01C817d8C59fc3ca88" target="_blank" rel="noreferrer">SYLP ↗</a>
        </div>
      </footer>
    </div>
  )
}
