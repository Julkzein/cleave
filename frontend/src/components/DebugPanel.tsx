import { useState } from 'react'
import { usePoolStats } from '../hooks/usePoolStats'
import { ADDRESSES, CHAIN_ID, MATURITY } from '../contracts'

function Row({ label, value }: { label: string; value: string }) {
  return (
    <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '11px', gap: '1rem' }}>
      <span style={{ color: 'var(--muted)', flexShrink: 0, letterSpacing: '0.06em' }}>{label}</span>
      <span style={{ wordBreak: 'break-all', textAlign: 'right', color: 'var(--text)', fontVariantNumeric: 'tabular-nums' }}>{value}</span>
    </div>
  )
}

export function DebugPanel() {
  const [open, setOpen] = useState(false)
  const stats = usePoolStats()

  if (!open) {
    return (
      <div style={{ textAlign: 'center' }}>
        <button
          style={{ background: 'transparent', color: 'var(--muted)', fontSize: '10px', border: '1px solid var(--border)', padding: '0.25rem 0.7rem', letterSpacing: '0.1em' }}
          onClick={() => setOpen(true)}
        >
          SHOW DEBUG INFO
        </button>
      </div>
    )
  }

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem', borderTopColor: 'var(--muted)' }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <span style={{ fontSize: '10px', fontWeight: 700, color: 'var(--muted)', letterSpacing: '0.14em' }}>
          DEBUG / RAW STATE
        </span>
        <button
          style={{ background: 'transparent', color: 'var(--muted)', fontSize: '10px', border: '1px solid var(--border)', padding: '0.2rem 0.5rem' }}
          onClick={() => setOpen(false)}
        >
          HIDE
        </button>
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.2rem', borderTop: '1px solid var(--border)', paddingTop: '0.4rem' }}>
        <Row label="CHAIN_ID"      value={String(CHAIN_ID)} />
        <Row label="POOL_MANAGER"  value={ADDRESSES.POOL_MANAGER} />
        <Row label="HOOK"          value={ADDRESSES.HOOK} />
        <Row label="SYLP"         value={ADDRESSES.SYLP} />
        <Row label="TOKEN0"        value={ADDRESSES.TOKEN0} />
        <Row label="TOKEN1"        value={ADDRESSES.TOKEN1} />
        <Row label="SWAP_SIM"      value={ADDRESSES.SWAP_SIMULATOR} />
        <Row label="MATURITY"      value={String(MATURITY)} />
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.2rem', borderTop: '1px solid var(--border)', paddingTop: '0.4rem' }}>
        <Row label="exchangeRate"   value={stats.exchangeRate   !== undefined ? stats.exchangeRate.toString()   : '…'} />
        <Row label="watermark"      value={stats.watermark      !== undefined ? stats.watermark.toString()      : '…'} />
        <Row label="yieldIndex"     value={stats.yieldIndex     !== undefined ? stats.yieldIndex.toString()     : '…'} />
        <Row label="liquidityOwned" value={stats.liquidityOwned !== undefined ? stats.liquidityOwned.toString() : '…'} />
        <Row label="totalSYSupply"  value={stats.totalSYSupply  !== undefined ? stats.totalSYSupply.toString()  : '…'} />
        <Row label="sylpSupply"     value={stats.sylpSupply     !== undefined ? stats.sylpSupply.toString()     : '…'} />
        <Row label="collectedFee0"  value={stats.collectedFee0  !== undefined ? stats.collectedFee0.toString()  : '…'} />
        <Row label="collectedFee1"  value={stats.collectedFee1  !== undefined ? stats.collectedFee1.toString()  : '…'} />
      </div>
    </div>
  )
}
