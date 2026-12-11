import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, num, dt, today, daysAgo, METHOD_LABEL } from '../format.js'
import { useLoad, Err, DateRange } from '../components/ui.jsx'

function Tile({ label, value, sub, tone }) {
  return <div className={'tile ' + (tone || '')}><div className="tile-label">{label}</div><div className="tile-value">{value}</div>{sub && <div className="small muted">{sub}</div>}</div>
}

export default function Dashboard({ goTo }) {
  const [from, setFrom] = useState(today())
  const [to, setTo] = useState(today())
  const r = useLoad(() => rpc('pos_report_summary', { p_from: from, p_to: to }), [from, to])
  const d = r.data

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
            <Tile label="Diskon" value={rp(d.sales.discount)} tone={d.sales.discount > 0 ? 'warn' : ''} />
            <Tile label="Order dibatalkan" value={d.voids.orders} sub={d.voids.value > 0 ? `termasuk ${rp(d.voids.value)} yang sudah dibayar` : ''} tone={d.voids.orders > 0 ? 'warn' : ''} />
            <Tile label="Item dibatalkan" value={d.void_items.count} sub={rp(d.void_items.value)} tone={d.void_items.count > 0 ? 'warn' : ''} />
            <Tile label="Selisih stok opname" value={rp(d.opname_value)} tone={d.opname_value < 0 ? 'bad' : ''} sub="nilai bahan hilang/lebih" />
            <Tile label="Bahan rusak" value={rp(d.waste_value)} tone={d.waste_value > 0 ? 'warn' : ''} />
            <Tile label="Cetak ulang struk/tiket" value={d.reprints} tone={d.reprints > 0 ? 'warn' : ''} />
            <Tile label="PIN salah" value={d.failed_logins} tone={d.failed_logins > 0 ? 'warn' : ''} sub="login + persetujuan" />
          </div>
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
    </div>
  )
}
