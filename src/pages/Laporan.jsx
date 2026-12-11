import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, num, dt, today, daysAgo, METHOD_LABEL } from '../format.js'
import { useLoad, Err, DateRange } from '../components/ui.jsx'
import { ACTION_LABEL, detailText } from '../labels.js'

const VIEWS = [
  ['shift', 'Shift & kas'], ['kejadian', 'Batal / diskon / cetak ulang'], ['stok', 'Rekonsiliasi stok'],
  ['order', 'Semua order'], ['log', 'Log aktivitas'],
]

export default function Laporan() {
  const [view, setView] = useState('shift')
  const [from, setFrom] = useState(daysAgo(6))
  const [to, setTo] = useState(today())
  const props = { from, to }
  return (
    <div>
      <div className="chips">{VIEWS.map(([k, v]) => <button key={k} className={k === view ? 'active' : ''} onClick={() => setView(k)}>{v}</button>)}</div>
      <DateRange from={from} to={to} setFrom={setFrom} setTo={setTo} />
      {view === 'shift' && <Shifts {...props} />}
      {view === 'kejadian' && <Exceptions {...props} />}
      {view === 'stok' && <StockRec {...props} />}
      {view === 'order' && <Orders {...props} />}
      {view === 'log' && <Log {...props} />}
    </div>
  )
}

function Shifts({ from, to }) {
  const r = useLoad(() => rpc('pos_report_shifts', { p_from: from, p_to: to }), [from, to])
  return (
    <div className="card scroll-x">
      <Err>{r.error}</Err>
      <table className="tbl">
        <thead><tr><th>Shift</th><th>Kasir</th><th className="r">Modal</th><th className="r">Jual tunai</th><th className="r">Non-tunai</th>
          <th className="r">Kas masuk</th><th className="r">Kas keluar</th><th className="r">Seharusnya</th><th className="r">Dihitung</th><th className="r">Selisih</th></tr></thead>
        <tbody>
          {(r.data || []).map((s) => (
            <tr key={s.id}>
              <td>{dt(s.opened_at)}<div className="small muted">{s.closed_at ? 's/d ' + dt(s.closed_at) : 'masih buka'}</div></td>
              <td>{s.opened_by}{s.closed_by && s.closed_by !== s.opened_by && <div className="small muted">ditutup {s.closed_by}</div>}</td>
              <td className="r">{rp(s.opening_cash)}</td><td className="r">{rp(s.cash_sales)}</td><td className="r">{rp(s.noncash_sales)}</td>
              <td className="r">{rp(s.cash_in)}</td><td className="r">{rp(s.cash_out)}</td><td className="r">{rp(s.expected)}</td>
              <td className="r">{s.counted == null ? '-' : rp(s.counted)}</td>
              <td className={'r b ' + (s.diff < 0 ? 'neg' : s.diff > 0 ? 'pos' : '')}>{s.diff == null ? '-' : rp(s.diff)}{s.note && <div className="small muted">{s.note}</div>}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="muted small">Selisih minus artinya uang di laci kurang dari yang seharusnya. Rincian kas keluar ada di "Batal / diskon / cetak ulang".</p>
    </div>
  )
}

function Exceptions({ from, to }) {
  const r = useLoad(() => rpc('pos_report_exceptions', { p_from: from, p_to: to }), [from, to])
  return (
    <div className="card">
      <Err>{r.error}</Err>
      <p className="muted small">Semua kejadian yang biasa dipakai untuk kecurangan: pembatalan, diskon, cetak ulang, kas keluar, bahan rusak, PIN salah.</p>
      <table className="tbl">
        <tbody>
          {(r.data || []).map((e, i) => (
            <tr key={i}><td className="nowrap">{dt(e.at)}</td><td className="wrap-ok"><strong>{ACTION_LABEL[e.action] || e.action}</strong><div className="small">{detailText(e.details)}</div></td><td>{e.by}</td></tr>
          ))}
        </tbody>
      </table>
      {r.data?.length === 0 && <p className="muted">Tidak ada kejadian.</p>}
    </div>
  )
}

function StockRec({ from, to }) {
  const r = useLoad(() => rpc('pos_report_stock', { p_from: from, p_to: to }), [from, to])
  return (
    <div className="card scroll-x">
      <Err>{r.error}</Err>
      <p className="muted small">Bahan masuk dari belanja dibandingkan dengan pemakaian menurut resep dari penjualan. Kolom "Selisih opname" muncul setelah stok dihitung fisik: minus berarti bahan hilang (tidak tercatat terjual atau rusak).</p>
      <table className="tbl">
        <thead><tr><th>Bahan</th><th className="r">Masuk (belanja)</th><th className="r">Terpakai (penjualan)</th><th className="r">Rusak</th><th className="r">Selisih opname</th><th className="r">Nilai selisih</th><th className="r">Stok sistem</th></tr></thead>
        <tbody>
          {(r.data || []).map((g) => (
            <tr key={g.id} className={g.opname < 0 ? 'low' : ''}>
              <td>{g.name} <span className="muted small">({g.unit})</span></td>
              <td className="r">{num(g.belanja)}</td><td className="r">{num(g.penjualan)}</td><td className="r">{num(g.rusak)}</td>
              <td className={'r ' + (g.opname < 0 ? 'neg' : '')}>{num(g.opname)}</td>
              <td className={'r ' + (g.opname_value < 0 ? 'neg' : '')}>{rp(g.opname_value)}</td>
              <td className="r">{num(g.stock)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

function Orders({ from, to }) {
  const r = useLoad(() => rpc('pos_orders_report', { p_from: from, p_to: to }), [from, to])
  const [open, setOpen] = useState(null)
  return (
    <div className="card scroll-x">
      <Err>{r.error}</Err>
      <table className="tbl">
        <thead><tr><th>No</th><th>Waktu</th><th>Label</th><th>Dibuat</th><th>Status</th><th className="r">Total</th><th>Bayar</th><th>Struk</th></tr></thead>
        <tbody>
          {(r.data || []).map((o) => (
            <React.Fragment key={o.id}>
              <tr className={o.status === 'void' ? 'void' : ''} onClick={() => setOpen(open === o.id ? null : o.id)} style={{ cursor: 'pointer' }}>
                <td>#{o.no}</td><td>{dt(o.created_at)}</td><td>{o.label}</td><td>{o.created_by}</td>
                <td>{o.status === 'open' ? 'belum bayar' : o.status === 'paid' ? 'lunas' : 'BATAL'}</td>
                <td className="r">{rp(o.total)}</td><td>{o.payment_method ? METHOD_LABEL[o.payment_method] : '-'}{o.payment_ref ? ` (${o.payment_ref})` : ''}</td>
                <td className={o.receipt_prints > 1 ? 'warn' : ''}>{o.receipt_prints}×</td>
              </tr>
              {open === o.id && (
                <tr><td colSpan="8" className="small">
                  {o.items.map((i) => <div key={i.id} className={i.status === 'void' ? 'neg' : ''}>{i.qty}× {i.name} {rp(i.qty * i.price)}{i.status === 'void' ? ` (BATAL: ${i.void_reason})` : ''}</div>)}
                  {o.discount > 0 && <div>Diskon {rp(o.discount)}: {o.discount_reason}</div>}
                  {o.void_reason && <div className="neg">Order batal: {o.void_reason}</div>}
                </td></tr>
              )}
            </React.Fragment>
          ))}
        </tbody>
      </table>
    </div>
  )
}

function Log({ from, to }) {
  const staff = useLoad(() => rpc('pos_staff_admin_list'), [])
  const [who, setWho] = useState('')
  const r = useLoad(() => rpc('pos_audit_list', { p_from: from, p_to: to, p_staff_id: who || null }), [from, to, who])
  return (
    <div className="card">
      <select value={who} onChange={(e) => setWho(e.target.value)}>
        <option value="">Semua pegawai</option>
        {(staff.data || []).map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
      </select>
      <Err>{r.error}</Err>
      <p className="muted small">Log tidak bisa diubah atau dihapus oleh siapa pun lewat aplikasi. Menampilkan maksimal 1000 baris terbaru.</p>
      <table className="tbl">
        <tbody>
          {(r.data || []).map((e) => (
            <tr key={e.id}><td className="nowrap">{dt(e.at)}</td><td>{e.by || '-'}</td><td className="wrap-ok"><strong>{ACTION_LABEL[e.action] || e.action}</strong><div className="small">{detailText(e.details)}</div></td></tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}
