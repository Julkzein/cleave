import { useState, useCallback } from 'react'
import { useAccount, useWriteContract, useWaitForTransactionReceipt } from 'wagmi'
import { ADDRESSES, HOOK_ABI, SYLP_ABI } from '../contracts'
import { usePoolStats } from '../hooks/usePoolStats'
import { useTokenBalances } from '../hooks/useTokenBalances'

function fmt(v: bigint | undefined) {
  if (v === undefined) return '—'
  return (Number(v) / 1e18).toFixed(4)
}

export function RedeemPanel() {
  const { address } = useAccount()
  const stats = usePoolStats()
  const balances = useTokenBalances(address)

  const [hash, setHash]     = useState<`0x${string}` | undefined>()
  const [status, setStatus] = useState<string | null>(null)

  const { writeContractAsync } = useWriteContract()
  const { isLoading: isPending } = useWaitForTransactionReceipt({ hash })

  const now = Math.floor(Date.now() / 1000)
  const canSettle = !stats.matured && stats.maturity !== undefined && now >= Number(stats.maturity)
  const canRedeem = stats.matured ?? false

  const handleSettle = useCallback(async () => {
    setStatus('Settling market…')
    try {
      const h = await writeContractAsync({
        address: ADDRESSES.HOOK,
        abi: HOOK_ABI,
        functionName: 'settle',
      })
      setHash(h)
      setStatus('Market settled ✓')
      stats.refetch()
    } catch (e: any) {
      setStatus(`Error: ${e.shortMessage ?? e.message}`)
    }
  }, [writeContractAsync, stats])

  const handleRedeem = useCallback(async () => {
    if (!address || !balances.sylpBalance) return
    setStatus('Redeeming SYLP…')
    try {
      const h = await writeContractAsync({
        address: ADDRESSES.SYLP,
        abi: SYLP_ABI,
        functionName: 'redeem',
        args: [address, balances.sylpBalance, ADDRESSES.TOKEN1, 0n, false],
      })
      setHash(h)
      setStatus('Redeemed ✓')
      balances.refetch()
      stats.refetch()
    } catch (e: any) {
      setStatus(`Error: ${e.shortMessage ?? e.message}`)
    }
  }, [address, balances, writeContractAsync, stats])

  if (!address) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem' }}>
        Connect wallet to redeem
      </div>
    )
  }

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
      <h2 style={{ fontSize: '1rem', fontWeight: 700, color: '#fff' }}>Redeem</h2>

      <div style={{ padding: '0.75rem', background: 'var(--bg)', borderRadius: '8px', fontSize: '13px', color: 'var(--muted)', lineHeight: 1.6 }}>
        Redemption is available after market maturity. Once you (or anyone) calls&nbsp;
        <code style={{ background: '#1a1a2e', padding: '1px 5px', borderRadius: '4px' }}>settle()</code>,
        all SYLP holders can redeem proportionally for underlying tokens.
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '13px' }}>
          <span style={{ color: 'var(--muted)' }}>Your SYLP balance</span>
          <span style={{ fontWeight: 600 }}>{fmt(balances.sylpBalance)} SYLP</span>
        </div>
        <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '13px' }}>
          <span style={{ color: 'var(--muted)' }}>Market status</span>
          <span>
            {stats.matured
              ? <span className="tag tag-red">Matured & settled</span>
              : canSettle
              ? <span className="tag tag-yellow">Ready to settle</span>
              : <span className="tag tag-green">Active</span>}
          </span>
        </div>
      </div>

      {canSettle && (
        <button
          style={{ background: 'var(--yellow)', color: '#000', width: '100%' }}
          onClick={handleSettle}
          disabled={isPending}
        >
          {isPending ? <span className="spinner" /> : 'Settle Market'}
        </button>
      )}

      {canRedeem && (
        <button
          style={{ background: 'var(--accent)', color: '#fff', width: '100%' }}
          onClick={handleRedeem}
          disabled={isPending || !balances.sylpBalance || balances.sylpBalance === BigInt(0)}
        >
          {isPending ? <span className="spinner" /> : `Redeem ${fmt(balances.sylpBalance)} SYLP`}
        </button>
      )}

      {!canSettle && !canRedeem && (
        <div style={{ textAlign: 'center', color: 'var(--muted)', fontSize: '13px', padding: '0.5rem' }}>
          Redemption available after maturity
          {stats.maturity !== undefined && (
            <span> ({new Date(Number(stats.maturity) * 1000).toLocaleString()})</span>
          )}
        </div>
      )}

      {status && (
        <div style={{
          fontSize: '13px',
          padding: '0.6rem 0.9rem',
          borderRadius: '8px',
          background: status.startsWith('Error') ? '#270d0d' : '#0d1f14',
          color: status.startsWith('Error') ? 'var(--red)' : 'var(--green)',
        }}>
          {status}
        </div>
      )}
    </div>
  )
}
