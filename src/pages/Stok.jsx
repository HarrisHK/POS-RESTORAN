import React, { useState } from 'react'
import { rpc } from '../api.js'
import { num, rp } from '../format.js'
import { useLoad, Err } from '../components/ui.jsx'

export default function Stok({ me }) {
  const isOwner = me.staff.role === 'owner'
  const ings = useLoad(() => rpc('pos_ingredient_list'), [])
  const [counts, setCounts] = useState({})
  const [waste, setWaste] = useState({ id: '', qty: '', reason: '' })
  const [err, setErr] = useState('')
  const [ok, setOk] = useState('')
  const [result, setResult] = useState(null)
  const list = (ings.data || []).filter((g) => g.active)

  const saveOpname = async () => {
    const items = Object.entries(counts).filter(([, v]) => v !== '').map(([id, v]) => ({ ingredient_id: id, counted: Number(String(v).replace(',', '.')) }))
    if (!items.length) return setErr('Isi hitungan minimal satu bahan')
    if (!window.confirm(`Simpan hasil hitung ${items.length} bahan?`)) return
    setErr(''); setOk('')
    try {
      const r = await rpc('pos_stock_opname', { p_items: items })
      setCounts({}); setOk('Stok opname tersimpan'); setResult(r.result || null); ings.reload()
    } catch (e) { setErr(e.message) }
  }

  return (
    <div className="grid2">
      <div className="card">
        <h3>Stok opname (hitung fisik)</h3>
        <p className="muted small">Hitung jumlah bahan yang benar-benar ada di dapur/gudang, lalu isi di bawah. Kosongkan bahan yang tidak dihitung.</p>
        <table className="tbl">
          <thead><tr><th>Bahan</th>{isOwner && <th className="r">Stok sistem</th>}<th>Hitungan fisik</th></tr></thead>
          <tbody>
            {list.map((g) => (
              <tr key={g.id} className={isOwner && Number(g.stock) <= Number(g.min_stock) ? 'low' : ''}>
                <td>{g.name} <span className="muted small">({g.unit})</span></td>
                {isOwner && <td className="r">{num(g.stock)}</td>}
                <td><input inputMode="decimal" value={counts[g.id] ?? ''} onChange={(e) => setCounts({ ...counts, [g.id]: e.target.value })} /></td>
              </tr>
            ))}
          </tbody>
        </table>
        <Err>{err || ings.error}</Err>
        {ok && <div className="ok-box">{ok}</div>}
        {result && (
          <table className="tbl">
            <thead><tr><th>Bahan</th><th className="r">Sistem</th><th className="r">Fisik</th><th className="r">Selisih</th><th className="r">Nilai</th></tr></thead>
            <tbody>{result.map((r, i) => (
              <tr key={i}><td>{r.bahan}</td><td className="r">{num(r.sistem)}</td><td className="r">{num(r.fisik)}</td>
                <td className={'r ' + (r.selisih < 0 ? 'neg' : '')}>{num(r.selisih)}</td><td className="r">{rp(r.nilai_selisih)}</td></tr>
            ))}</tbody>
          </table>
        )}
        <button className="primary" onClick={saveOpname}>Simpan hasil hitung</button>
      </div>
      <div className="card">
        <h3>Catat bahan rusak / basi / terbuang</h3>
        <select value={waste.id} onChange={(e) => setWaste({ ...waste, id: e.target.value })}>
          <option value="">Pilih bahan...</option>
          {list.map((g) => <option key={g.id} value={g.id}>{g.name} ({g.unit})</option>)}
        </select>
        <label>Jumlah<input inputMode="decimal" value={waste.qty} onChange={(e) => setWaste({ ...waste, qty: e.target.value })} /></label>
        <label>Alasan<input value={waste.reason} onChange={(e) => setWaste({ ...waste, reason: e.target.value })} placeholder="basi, jatuh, salah masak..." /></label>
        <button onClick={async () => {
          setErr(''); setOk('')
          try {
            await rpc('pos_stock_waste', { p_ingredient_id: waste.id, p_qty: Number(String(waste.qty).replace(',', '.')), p_reason: waste.reason })
            setWaste({ id: '', qty: '', reason: '' }); setOk('Bahan rusak tercatat'); ings.reload()
          } catch (e) { setErr(e.message) }
        }} disabled={!waste.id || !waste.qty || !waste.reason.trim()}>Simpan</button>
      </div>
    </div>
  )
}
