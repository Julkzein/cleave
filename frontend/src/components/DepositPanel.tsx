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
    setStatus(`Approving ${which}…`)
    try {
      const h = await writeContractAsync({
        address: tokenAddr,
        abi: ERC20_ABI,
        functionName: 'approve',
        args: [ADDRESSES.SYLP, maxUint256],
      })
      setHash(h)
      setStatus(`${which} approved ✓`)
      balances.refetch()
    } catch (e: any) {
      setStatus(`Error: ${e.shortMessage ?? e.message}`)
    }
  }, [address, writeContractAsync, balances])

  const handleMint = useCallback(async (tokenAddr: `0x${string}`, which: string) => {
    if (!address) return
    setStatus(`Minting ${which}…`)
    try {
      const h = await writeContractAsync({
        address: tokenAddr,
        abi: ERC20_ABI,
        functionName: 'mint',
        args: [address, parseEther('1000')],
      })
      setHash(h)
      setStatus(`1000 ${which} minted ✓`)
      balances.refetch()
    } catch (e: any) {
      setStatus(`Error: ${e.shortMessage ?? e.message}`)
    }
  }, [address, writeContractAsync, balances])

  const handleDeposit = useCallback(async () => {
    if (!address || !amt) return
    setStatus('Depositing…')
    try {
      const a = parseEther(amt)
      const h = await writeContractAsync({
        address: ADDRESSES.SYLP,
        abi: SYLP_ABI,
        functionName: 'depositPair',
        args: [address, a, a, 0n],
      })
      setHash(h)
      setStatus('Deposit successful ✓')
      setAmt('')
      balances.refetch()
    } catch (e: any) {
      setStatus(`Error: ${e.shortMessage ?? e.message}`)
    }
  }, [address, amt, writeContractAsync, balances])

  if (!address) {
    return (
      <div className="card" style={{ textAlign: 'center', color: 'var(--muted)', padding: '2rem' }}>
        Connect wallet to deposit
      </div>
    )
  }

  return (
    <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
      <h2 style={{ fontSize: '1rem', fontWeight: 700, color: '#fff' }}>Deposit</h2>

      {/* Balances */}
      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '0.5rem', fontSize: '13px' }}>
        <BalBox label="mUSDC" value={fmt(balances.balance0)} />
        <BalBox label="mWETH" value={fmt(balances.balance1)} />
        <BalBox label="SYLP"  value={fmt(balances.sylpBalance)} accent />
      </div>

      {/* Faucet */}
      <div style={{ display: 'flex', gap: '0.5rem' }}>
        <button
          style={{ flex: 1, background: '#1a1a2e', color: 'var(--muted)', fontSize: '13px', padding: '0.45rem' }}
          onClick={() => handleMint(ADDRESSES.TOKEN0, 'mUSDC')}
          disabled={isPending}
        >
          Faucet mUSDC
        </button>
        <button
          style={{ flex: 1, background: '#1a1a2e', color: 'var(--muted)', fontSize: '13px', padding: '0.45rem' }}
          onClick={() => handleMint(ADDRESSES.TOKEN1, 'mWETH')}
          disabled={isPending}
        >
          Faucet mWETH
        </button>
      </div>

      {/* Approve */}
      {(needApprove0 || needApprove1) && (
        <div style={{ display: 'flex', gap: '0.5rem' }}>
          {needApprove0 && (
            <button
              style={{ flex: 1, background: 'var(--accent2)', color: '#fff' }}
              onClick={() => handleApprove(ADDRESSES.TOKEN0, 'mUSDC')}
              disabled={isPending}
            >
              Approve mUSDC
            </button>
          )}
          {needApprove1 && (
            <button
              style={{ flex: 1, background: 'var(--accent2)', color: '#fff' }}
              onClick={() => handleApprove(ADDRESSES.TOKEN1, 'mWETH')}
              disabled={isPending}
            >
              Approve mWETH
            </button>
          )}
        </div>
      )}

      {/* Amount + deposit */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
        <label style={{ fontSize: '12px', color: 'var(--muted)' }}>
          Amount each token (equal mUSDC + mWETH)
        </label>
        <div style={{ display: 'flex', gap: '0.5rem' }}>
          <input
            type="number"
            placeholder="100"
            value={amt}
            onChange={e => setAmt(e.target.value)}
            min="0"
          />
          <button
            style={{ background: 'var(--accent)', color: '#fff', whiteSpace: 'nowrap' }}
            onClick={handleDeposit}
            disabled={!amt || needApprove0 || needApprove1 || isPending}
          >
            {isPending ? <span className="spinner" /> : 'Deposit Pair'}
          </button>
        </div>
        <p style={{ fontSize: '12px', color: 'var(--muted)' }}>
          Deposits equal amounts of mUSDC + mWETH, mints SYLP (ERC-5115 SY) tokens.
        </p>
      </div>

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

function BalBox({ label, value, accent }: { label: string; value: string; accent?: boolean }) {
  return (
    <div style={{
      background: 'var(--bg)',
      border: `1px solid ${accent ? 'var(--accent2)' : 'var(--border)'}`,
      borderRadius: '8px',
      padding: '0.5rem 0.7rem',
    }}>
      <div style={{ fontSize: '11px', color: 'var(--muted)', marginBottom: '2px' }}>{label}</div>
      <div style={{ fontWeight: 700, fontSize: '15px', fontVariantNumeric: 'tabular-nums' }}>{value}</div>
    </div>
  )
}
