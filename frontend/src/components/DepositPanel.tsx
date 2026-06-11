import { useState, useCallback } from 'react'
import { useAccount, useWriteContract, useWaitForTransactionReceipt } from 'wagmi'
import { parseEther, maxUint256 } from 'viem'
import { ADDRESSES, ERC20_ABI, SYLP_ABI } from '../contracts'
import { useTokenBalances } from '../hooks/useTokenBalances'

const NEED_APPROVE = BigInt('0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff') / 2n

function fmt(v: bigint | undefined) {
  if (v === undefined) return '—'
  return (Number(v) / 1e18).toFixed(4)
}

export function DepositPanel() {
  const { address } = useAccount()
  const balances = useTokenBalances(address)

  const [amt, setAmt]       = useState('')
  const [status, setStatus] = useState<string | null>(null)
  const [hash, setHash]     = useState<`0x${string}` | undefined>()

  const { writeContractAsync } = useWriteContract()
  const { isLoading: isPending } = useWaitForTransactionReceipt({ hash })

  const needApprove0 = (balances.allowance0 ?? 0n) < NEED_APPROVE
  const needApprove1 = (balances.allowance1 ?? 0n) < NEED_APPROVE

  const handleApprove = useCallback(async (tokenAddr: `0x${string}`, which: string) => {
    if (!address) return
    setStatus(`APPROVING ${which}…`)
    try {
      const h = await writeContractAsync({
        address: tokenAddr,
        abi: ERC20_ABI,
        functionName: 'approve',
        args: [ADDRESSES.SYLP, maxUint256],
      })
      setHash(h)
      setStatus(`${which} APPROVED ✓`)
      balances.refetch()
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    }
  }, [address, writeContractAsync, balances])

  const handleMint = useCallback(async (tokenAddr: `0x${string}`, which: string) => {
    if (!address) return
    setStatus(`MINTING ${which}…`)
    try {
      const h = await writeContractAsync({
        address: tokenAddr,
        abi: ERC20_ABI,
        functionName: 'mint',
        args: [address, parseEther('1000')],
      })
      setHash(h)
      setStatus(`1000 ${which} MINTED ✓`)
      balances.refetch()
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    }
  }, [address, writeContractAsync, balances])

  const handleDeposit = useCallback(async () => {
    if (!address || !amt) return
    setStatus('DEPOSITING…')
    try {
      const a = parseEther(amt)
      const h = await writeContractAsync({
        address: ADDRESSES.SYLP,
        abi: SYLP_ABI,
        functionName: 'depositPair',
        args: [address, a, a, 0n],
      })
      setHash(h)
      setStatus('DEPOSIT OK ✓')
      setAmt('')
      balances.refetch()
    } catch (e: any) {
      setStatus(`ERR: ${e.shortMessage ?? e.message}`)
    }
  }, [address, amt, writeContractAsync, balances])

  if (!address) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem', letterSpacing: '0.08em' }}>
        CONNECT WALLET TO DEPOSIT
      </div>
    )
  }

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '0.85rem' }}>
      <div style={{ display: 'flex', alignItems: 'center', paddingBottom: '0.5rem', borderBottom: '1px solid var(--border)' }}>
        <span style={{ fontSize: '11px', fontWeight: 700, color: 'var(--accent)', letterSpacing: '0.14em' }}>DEPOSIT</span>
      </div>

      {/* Balances — read-only display */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.2rem' }}>
        <span style={{ fontSize: '9px', color: 'var(--muted)', letterSpacing: '0.12em', fontWeight: 700, marginBottom: '0.15rem' }}>BALANCES</span>
        <BalRow label="mUSDC" value={fmt(balances.balance0)} />
        <BalRow label="mWETH" value={fmt(balances.balance1)} />
        <BalRow label="SYLP"  value={fmt(balances.sylpBalance)} accent />
      </div>

      {/* Faucet */}
      <div style={{ display: 'flex', gap: '0.4rem' }}>
        <button
          style={{ flex: 1, background: '#050505', borderColor: 'var(--border)' }}
          onClick={() => handleMint(ADDRESSES.TOKEN0, 'mUSDC')}
          disabled={isPending}
        >
          FAUCET mUSDC
        </button>
        <button
          style={{ flex: 1, background: '#050505', borderColor: 'var(--border)' }}
          onClick={() => handleMint(ADDRESSES.TOKEN1, 'mWETH')}
          disabled={isPending}
        >
          FAUCET mWETH
        </button>
      </div>

      {/* Approve */}
      {(needApprove0 || needApprove1) && (
        <div style={{ display: 'flex', gap: '0.4rem' }}>
          {needApprove0 && (
            <button
              style={{ flex: 1, background: '#001a30', color: 'var(--accent2)', borderColor: '#003a60' }}
              onClick={() => handleApprove(ADDRESSES.TOKEN0, 'mUSDC')}
              disabled={isPending}
            >
              APPROVE mUSDC
            </button>
          )}
          {needApprove1 && (
            <button
              style={{ flex: 1, background: '#001a30', color: 'var(--accent2)', borderColor: '#003a60' }}
              onClick={() => handleApprove(ADDRESSES.TOKEN1, 'mWETH')}
              disabled={isPending}
            >
              APPROVE mWETH
            </button>
          )}
        </div>
      )}

      {/* Amount + deposit */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.4rem' }}>
        <span style={{ fontSize: '10px', color: 'var(--muted)', letterSpacing: '0.1em' }}>
          AMOUNT (EQUAL mUSDC + mWETH)
        </span>
        <div style={{ display: 'flex', gap: '0.4rem' }}>
          <input
            type="number"
            placeholder="100"
            value={amt}
            onChange={e => setAmt(e.target.value)}
            min="0"
          />
          <button
            style={{
              background: needApprove0 || needApprove1 ? '#050505' : '#001a0d',
              color: needApprove0 || needApprove1 ? 'var(--muted)' : 'var(--accent)',
              borderColor: needApprove0 || needApprove1 ? 'var(--border)' : 'var(--accent)',
              whiteSpace: 'nowrap',
              minWidth: '110px',
            }}
            onClick={handleDeposit}
            disabled={!amt || needApprove0 || needApprove1 || isPending}
          >
            {isPending ? <span className="spinner" /> : 'DEPOSIT PAIR'}
          </button>
        </div>
        <span style={{ fontSize: '10px', color: 'var(--muted)' }}>
          mints SYLP (ERC-5115) tokens
        </span>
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

function BalRow({ label, value, accent }: { label: string; value: string; accent?: boolean }) {
  return (
    <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '12px' }}>
      <span style={{ color: 'var(--muted)', fontSize: '10px', letterSpacing: '0.06em' }}>{label}</span>
      <span style={{
        fontVariantNumeric: 'tabular-nums',
        color: accent ? 'var(--accent)' : 'var(--text)',
      }}>
        {value}
      </span>
    </div>
  )
}
