import { usePoolStats } from '../hooks/usePoolStats'
import { ADDRESSES } from '../contracts'

function fmt18(v: bigint | undefined): string {
  if (v === undefined) return '—'
  const s = (Number(v) / 1e18).toFixed(6)
  return s
}

function fmtBig(v: bigint | undefined): string {
  if (v === undefined) return '—'
  return (Number(v) / 1e18).toLocaleString(undefined, { maximumFractionDigits: 2 })
}

function Countdown({ maturity }: { maturity: bigint }) {
  const now = BigInt(Math.floor(Date.now() / 1000))
  if (now >= maturity) return <span className="tag tag-red">Expired</span>
  const secs = Number(maturity - now)
  const d = Math.floor(secs / 86400)
  const h = Math.floor((secs % 86400) / 3600)
  const m = Math.floor((secs % 3600) / 60)
  return <span>{d}d {h}h {m}m</span>
}

export function PoolStats() {
  const stats = usePoolStats()

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
        <h2 style={{ fontSize: '1rem', fontWeight: 700, color: '#fff' }}>Pool Stats</h2>
        {stats.isLoading && <span className="spinner" />}
      </div>

      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '0.75rem' }}>
        <StatRow label="Exchange Rate" value={fmt18(stats.exchangeRate)} suffix="e18" />
        <StatRow label="Watermark"     value={fmt18(stats.watermark)}    suffix="e18" />
        <StatRow label="SYLP Supply"   value={fmtBig(stats.sylpSupply)}  />
        <StatRow label="Yield Index"   value={fmt18(stats.yieldIndex)}   suffix="e18" />
        <StatRow label="Liquidity"     value={stats.liquidityOwned !== undefined ? stats.liquidityOwned.toLocaleString() : '—'} />
        <StatRow label="Fees (tok0)"   value={fmtBig(stats.collectedFee0)} />
        <StatRow
          label="Status"
          value={
            stats.matured
              ? <span className="tag tag-red">Matured</span>
              : stats.maturity
              ? <span style={{ color: 'var(--text)' }}><Countdown maturity={stats.maturity} /></span>
              : '—'
          }
        />
        <StatRow
          label="Maturity"
          value={stats.maturity
            ? new Date(Number(stats.maturity) * 1000).toLocaleString()
            : '—'}
        />
      </div>

      <div style={{ marginTop: '0.25rem', paddingTop: '0.75rem', borderTop: '1px solid var(--border)', display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
        <Addr label="Hook"   addr={ADDRESSES.HOOK}  />
        <Addr label="SYLP"   addr={ADDRESSES.SYLP}  />
        <Addr label="mUSDC"  addr={ADDRESSES.TOKEN0} />
        <Addr label="mWETH"  addr={ADDRESSES.TOKEN1} />
      </div>
    </div>
  )
}

function StatRow({ label, value, suffix }: { label: string; value: React.ReactNode; suffix?: string }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
      <span style={{ fontSize: '11px', color: 'var(--muted)', textTransform: 'uppercase', letterSpacing: '0.06em' }}>{label}</span>
      <span style={{ fontWeight: 600, fontVariantNumeric: 'tabular-nums' }}>
        {value}{suffix && <span style={{ fontSize: '11px', color: 'var(--muted)', marginLeft: '3px' }}>{suffix}</span>}
      </span>
    </div>
  )
}

function Addr({ label, addr }: { label: string; addr: string }) {
  const short = `${addr.slice(0, 6)}…${addr.slice(-4)}`
  return (
    <div style={{ display: 'flex', gap: '0.5rem', fontSize: '12px', color: 'var(--muted)' }}>
      <span style={{ width: '44px' }}>{label}</span>
      <a href={`https://sepolia.uniscan.xyz/address/${addr}`} target="_blank" rel="noreferrer" style={{ fontFamily: 'monospace', color: 'var(--muted)' }}>
        {short}
      </a>
    </div>
  )
}
