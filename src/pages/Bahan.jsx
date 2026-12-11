import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, num } from '../format.js'
import { useLoad, Err, Modal } from '../components/ui.jsx'

export default function Bahan() {
  const ings = useLoad(() => rpc('pos_ingredient_list'), [])
  const [edit, setEdit] = useState(null)
  return (
    <div className="card">
      <div className="row between"><h3>Bahan baku</h3><button className="primary" onClick={() => setEdit({ name: '', unit: '', min_stock: '', active: true })}>+ Bahan baru</button></div>
      <p className="muted small">Pakai satuan terkecil yang praktis (gram, ml, butir, porsi). Stok hanya berubah lewat belanja, penjualan, bahan rusak, dan stok opname, semuanya tercatat.</p>
      <Err>{ings.error}</Err>
      <table className="tbl">
        <thead><tr><th>Bahan</th><th>Satuan</th><th className="r">Stok</th><th className="r">Min</th><th className="r">Harga beli terakhir</th><th></th></tr></thead>
        <tbody>
          {(ings.data || []).map((g) => (
            <tr key={g.id} className={!g.active ? 'void' : Number(g.stock) <= Number(g.min_stock) ? 'low' : ''}>
              <td>{g.name}</td><td>{g.unit}</td><td className="r">{num(g.stock)}</td><td className="r">{num(g.min_stock)}</td>
              <td className="r">{rp(g.last_price)} / {g.unit}</td>
              <td><button className="ghost small" onClick={() => setEdit({ ...g })}>Ubah</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      {edit && <Form g={edit} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); ings.reload() }} />}
    </div>
  )
}

function Form({ g, onClose, onSaved }) {
  const [f, setF] = useState(g)
  const [err, setErr] = useState('')
  return (
    <Modal title={g.id ? 'Ubah bahan' : 'Bahan baru'} onClose={onClose}>
      <label>Nama<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
      <label>Satuan<input value={f.unit} onChange={(e) => setF({ ...f, unit: e.target.value })} placeholder="gram, ml, butir, porsi..." /></label>
      <label>Stok minimum (peringatan)<input inputMode="decimal" value={f.min_stock} onChange={(e) => setF({ ...f, min_stock: e.target.value })} /></label>
      <label className="inline"><input type="checkbox" checked={f.active} onChange={(e) => setF({ ...f, active: e.target.checked })} /> Aktif</label>
      {!g.id && <p className="muted small">Stok awal diisi lewat Stok opname setelah bahan dibuat.</p>}
      <Err>{err}</Err>
      <button className="primary full" onClick={async () => {
        setErr('')
        try { await rpc('pos_ingredient_save', { p_id: f.id || null, p_name: f.name, p_unit: f.unit, p_min_stock: Number(String(f.min_stock).replace(',', '.')) || 0, p_active: f.active }); onSaved() }
        catch (e) { setErr(e.message) }
      }}>Simpan</button>
    </Modal>
  )
}
