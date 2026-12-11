import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, dt, time } from '../format.js'
import { MoneyInput, useLoad, Err, Modal } from '../components/ui.jsx'

const DENOMS = [100000, 50000, 20000, 10000, 5000, 2000, 1000, 500, 200, 100]

export default function Shift({ me, refreshMe, goTo }) {
  const [opening, setOpening] = useState('')
  const [err, setErr] = useState('')
  const [closing, setClosing] = useState(false)
  const [result, setResult] = useState(null)
  const [unpaid, setUnpaid] = useState(null)
  const [checking, setChecking] = useState(false)

  // Cek order belum dibayar SEBELUM kasir menghitung uang (server tetap menolak juga).
  const startClose = async () => {
    setErr(''); setChecking(true)
    try {
      const open = (await rpc('pos_order_list')).filter((o) => o.status === 'open')
      if (open.length) setUnpaid(open); else setClosing(true)
    } catch (e) { setErr(e.message) } finally { setChecking(false) }
  }

  if (!me.shift) {
    return (
      <div className="card narrow">
        {result && (
          <div className="ok-box">
            Shift sudah ditutup.
            {result.diff !== undefined && <div>Seharusnya {rp(result.expected)}, dihitung {rp(result.counted)}, selisih <strong>{rp(result.diff)}</strong></div>}
          </div>
        )}
        <h3>Buka shift kasir</h3>
        <p className="muted">Hitung uang di laci sekarang dan masukkan sebagai modal awal.</p>
        <label>Modal awal di laci<MoneyInput value={opening} onChange={setOpening} /></label>
        <Err>{err}</Err>
        <button className="primary full" disabled={opening === ''} onClick={async () => {
          setErr('')
          try { await rpc('pos_shift_open', { p_opening_cash: Number(opening) }); setResult(null); await refreshMe() } catch (e) { setErr(e.message) }
        }}>Buka shift</button>
      </div>
    )
  }

  return (
    <div className="grid2">
      <div className="card">
        <h3>Shift sedang berjalan</h3>
        <p>Dibuka {dt(me.shift.opened_at)} oleh {me.shift.opened_by}</p>
        <p>Modal awal: <strong>{rp(me.shift.opening_cash)}</strong></p>
        <Err>{err}</Err>
        <button className="danger full" disabled={checking} onClick={startClose}>{checking ? 'Memeriksa order…' : 'Tutup shift'}</button>
      </div>
      <CashMoves />
      {unpaid && (
        <Modal title="Belum bisa tutup shift" onClose={() => setUnpaid(null)}>
          <div className="warn-box">Masih ada {unpaid.length} order belum dibayar. Selesaikan pembayaran atau batalkan dulu, baru tutup shift.</div>
          <table className="tbl"><tbody>
            {unpaid.map((o) => (
              <tr key={o.id}><td><strong>#{o.no}</strong> {o.label}{o.pending > 0 ? <span className="badge open"> draf</span> : null}</td><td className="r">{rp(o.total)}</td><td className="r">{time(o.created_at)}</td></tr>
            ))}
          </tbody></table>
          <div className="actions">
            {goTo && <button className="primary" onClick={() => { setUnpaid(null); goTo('kasir') }}>Buka halaman Order</button>}
            <button onClick={() => setUnpaid(null)}>Tutup</button>
          </div>
        </Modal>
      )}
      {closing && <CloseShift me={me} onClose={() => setClosing(false)} onDone={async (r) => { setResult(r); setClosing(false); await refreshMe() }} />}
    </div>
  )
}

function CashMoves() {
  const list = useLoad(() => rpc('pos_cash_list'), [])
  const [kind, setKind] = useState('keluar')
  const [amount, setAmount] = useState('')
  const [reason, setReason] = useState('')
  const [err, setErr] = useState('')
  return (
    <div className="card">
      <h3>Kas masuk / keluar</h3>
      <p className="muted small">Catat setiap uang yang keluar atau masuk laci selain penjualan (beli es batu, setor ke owner, tambah uang kecil). Belanja bahan dicatat di tab Belanja.</p>
      <div className="chips">
        <button className={kind === 'keluar' ? 'active' : ''} onClick={() => setKind('keluar')}>Keluar</button>
        <button className={kind === 'masuk' ? 'active' : ''} onClick={() => setKind('masuk')}>Masuk</button>
      </div>
      <label>Jumlah<MoneyInput value={amount} onChange={setAmount} /></label>
      <label>Keterangan<input value={reason} onChange={(e) => setReason(e.target.value)} /></label>
      <Err>{err || list.error}</Err>
      <button className="primary" disabled={!amount || !reason.trim()} onClick={async () => {
        setErr('')
        try { await rpc('pos_cash_move', { p_kind: kind, p_amount: Number(amount), p_reason: reason }); setAmount(''); setReason(''); list.reload() }
        catch (e) { setErr(e.message) }
      }}>Simpan</button>
      <table className="tbl">
        <tbody>
          {(list.data || []).map((m) => (
            <tr key={m.id}><td>{time(m.created_at)}</td><td>{m.reason}<div className="small muted">{m.by}</div></td>
              <td className={'r ' + (m.kind === 'keluar' ? 'neg' : 'pos')}>{m.kind === 'keluar' ? '-' : '+'}{rp(m.amount)}</td></tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

function CloseShift({ onClose, onDone }) {
  const [counts, setCounts] = useState({})
  const [manual, setManual] = useState('')
  const [note, setNote] = useState('')
  const [err, setErr] = useState('')
  const fromDenoms = DENOMS.reduce((s, d) => s + d * (Number(counts[d]) || 0), 0)
  const total = manual !== '' ? Number(manual) : fromDenoms
  return (
    <Modal title="Tutup shift: hitung uang di laci" onClose={onClose}>
      <p className="muted small">Hitung semua uang tunai di laci sekarang. Jumlah yang seharusnya tidak ditampilkan; selisihnya akan dilihat owner.</p>
      <div className="denoms">
        {DENOMS.map((d) => (
          <label key={d} className="inline"><span className="denom-label">{rp(d)} ×</span>
            <input inputMode="numeric" maxLength={5} value={counts[d] || ''} onChange={(e) => setCounts({ ...counts, [d]: e.target.value.replace(/\D/g, '').slice(0, 5) })} />
          </label>
        ))}
      </div>
      <label>Atau isi total langsung<MoneyInput value={manual} onChange={setManual} /></label>
      <p className="big">Total uang di laci: <strong>{rp(total)}</strong></p>
      <label>Catatan (opsional)<input value={note} onChange={(e) => setNote(e.target.value)} /></label>
      <Err>{err}</Err>
      <button className="danger full" onClick={async () => {
        if (!window.confirm(`Tutup shift dengan uang di laci ${rp(total)}? Tidak bisa diubah setelah ini.`)) return
        setErr('')
        try { onDone(await rpc('pos_shift_close', { p_counted_cash: total, p_note: note })) } catch (e) { setErr(e.message) }
      }}>Tutup shift</button>
    </Modal>
  )
}
