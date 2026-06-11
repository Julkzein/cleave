import { useState, useCallback } from 'react'
import { useWriteContract, useWaitForTransactionReceipt } from 'wagmi'
import { ADDRESSES, SWAP_SIMULATOR_ABI } from '../contracts'

export function SwapPanel() {
  const [hash, setHash]     = useState<`0x${string}` | undefined>()
  const [status, setStatus] = useState<string | null>(null)

  const { writeContractAsync } = useWriteContract()
  const { isLoading: isPending } = useWaitForTransactionReceipt({ hash })

  const call = useCallback(async (fn: 'simulateSmallSwap' | 'simulateLargeSwap', args?: readonly [boolean]) => {
    setStatus('SENDING TX…')
    try {
      const h = await writeContractAsync({
        address: ADDRESSES.SWAP_SIMULATOR,
        abi: SWAP_SIMULATOR_ABI,
        functionName: fn,
        ...(args ? { args } : {}),
      } as any)
      setHash(h)
      setStatus('TX CONFIRMED ✓')
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    }
  }, [writeContractAsync])

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.85rem' }}>
      <div style={{ paddingBottom: '0.5rem', borderBottom: '1px solid var(--border)' }}>
        <span style={{ fontSize: '11px', fontWeight: 700, color: 'var(--accent)', letterSpacing: '0.14em' }}>
          SIMULATE TRADING
        </span>
      </div>

      <div style={{ fontSize: '11px', color: 'var(--muted)', lineHeight: 1.7 }}>
        Calls on-chain <code style={{ background: '#0a0f0a', border: '1px solid var(--border)', padding: '1px 4px', color: 'var(--text)' }}>SwapSimulator</code>{' '}
        — self-funded via mock faucet, no approvals needed.
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.4rem' }}>
        <span style={{ fontSize: '10px', color: 'var(--muted)', letterSpacing: '0.12em' }}>
          GENERATE FEES (grows exchange rate)
        </span>
        <button
          style={{ background: '#001a0d', color: 'var(--accent)', borderColor: 'var(--accent)', width: '100%' }}
          onClick={() => call('simulateSmallSwap')}
          disabled={isPending}
        >
          {isPending ? <span className="spinner" /> : 'SMALL SWAP  (5 T0 → T1)'}
        </button>
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.4rem' }}>
        <span style={{ fontSize: '10px', color: 'var(--muted)', letterSpacing: '0.12em' }}>
          PRICE SHOCK (demos IL / watermark freeze)
        </span>
        <div style={{ display: 'flex', gap: '0.4rem' }}>
          <button
            style={{ flex: 1, background: '#001a30', color: 'var(--accent2)', borderColor: 'var(--accent2)' }}
            onClick={() => call('simulateLargeSwap', [true])}
            disabled={isPending}
          >
            {isPending ? <span className="spinner" /> : 'LARGE SWAP →'}
          </button>
          <button
            style={{ flex: 1, background: '#001a30', color: 'var(--accent2)', borderColor: 'var(--accent2)' }}
            onClick={() => call('simulateLargeSwap', [false])}
            disabled={isPending}
          >
            {isPending ? <span className="spinner" /> : '← LARGE SWAP'}
          </button>
        </div>
      </div>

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
