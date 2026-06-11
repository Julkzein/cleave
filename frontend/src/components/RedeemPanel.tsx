import { useState, useCallback } from 'react'
import { useAccount, useWriteContract, useWaitForTransactionReceipt, usePublicClient } from 'wagmi'
import { ADDRESSES, HOOK_ABI, SYLP_ABI, YIELD_CONTRACT_ABI } from '../contracts'
import { usePoolStats } from '../hooks/usePoolStats'
import { useTokenBalances } from '../hooks/useTokenBalances'
import { useYieldState } from '../hooks/useYieldState'

function fmt(v: bigint | undefined, d = 4) {
  if (v === undefined) return '—'
  return (Number(v) / 1e18).toFixed(d)
}

function expectedPT(ptBal: bigint, finalRate: bigint): bigint {
  if (finalRate >= 1000000000000000000n) return (ptBal * 1000000000000000000n) / finalRate
  return ptBal
}

function expectedYT(ytBal: bigint, finalRate: bigint): bigint {
  if (finalRate > 1000000000000000000n) return (ytBal * (finalRate - 1000000000000000000n)) / finalRate
  return 0n
}

export function RedeemPanel() {
  const { address } = useAccount()
  const stats    = usePoolStats()
  const balances = useTokenBalances(address)
  const ys       = useYieldState(address)

  const [hash, setHash]     = useState<`0x${string}` | undefined>()
  const [status, setStatus] = useState<string | null>(null)

  const { writeContractAsync } = useWriteContract()
  const { isLoading: isPending } = useWaitForTransactionReceipt({ hash })
  const publicClient = usePublicClient()

  const now       = Math.floor(Date.now() / 1000)
  const canSettle = !stats.matured && stats.maturity !== undefined && now >= Number(stats.maturity)
  const settled   = ys.settled ?? false
  const isMatured = stats.matured ?? false

  const ycAddr    = ADDRESSES.YIELD_CONTRACT
  const finalRate = ys.finalRate ?? 0n
  const ptBal     = ys.ptBalance ?? 0n
  const ytBal     = ys.ytBalance ?? 0n
  const sylpBal   = balances.sylpBalance ?? 0n
  const isImpaired = settled && finalRate < 1000000000000000000n

  const handleSettle = useCallback(async () => {
    setStatus('SETTLING HOOK…')
    try {
      const h = await writeContractAsync({ address: ADDRESSES.HOOK, abi: HOOK_ABI, functionName: 'settle' })
      setHash(h)
      await publicClient!.waitForTransactionReceipt({ hash: h })
      if (ycAddr) {
        setStatus('SETTLING YIELD CONTRACT…')
        const h2 = await writeContractAsync({ address: ycAddr, abi: YIELD_CONTRACT_ABI, functionName: 'settleAtMaturity' })
        setHash(h2)
      }
      setStatus('MARKET SETTLED ✓')
      stats.refetch(); ys.refetch()
    } catch (e: any) { setStatus(`ERR: ${e.shortMessage ?? e.message}`) }
  }, [writeContractAsync, publicClient, stats, ys, ycAddr])

  const handleRedeemPT = useCallback(async () => {
    if (!address || !ycAddr || ptBal === 0n) return
    setStatus('REDEEMING PT → SYLP…')
    try {
      const h = await writeContractAsync({ address: ycAddr, abi: YIELD_CONTRACT_ABI, functionName: 'redeemPT', args: [ptBal] })
      setHash(h)
      setStatus('PT REDEEMED → SYLP ✓ (step 1 of 2)')
      balances.refetch(); ys.refetch()
    } catch (e: any) { setStatus(`ERR: ${e.shortMessage ?? e.message}`) }
  }, [address, ycAddr, ptBal, writeContractAsync, balances, ys])

  const handleRedeemYT = useCallback(async () => {
    if (!address || !ycAddr || ytBal === 0n) return
    setStatus('REDEEMING YT → SYLP…')
    try {
      const h = await writeContractAsync({ address: ycAddr, abi: YIELD_CONTRACT_ABI, functionName: 'redeemYT', args: [ytBal] })
      setHash(h)
      setStatus('YT REDEEMED → SYLP ✓ (step 1 of 2)')
      balances.refetch(); ys.refetch()
    } catch (e: any) { setStatus(`ERR: ${e.shortMessage ?? e.message}`) }
  }, [address, ycAddr, ytBal, writeContractAsync, balances, ys])

  const handleRedeemSYLP = useCallback(async () => {
    if (!address || sylpBal === 0n) return
    setStatus('CONVERTING SYLP → TOKENS…')
    try {
      const h = await writeContractAsync({
        address: ADDRESSES.SYLP, abi: SYLP_ABI, functionName: 'redeem',
        args: [address, sylpBal, ADDRESSES.TOKEN1, 0n, false],
      })
      setHash(h)
      setStatus('SYLP REDEEMED → TOKENS ✓')
      balances.refetch(); stats.refetch()
    } catch (e: any) { setStatus(`ERR: ${e.shortMessage ?? e.message}`) }
  }, [address, sylpBal, writeContractAsync, balances, stats])

  const handleLegacyRedeem = useCallback(async () => {
    if (!address || !balances.sylpBalance) return
    setStatus('REDEEMING SYLP…')
    try {
      const h = await writeContractAsync({
        address: ADDRESSES.SYLP, abi: SYLP_ABI, functionName: 'redeem',
        args: [address, balances.sylpBalance, ADDRESSES.TOKEN1, 0n, false],
      })
      setHash(h)
      setStatus('REDEEMED ✓')
      balances.refetch(); stats.refetch()
    } catch (e: any) { setStatus(`ERR: ${e.shortMessage ?? e.message}`) }
  }, [address, balances, writeContractAsync, stats])

  if (!address) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem', letterSpacing: '0.08em' }}>
        CONNECT WALLET TO REDEEM
      </div>
    )
  }

  const hasPTorYT = ys.deployed && (ptBal > 0n || ytBal > 0n)

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.85rem' }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', paddingBottom: '0.5rem', borderBottom: '1px solid var(--border)' }}>
        <span style={{ fontSize: '11px', fontWeight: 700, color: 'var(--accent)', letterSpacing: '0.14em' }}>REDEEM</span>
        <div style={{ display: 'flex', gap: '0.4rem' }}>
          {isImpaired && (
            <span className="tag tag-red" title="finalRate < 1 — YT gets 0, PT gets principal only">IMPAIRED</span>
          )}
          {settled && !isImpaired && <span className="tag tag-green">HEALTHY</span>}
        </div>
      </div>

      {/* Status rows */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
        <StatusRow label="MARKET" value={
          isMatured
            ? <span className="tag tag-red">MATURED</span>
            : canSettle
            ? <span className="tag tag-yellow">READY TO SETTLE</span>
            : <span style={{ fontSize: '10px', letterSpacing: '0.1em', color: 'var(--muted)', border: '1px solid var(--border)', padding: '1px 5px' }}>PRE-MATURITY</span>
        } />
        {settled && <StatusRow label="FINAL RATE" value={<span style={{ color: 'var(--accent)', fontVariantNumeric: 'tabular-nums' }}>{fmt(finalRate, 6)} e18</span>} />}
        {ys.deployed && (
          <>
            <StatusRow label="PT-LP BAL" value={`${fmt(ptBal)} PT-LP`} />
            <StatusRow label="YT-LP BAL" value={`${fmt(ytBal)} YT-LP`} />
          </>
        )}
        <StatusRow label="SYLP BAL" value={`${fmt(sylpBal)} SYLP`} />
      </div>

      {canSettle && (
        <button
          style={{ background: '#1a1200', color: 'var(--yellow)', borderColor: 'var(--yellow)', width: '100%' }}
          onClick={handleSettle}
          disabled={isPending}
        >
          {isPending ? <span className="spinner" /> : 'SETTLE MARKET'}
        </button>
      )}

      {/* PT/YT two-step flow */}
      {settled && ys.deployed && (
        <>
          <PLPanel ptBal={ptBal} ytBal={ytBal} finalRate={finalRate} isImpaired={isImpaired} />

          {ptBal > 0n && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
              <div style={{ fontSize: '11px', color: 'var(--muted)' }}>
                STEP 1A — PT: {fmt(ptBal)} PT-LP →{' '}
                <b style={{ color: 'var(--accent)' }}>{fmt(expectedPT(ptBal, finalRate))} SYLP</b>
                {isImpaired && <span style={{ color: 'var(--red)', marginLeft: '6px' }}>(1:1 IMPAIRED)</span>}
              </div>
              <button
                style={{ background: '#001a0d', color: 'var(--accent)', borderColor: 'var(--accent)', width: '100%' }}
                onClick={handleRedeemPT}
                disabled={isPending}
              >
                {isPending ? <span className="spinner" /> : `REDEEM ${fmt(ptBal)} PT-LP → SYLP`}
              </button>
            </div>
          )}

          {ytBal > 0n && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
              <div style={{ fontSize: '11px', color: 'var(--muted)' }}>
                STEP 1B — YT: {fmt(ytBal)} YT-LP →{' '}
                <b style={{ color: isImpaired ? 'var(--muted)' : 'var(--green)' }}>
                  {fmt(expectedYT(ytBal, finalRate))} SYLP
                </b>
                {isImpaired && <span style={{ color: 'var(--red)', marginLeft: '6px' }}>(0 — IMPAIRED)</span>}
              </div>
              <button
                style={{
                  background: isImpaired ? '#050505' : '#001a0d',
                  color: isImpaired ? 'var(--muted)' : 'var(--green)',
                  border: `1px solid ${isImpaired ? 'var(--border)' : 'var(--green)'}`,
                  width: '100%',
                }}
                onClick={handleRedeemYT}
                disabled={isPending || isImpaired}
              >
                {isImpaired ? 'YT PAYOUT: 0 (IMPAIRED)' : `REDEEM ${fmt(ytBal)} YT-LP → SYLP`}
              </button>
            </div>
          )}

          {sylpBal > 0n && (
            <div style={{ borderTop: '1px solid var(--border)', paddingTop: '0.65rem', display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
              <div style={{ fontSize: '11px', color: 'var(--muted)' }}>
                STEP 2 — WITHDRAW: {fmt(sylpBal)} SYLP → TOKENS
              </div>
              <button
                style={{ background: '#050505', color: 'var(--text)', border: '1px solid var(--border)', width: '100%' }}
                onClick={handleRedeemSYLP}
                disabled={isPending}
              >
                {isPending ? <span className="spinner" /> : `CONVERT ${fmt(sylpBal)} SYLP → TOKENS`}
              </button>
            </div>
          )}

          {!hasPTorYT && sylpBal === 0n && (
            <div style={{ textAlign: 'center', color: 'var(--green)', fontSize: '12px', letterSpacing: '0.08em' }}>ALL REDEEMED ✓</div>
          )}
        </>
      )}

      {!ys.deployed && isMatured && (
        <button
          style={{ background: '#001a0d', color: 'var(--accent)', borderColor: 'var(--accent)', width: '100%' }}
          onClick={handleLegacyRedeem}
          disabled={isPending || sylpBal === 0n}
        >
          {isPending ? <span className="spinner" /> : `REDEEM ${fmt(sylpBal)} SYLP`}
        </button>
      )}

      {!canSettle && !isMatured && (
        <div style={{ textAlign: 'center', color: 'var(--muted)', fontSize: '11px', padding: '0.5rem', lineHeight: 1.7 }}>
          REDEMPTION AVAILABLE AFTER MATURITY
          {stats.maturity !== undefined && (
            <span style={{ color: 'var(--text)', display: 'block', fontSize: '10px' }}>
              {new Date(Number(stats.maturity) * 1000).toLocaleString()}
            </span>
          )}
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

function PLPanel({ ptBal, ytBal, finalRate, isImpaired }: {
  ptBal: bigint; ytBal: bigint; finalRate: bigint; isImpaired: boolean
}) {
  if (finalRate === 0n || (ptBal === 0n && ytBal === 0n)) return null
  const ptSy  = expectedPT(ptBal, finalRate)
  const ytSy  = expectedYT(ytBal, finalRate)
  const total = ptSy + ytSy

  return (
    <div style={{
      background: '#000',
      border: '1px solid var(--border)',
      padding: '0.65rem',
      display: 'grid',
      gridTemplateColumns: '1fr 1fr',
      gap: '0.4rem',
      fontSize: '11px',
    }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', padding: '0.45rem', background: 'var(--surface)', border: '1px solid var(--border)' }}>
        <span style={{ color: 'var(--muted)', fontSize: '9px', letterSpacing: '0.1em' }}>PT-LP PAYOUT</span>
        <span style={{ fontWeight: 700, fontSize: '13px', fontVariantNumeric: 'tabular-nums', color: 'var(--accent)' }}>
          {(Number(ptSy) / 1e18).toFixed(4)} SYLP
        </span>
        <span style={{ color: 'var(--muted)', fontSize: '10px' }}>{isImpaired ? '1:1 principal' : 'discounted'}</span>
      </div>
      <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', padding: '0.45rem', background: 'var(--surface)', border: '1px solid var(--border)' }}>
        <span style={{ color: 'var(--muted)', fontSize: '9px', letterSpacing: '0.1em' }}>YT-LP PAYOUT</span>
        <span style={{ fontWeight: 700, fontSize: '13px', fontVariantNumeric: 'tabular-nums', color: isImpaired ? 'var(--red)' : 'var(--green)' }}>
          {(Number(ytSy) / 1e18).toFixed(4)} SYLP
        </span>
        <span style={{ color: 'var(--muted)', fontSize: '10px' }}>{isImpaired ? 'impaired: 0' : 'yield strip'}</span>
      </div>
      <div style={{ gridColumn: '1 / -1', display: 'flex', justifyContent: 'space-between', paddingTop: '0.35rem', borderTop: '1px solid var(--border)', color: 'var(--muted)', fontSize: '10px' }}>
        <span>TOTAL SYLP OUT</span>
        <span style={{ fontWeight: 700, color: 'var(--text)', fontVariantNumeric: 'tabular-nums' }}>
          {(Number(total) / 1e18).toFixed(4)}
        </span>
      </div>
    </div>
  )
}

function StatusRow({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '12px' }}>
      <span style={{ color: 'var(--muted)', fontSize: '10px', letterSpacing: '0.08em' }}>{label}</span>
      <span style={{ fontWeight: 600 }}>{value}</span>
    </div>
  )
}
