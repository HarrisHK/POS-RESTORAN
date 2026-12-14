import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, num, dt, today, daysAgo, METHOD_LABEL } from '../format.js'
import { useLoad, Err, DateRange } from '../components/ui.jsx'
import { ACTION_LABEL } from '../labels.js'
import OrderDetail from '../components/OrderDetail.jsx'

function Tile({ label, value, sub, tone, onClick }) {
  const body = <><div className="tile-label">{label}</div><div className="tile-value">{value}</div>{sub && <div className="small muted">{sub}</div>}{onClick && <div className="small tile-link">Lihat rincian →</div>}</>
  if (onClick) return <button type="button" className={'tile tile-btn ' + (tone || '')} onClick={onClick}>{body}</button>
  return <div className={'tile ' + (tone || '')}>{body}</div>
}

// Jenis kejadian yang ditampilkan di bagian "Pembatalan & kejadian".
const KINDS = [
  ['semua', 'Semua', null],
  ['order_batal', 'Order batal', ['order_batal']],
  ['item_batal', 'Item batal', ['item_batal']],
  ['diskon', 'Diskon', ['diskon']],
  ['item_hapus_draf', 'Hapus draf', ['item_hapus_draf']],
  ['cetak_ulang', 'Cetak ulang', ['struk_cetak_ulang', 'tiket_dapur_ulang']],
  ['pin_salah', 'PIN salah', ['persetujuan_gagal', 'login_gagal']],
]
const kindOf = (action) => KINDS.find(([, , acts]) => acts && acts.includes(action))?.[0]

function eventValue(e) {
  const d = e.details || {}
  if (e.action === 'diskon') return d.diskon
  return d.nilai
}

function Events({ from, to, kind, setKind, onOpen }) {
  const r = useLoad(() => rpc('pos_report_events', { p_from: from, p_to: to }), [from, to])
  const [who, setWho] = useState('')
  const all = r.data || []
  const count = (k) => all.filter((e) => k === 'semua' || kindOf(e.action) === k).length
  const byKind = all.filter((e) => kind === 'semua' || kindOf(e.action) === kind)
  const list = byKind.filter((e) => !who || e.by === who)
  // Ringkasan per pegawai: siapa yang paling sering.
  const perStaff = Object.entries(byKind.reduce((m, e) => { const k = e.by || '-'; m[k] = (m[k] || 0) + 1; return m }, {}))
    .sort((a, b) => b[1] - a[1])
  return (
    <div className="card" id="kejadian">
      <h3>Pembatalan & kejadian</h3>
      <p className="muted small">Ketuk salah satu untuk melihat rincian transaksinya: item, harga, siapa yang membatalkan, siapa yang menyetujui, dan riwayat lengkapnya.</p>
      <div className="chips">
        {KINDS.map(([k, label]) => <button key={k} className={k === kind ? 'active' : ''} onClick={() => { setKind(k); setWho('') }}>{label} ({count(k)})</button>)}
      </div>
      {perStaff.length > 1 && (
        <div className="row gap wrap small">
          <span className="muted">Per pegawai:</span>
          {perStaff.map(([n, c]) => (
            <button key={n} className={'small' + (who === n ? ' primary' : '')} onClick={() => setWho(who === n ? '' : n)}>{n} {c}×</button>
          ))}
        </div>
      )}
      <Err>{r.error}</Err>
      {r.loading && !r.data && <p className="muted">Memuat...</p>}
      {r.data && list.length === 0 && <p className="muted">Tidak ada kejadian di periode ini.</p>}
      <div className="ev-list">
        {list.map((e) => {
          const d = e.details || {}
          const v = eventValue(e)
          const Tag = e.order_id ? 'button' : 'div'
          return (
            <Tag key={e.id} type={e.order_id ? 'button' : undefined} className={'ev ev-' + (kindOf(e.action) || '')} onClick={e.order_id ? () => onOpen(e.order_id) : undefined}>
              <div className="row between gap">
                <span className="b">{ACTION_LABEL[e.action] || e.action}</span>
                {v != null && <span className="b nowrap">{rp(v)}</span>}
              </div>
              <div className="small">
                {e.order_no ? <>Order #{e.order_no}{e.order_label ? ` · ${e.order_label}` : ''}{d.item ? ` · ${d.qty}× ${d.item}` : ''}</> : (d.untuk || '')}
              </div>
              {d.alasan && <div className="small">Alasan: {d.alasan}</div>}
              <div className="small muted">
                {dt(e.at)} · oleh <strong>{e.by || '-'}</strong>{e.approved_by ? <> · disetujui <strong>{e.approved_by}</strong></> : ''}
                {e.action === 'order_batal' && d.status_sebelum === 'paid' ? ' · sudah dibayar sebelumnya' : ''}
                {e.action === 'struk_cetak_ulang' && d.ke ? ` · cetakan ke-${d.ke}` : ''}
              </div>
              {e.order_id && <div className="small ev-link">Lihat rincian →</div>}
            </Tag>
          )
        })}
      </div>
    </div>
  )
}

export default function Dashboard({ goTo }) {
  const [from, setFrom] = useState(today())
  const [to, setTo] = useState(today())
  const r = useLoad(() => rpc('pos_report_summary', { p_from: from, p_to: to }), [from, to])
  const d = r.data
  const [kind, setKind] = useState('semua')
  const [openOrder, setOpenOrder] = useState(null)
  const show = (k) => {
    setKind(k)
    setTimeout(() => document.getElementById('kejadian')?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 50)
  }

  return (
    <div>
      <div className="row between wrap">
        <h2>Dashboard owner</h2>
        <div className="row gap wrap">
          <button onClick={() => { setFrom(today()); setTo(today()) }}>Hari ini</button>
          <button onClick={() => { setFrom(daysAgo(6)); setTo(today()) }}>7 hari</button>
          <button onClick={() => { setFrom(daysAgo(29)); setTo(today()) }}>30 hari</button>
          <DateRange from={from} to={to} setFrom={setFrom} setTo={setTo} />
        </div>
      </div>
      <Err>{r.error}</Err>
      {d && (
        <>
          <div className="tiles">
            <Tile label="Penjualan" value={rp(d.sales.total)} sub={`${d.sales.count} order`} />
            {Object.entries(d.by_method).map(([k, v]) => <Tile key={k} label={METHOD_LABEL[k]} value={rp(v)} sub={k !== 'tunai' ? 'cocokkan dengan mutasi bank' : ''} />)}
            <Tile label="Belanja bahan" value={rp(d.purchases.total)} sub={`laci ${rp(d.purchases.laci)} · owner ${rp(d.purchases.owner)}`} />
            <Tile label="Selisih kas shift" value={rp(d.cash_diff.total)} sub={`${d.cash_diff.shifts} shift ditutup`} tone={d.cash_diff.total < 0 ? 'bad' : ''} />
            <Tile label="Diskon" value={rp(d.sales.discount)} tone={d.sales.discount > 0 ? 'warn' : ''} onClick={() => show('diskon')} />
            <Tile label="Order dibatalkan" value={d.voids.orders} sub={d.voids.value > 0 ? `termasuk ${rp(d.voids.value)} yang sudah dibayar` : ''} tone={d.voids.orders > 0 ? 'warn' : ''} onClick={() => show('order_batal')} />
            <Tile label="Item dibatalkan" value={d.void_items.count} sub={rp(d.void_items.value)} tone={d.void_items.count > 0 ? 'warn' : ''} onClick={() => show('item_batal')} />
            <Tile label="Selisih stok opname" value={rp(d.opname_value)} tone={d.opname_value < 0 ? 'bad' : ''} sub="nilai bahan hilang/lebih" />
            <Tile label="Bahan rusak" value={rp(d.waste_value)} tone={d.waste_value > 0 ? 'warn' : ''} />
            <Tile label="Cetak ulang struk/tiket" value={d.reprints} tone={d.reprints > 0 ? 'warn' : ''} onClick={() => show('cetak_ulang')} />
            <Tile label="PIN salah" value={d.failed_logins} tone={d.failed_logins > 0 ? 'warn' : ''} sub="login + persetujuan" onClick={() => show('pin_salah')} />
          </div>
          <Events from={from} to={to} kind={kind} setKind={setKind} onOpen={setOpenOrder} />
          <div className="grid2">
            <div className="card">
              <h3>Shift sekarang</h3>
              {d.open_shift ? (
                <>
                  <p>Dibuka {dt(d.open_shift.opened_at)} oleh <strong>{d.open_shift.opened_by}</strong></p>
                  <p>Uang di laci seharusnya saat ini: <strong className="big">{rp(d.open_shift.expected_now)}</strong></p>
                  <p className="muted small">Bisa dipakai untuk cek mendadak: hitung laci dan bandingkan. Order belum dibayar: {d.open_shift.open_orders}</p>
                </>
              ) : <p className="muted">Tidak ada shift yang terbuka.</p>}
              <button onClick={() => goTo('laporan')}>Lihat laporan detail →</button>
            </div>
            <div className="card">
              <h3>Menu terlaris</h3>
              <table className="tbl"><tbody>
                {d.top_items.map((t) => <tr key={t.name}><td>{t.name}</td><td className="r">{t.qty}×</td><td className="r">{rp(t.value)}</td></tr>)}
              </tbody></table>
              {d.low_stock.length > 0 && (
                <>
                  <h3>Stok menipis</h3>
                  {d.low_stock.map((g) => <div key={g.name} className="warn small">{g.name}: {num(g.stock)} {g.unit} (min {num(g.min_stock)})</div>)}
                </>
              )}
            </div>
          </div>
        </>
      )}
      {openOrder && <OrderDetail orderId={openOrder} onClose={() => setOpenOrder(null)} />}
    </div>
  )
}
