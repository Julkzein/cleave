import { useState, useCallback } from 'react'
import { useAccount, useWriteContract, useWaitForTransactionReceipt, usePublicClient } from 'wagmi'
import { ADDRESSES, SYLP_ABI, YIELD_CONTRACT_ABI, PTLP_ABI, YTLP_ABI } from '../contracts'
import { useTokenBalances } from '../hooks/useTokenBalances'
import { useYieldState } from '../hooks/useYieldState'
import { usePoolStats } from '../hooks/usePoolStats'

function fmt(v: bigint | undefined, decimals = 4) {
  if (v === undefined) return '—'
  return (Number(v) / 1e18).toFixed(decimals)
}

function fmt6(v: bigint | undefined) {
  if (v === undefined) return '—'
  const n = Number(v) / 1e18
  if (n === 0) return '0'
  if (n < 0.000001) return '<0.000001'
  return n.toFixed(6)
}

export function SplitPanel() {
  const { address } = useAccount()
  const balances  = useTokenBalances(address)
  const ys        = useYieldState(address)
  const stats     = usePoolStats()

  const [splitAmt, setSplitAmt]   = useState('')
  const [hash, setHash]           = useState<`0x${string}` | undefined>()
  const [status, setStatus]       = useState<string | null>(null)
  const [step, setStep]           = useState<'idle' | 'approving' | 'splitting' | 'recombining'>('idle')

  const { writeContractAsync } = useWriteContract()
  const { isLoading: isPending } = useWaitForTransactionReceipt({ hash })
  const publicClient = usePublicClient()

  const ycAddr = ADDRESSES.YIELD_CONTRACT
  const sylpBal    = balances.sylpBalance ?? 0n
  const ptBal      = ys.ptBalance ?? 0n
  const ytBal      = ys.ytBalance ?? 0n
  const accrued    = ys.accruedYield ?? 0n
  const isMatured  = stats.matured ?? false

  const splitAmtBig = (() => {
    try {
      const n = parseFloat(splitAmt)
      if (!isNaN(n) && n > 0) return BigInt(Math.floor(n * 1e18))
    } catch {}
    return 0n
  })()

  const handleSplit = useCallback(async () => {
    if (!address || !ycAddr || splitAmtBig === 0n) return
    try {
      const currentAllowance = await publicClient!.readContract({
        address: ADDRESSES.SYLP,
        abi: SYLP_ABI,
        functionName: 'allowance',
        args: [address, ycAddr as `0x${string}`],
      }) as bigint

      if (currentAllowance < splitAmtBig) {
        setStep('approving')
        setStatus('APPROVING SYLP…')
        const a = await writeContractAsync({
          address: ADDRESSES.SYLP,
          abi: SYLP_ABI,
          functionName: 'approve',
          args: [ycAddr, splitAmtBig],
        })
        setHash(a)
        await publicClient!.waitForTransactionReceipt({ hash: a })
      }

      setStep('splitting')
      setStatus('SPLITTING INTO PT + YT…')
      const h = await writeContractAsync({
        address: ycAddr,
        abi: YIELD_CONTRACT_ABI,
        functionName: 'mintPYFromSY',
        args: [splitAmtBig],
      })
      setHash(h)
      setStatus('SPLIT OK ✓')
      balances.refetch()
      ys.refetch()
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    } finally {
      setStep('idle')
    }
  }, [address, ycAddr, splitAmtBig, writeContractAsync, publicClient, balances, ys])

  const handleRecombine = useCallback(async () => {
    if (!address || !ycAddr) return
    const amt = ptBal < ytBal ? ptBal : ytBal
    if (amt === 0n) return
    try {
      setStep('recombining')
      setStatus('RECOMBINING PT + YT → SYLP…')
      const h = await writeContractAsync({
        address: ycAddr,
        abi: YIELD_CONTRACT_ABI,
        functionName: 'redeemPYToSY',
        args: [amt],
      })
      setHash(h)
      setStatus('RECOMBINED ✓')
      balances.refetch()
      ys.refetch()
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    } finally {
      setStep('idle')
    }
  }, [address, ycAddr, ptBal, ytBal, writeContractAsync, balances, ys])

  if (!address) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem', letterSpacing: '0.08em' }}>
        CONNECT WALLET TO SPLIT
      </div>
    )
  }

  if (!ys.deployed) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem', fontSize: '11px', lineHeight: 1.7 }}>
        YIELD CONTRACT NOT DEPLOYED — RUN DeployFresh.s.sol TO ENABLE
      </div>
    )
  }

  const isImpaired  = stats.exchangeRate !== undefined && stats.watermark !== undefined && stats.exchangeRate < stats.watermark
  const canRecombine = !isMatured && ptBal > 0n && ytBal > 0n
  const recombineAmt = ptBal < ytBal ? ptBal : ytBal

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.85rem' }}>
      <div style={{ paddingBottom: '0.5rem', borderBottom: '1px solid var(--border)' }}>
        <span style={{ fontSize: '11px', fontWeight: 700, color: 'var(--accent)', letterSpacing: '0.14em' }}>
          SPLIT / RECOMBINE
        </span>
      </div>

      {/* Balances */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
        <Row label="SYLP BAL"  value={`${fmt(sylpBal)} SYLP`} />
        <Row label="PT-LP BAL" value={`${fmt(ptBal)} PT-LP`} accent={ptBal > 0n ? 'var(--accent)' : undefined} />
        <Row label="YT-LP BAL" value={`${fmt(ytBal)} YT-LP`} accent={ytBal > 0n ? 'var(--green)'  : undefined} />
        {ytBal > 0n && (
          <Row
            label="YT ACCRUED (EST.)"
            value={`${fmt6(accrued)} SYLP`}
            accent={accrued > 0n ? 'var(--yellow)' : 'var(--muted)'}
            hint="Yield accumulates in real-time via swap fees"
          />
        )}
      </div>

      {/* Yield index info */}
      {ytBal > 0n && (
        <div style={{
          fontSize: '11px',
          color: 'var(--muted)',
          background: '#000',
          border: '1px solid var(--border)',
          padding: '0.5rem 0.65rem',
          lineHeight: 1.7,
        }}>
          EXCH RATE: <b style={{ color: 'var(--accent)' }}>{fmt(stats.exchangeRate, 6)}</b>
          {' · '}
          WATERMARK: <b style={{ color: 'var(--text)' }}>{fmt(stats.watermark, 6)}</b>
          <br />
          YT accrues spread between watermark and entry index.
        </div>
      )}

      {/* Impaired warning */}
      {isImpaired && (
        <div style={{
          background: '#1a0a00',
          border: '1px solid var(--amber)',
          borderLeft: '3px solid var(--amber)',
          padding: '0.5rem 0.65rem',
          fontSize: '11px',
          color: 'var(--amber)',
          lineHeight: 1.7,
        }}>
          POOL IMPAIRED — IL EXCEEDS FEES<br />
          YT holders receive <b>0</b> at maturity. PT principal protected.
        </div>
      )}

      {/* Split */}
      {!isMatured && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '0.4rem' }}>
          <span style={{ fontSize: '10px', color: 'var(--muted)', letterSpacing: '0.1em' }}>AMOUNT TO SPLIT (SYLP)</span>
          <div style={{ display: 'flex', gap: '0.4rem' }}>
            <input
              type="number"
              min="0"
              step="any"
              placeholder="0.0"
              value={splitAmt}
              onChange={e => setSplitAmt(e.target.value)}
            />
            <button
              style={{ background: '#050505', color: 'var(--muted)', borderColor: 'var(--border)', whiteSpace: 'nowrap', minWidth: '50px' }}
              onClick={() => setSplitAmt((Number(sylpBal) / 1e18).toString())}
            >
              MAX
            </button>
          </div>
          <button
            style={{
              background: '#001a0d',
              color: 'var(--accent)',
              borderColor: 'var(--accent)',
              width: '100%',
              padding: '0.55rem',
            }}
            onClick={handleSplit}
            disabled={isPending || splitAmtBig === 0n || splitAmtBig > sylpBal || step !== 'idle'}
          >
            {step === 'approving' ? <><span className="spinner" /> APPROVING…</>
              : step === 'splitting' ? <><span className="spinner" /> SPLITTING…</>
              : `SPLIT ${splitAmt || '0'} SYLP → PT-LP + YT-LP`}
          </button>
          <span style={{ fontSize: '10px', color: 'var(--muted)', textAlign: 'center' }}>
            equal amounts PT-LP (principal) + YT-LP (yield strip)
          </span>
        </div>
      )}

      {isMatured && (
        <div style={{ fontSize: '11px', color: 'var(--muted)', textAlign: 'center', padding: '0.5rem', letterSpacing: '0.06em' }}>
          MARKET MATURED — USE REDEEM TAB
        </div>
      )}

      {/* Recombine */}
      {canRecombine && (
        <div style={{ borderTop: '1px solid var(--border)', paddingTop: '0.65rem' }}>
          <button
            style={{ background: '#050505', color: 'var(--muted)', border: '1px solid var(--border)', width: '100%' }}
            onClick={handleRecombine}
            disabled={isPending || step !== 'idle'}
          >
            {step === 'recombining'
              ? <><span className="spinner" /> RECOMBINING…</>
              : `RECOMBINE ${fmt(recombineAmt)} PT + YT → SYLP`}
          </button>
          <div style={{ fontSize: '10px', color: 'var(--muted)', textAlign: 'center', marginTop: '0.3rem' }}>
            burns equal PT and YT, returns SYLP 1:1 (pre-maturity only)
          </div>
        </div>
      )}

      {status && (
        <div style={{
          fontSize: '11px',
          padding: '0.5rem 0.75rem',
          background: status.startsWith('ERR') ? '#1a0000' : '#001a0a',
          color: status.startsWith('ERR') ? 'var(--red)' : 'var(--green)',
          borderLeft: `2px solid ${status.startsWith('ERR') ? 'var(--red)' : 'var(--green)'}`,
          letterSpacing: '0.04em',
        }}>
          {status}
        </div>
      )}
    </div>
  )
}

function Row({ label, value, accent, hint }: { label: string; value: string; accent?: string; hint?: string }) {
  return (
    <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '12px' }}>
      <span style={{ color: 'var(--muted)', fontSize: '10px', letterSpacing: '0.08em' }}>
        {label}
        {hint && <span title={hint} style={{ marginLeft: '4px', cursor: 'help', opacity: 0.6 }}>ⓘ</span>}
      </span>
      <span style={{ fontWeight: 600, color: accent ?? 'var(--text)', fontVariantNumeric: 'tabular-nums' }}>{value}</span>
    </div>
  )
}
