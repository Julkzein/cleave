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
  if (now >= maturity) return <span className="tag tag-red">EXPIRED</span>
  const secs = Number(maturity - now)
  const d = Math.floor(secs / 86400)
  const h = Math.floor((secs % 86400) / 3600)
  const m = Math.floor((secs % 3600) / 60)
  return <span style={{ color: 'var(--green)' }}>{d}d {h}h {m}m</span>
}

export function PoolStats() {
  const stats = usePoolStats()
  const impaired = stats.exchangeRate !== undefined && stats.watermark !== undefined && stats.exchangeRate < stats.watermark

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.75rem' }}>
      {/* Panel header */}
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', paddingBottom: '0.5rem', borderBottom: '1px solid var(--border)' }}>
        <span style={{ fontSize: '11px', fontWeight: 700, color: 'var(--accent)', letterSpacing: '0.14em' }}>
          POOL STATS
        </span>
        {stats.isLoading && <span className="spinner" />}
      </div>

      {/* Stats grid */}
      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '0.6rem' }}>
        <StatRow
          label="EXCH RATE"
          value={<>
            <span style={{ color: impaired ? 'var(--amber)' : 'var(--accent)' }}>{fmt18(stats.exchangeRate)}</span>
            {impaired && <span style={{ fontSize: '10px', color: 'var(--amber)', marginLeft: '5px' }}>▼WM</span>}
          </>}
          suffix={impaired ? undefined : 'e18'}
        />
        <StatRow label="WATERMARK"   value={<span style={{ color: 'var(--text)' }}>{fmt18(stats.watermark)}</span>}   suffix="e18" />
        <StatRow label="SYLP SUPPLY" value={<span style={{ color: 'var(--text)' }}>{fmtBig(stats.sylpSupply)}</span>} />
        <StatRow label="YIELD IDX"   value={<span style={{ color: 'var(--text)' }}>{fmt18(stats.yieldIndex)}</span>}  suffix="e18" />
        <StatRow label="LIQUIDITY"   value={<span style={{ color: 'var(--text)' }}>{stats.liquidityOwned !== undefined ? stats.liquidityOwned.toLocaleString() : '—'}</span>} />
        <StatRow label="FEES (T0)"   value={<span style={{ color: 'var(--text)' }}>{fmtBig(stats.collectedFee0)}</span>} />
        <StatRow
          label="TTL EXPIRY"
          value={
            stats.matured
              ? <span className="tag tag-red">MATURED</span>
              : stats.maturity
              ? <Countdown maturity={stats.maturity} />
              : <span>—</span>
          }
        />
        <StatRow
          label="MATURITY"
          value={<span style={{ color: 'var(--muted)', fontSize: '11px' }}>
            {stats.maturity ? new Date(Number(stats.maturity) * 1000).toLocaleDateString() : '—'}
          </span>}
        />
      </div>

      {/* Pool health */}
      <div style={{ paddingTop: '0.5rem', borderTop: '1px solid var(--border)' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <span style={{ fontSize: '10px', color: 'var(--muted)', letterSpacing: '0.12em' }}>POOL HEALTH</span>
          {impaired
            ? <span style={{ fontSize: '10px', color: 'var(--amber)', border: '1px solid var(--amber)', padding: '1px 5px', letterSpacing: '0.08em' }}>
                IMPAIRED — IL {'>'} FEES
              </span>
            : stats.exchangeRate !== undefined
            ? <span style={{ fontSize: '10px', color: 'var(--green)', border: '1px solid var(--green)', padding: '1px 5px', letterSpacing: '0.08em' }}>
                HEALTHY
              </span>
            : <span style={{ color: 'var(--muted)' }}>—</span>
          }
        </div>
      </div>

      {/* Addresses */}
      <div style={{ paddingTop: '0.5rem', borderTop: '1px solid var(--border)', display: 'flex', flexDirection: 'column', gap: '0.2rem' }}>
        <Addr label="HOOK"  addr={ADDRESSES.HOOK}  />
        <Addr label="SYLP"  addr={ADDRESSES.SYLP}  />
        {ADDRESSES.YIELD_CONTRACT && <Addr label="YC"    addr={ADDRESSES.YIELD_CONTRACT} />}
        {ADDRESSES.PTLP           && <Addr label="PT-LP" addr={ADDRESSES.PTLP} />}
        {ADDRESSES.YTLP           && <Addr label="YT-LP" addr={ADDRESSES.YTLP} />}
        <Addr label="T0"    addr={ADDRESSES.TOKEN0} />
        <Addr label="T1"    addr={ADDRESSES.TOKEN1} />
      </div>
    </div>
  )
}

function StatRow({ label, value, suffix }: { label: string; value: React.ReactNode; suffix?: string }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
      <span style={{ fontSize: '9px', color: 'var(--muted)', letterSpacing: '0.12em', fontWeight: 700 }}>{label}</span>
      <span style={{ fontVariantNumeric: 'tabular-nums', fontSize: '13px' }}>
        {value}
        {suffix && <span style={{ fontSize: '9px', color: 'var(--muted)', marginLeft: '3px' }}>{suffix}</span>}
      </span>
    </div>
  )
}

function Addr({ label, addr }: { label: string; addr: string }) {
  const short = `${addr.slice(0, 6)}…${addr.slice(-4)}`
  return (
    <div style={{ display: 'flex', gap: '0.5rem', fontSize: '11px', color: 'var(--muted)' }}>
      <span style={{ width: '40px', flexShrink: 0 }}>{label}</span>
      <a
        href={`https://sepolia.uniscan.xyz/address/${addr}`}
        target="_blank"
        rel="noreferrer"
        style={{ color: 'var(--muted)', letterSpacing: '0.03em' }}
      >
        {short}
      </a>
    </div>
  )
}
