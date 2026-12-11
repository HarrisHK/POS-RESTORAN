import React, { useMemo, useState } from 'react'
import { rpc } from '../api.js'
import { rp, num } from '../format.js'
import { useLoad, Err, Modal, MoneyInput } from '../components/ui.jsx'
import ImportMenu from './ImportMenu.jsx'

export default function Menu() {
  const menu = useLoad(() => rpc('pos_menu_list'), [])
  const ings = useLoad(() => rpc('pos_ingredient_list'), [])
  const [edit, setEdit] = useState(null)
  const [importing, setImporting] = useState(false)
  const [cat, setCat] = useState('Semua')
  const [q, setQ] = useState('')
  const all = menu.data || []
  const cats = useMemo(() => ['Semua', ...[...new Set(all.map((m) => m.category || 'Lainnya'))].sort((a, b) => a.localeCompare(b, 'id'))], [all])
  const word = q.trim().toLowerCase()
  const shown = all.filter((m) => (cat === 'Semua' || (m.category || 'Lainnya') === cat) &&
    (!word || m.name.toLowerCase().includes(word) || (m.category || '').toLowerCase().includes(word)))
  return (
    <div className="card">
      <div className="row between wrap gap"><h3>Menu & resep ({all.length})</h3>
        <div className="row gap">
          <button onClick={() => setImporting(true)}>Impor dari Excel</button>
          <button className="primary" onClick={() => setEdit({ name: '', category: '', price: '', active: true, recipe: [] })}>+ Menu baru</button>
        </div>
      </div>
      <p className="muted small">Resep = bahan yang terpakai untuk 1 porsi. Stok bahan otomatis berkurang setiap menu terjual, jadi bisa dibandingkan dengan hasil belanja dan hitung fisik.</p>
      <Err>{menu.error}</Err>
      <div className="menu-filter">
        <select value={cat} onChange={(e) => setCat(e.target.value)} aria-label="Kategori">
          {cats.map((c) => <option key={c} value={c}>{c === 'Semua' ? 'Semua kategori' : c}</option>)}
        </select>
        <input type="search" placeholder="Cari nama menu atau kategori…" value={q} onChange={(e) => setQ(e.target.value)} />
      </div>
      {(word || cat !== 'Semua') && <p className="muted small">Menampilkan {shown.length} dari {all.length} menu</p>}
      <table className="tbl">
        <thead><tr><th>Menu</th><th>Kategori</th><th className="r">Harga</th><th>Resep per porsi</th><th></th></tr></thead>
        <tbody>
          {shown.length === 0 && all.length > 0 && <tr><td colSpan={5} className="muted">Tidak ada menu yang cocok.</td></tr>}
          {shown.map((m) => (
            <tr key={m.id} className={m.active ? '' : 'void'}>
              <td>{m.name}{!m.active && ' (nonaktif)'}</td><td>{m.category}</td><td className="r">{rp(m.price)}</td>
              <td className="small wrap-ok">{m.recipe.length ? m.recipe.map((r) => `${r.name} ${num(r.qty)} ${r.unit}`).join(', ') : <span className="warn">belum ada resep</span>}</td>
              <td><button className="ghost small" onClick={() => setEdit({ ...m })}>Ubah</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      {importing && <ImportMenu onClose={() => setImporting(false)} onDone={() => { menu.reload(); ings.reload() }} />}
      {edit && <MenuForm m={edit} ings={(ings.data || []).filter((g) => g.active)} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); menu.reload() }} />}
    </div>
  )
}

function MenuForm({ m, ings, onClose, onSaved }) {
  const [f, setF] = useState({ ...m, recipe: m.recipe.map((r) => ({ ingredient_id: r.ingredient_id, qty: r.qty })) })
  const [err, setErr] = useState('')
  const setR = (i, patch) => setF({ ...f, recipe: f.recipe.map((r, j) => (j === i ? { ...r, ...patch } : r)) })
  return (
    <Modal title={m.id ? 'Ubah menu' : 'Menu baru'} onClose={onClose}>
      <label>Nama<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
      <label>Kategori<input value={f.category} onChange={(e) => setF({ ...f, category: e.target.value })} placeholder="Makanan, Minuman..." /></label>
      <label>Harga jual<MoneyInput value={f.price} onChange={(v) => setF({ ...f, price: v })} /></label>
      <label className="inline"><input type="checkbox" checked={f.active} onChange={(e) => setF({ ...f, active: e.target.checked })} /> Aktif (tampil di kasir)</label>
      <h4>Resep per porsi</h4>
      {f.recipe.map((r, i) => {
        const g = ings.find((x) => x.id === r.ingredient_id)
        return (
          <div key={i} className="row gap">
            <select className="grow" value={r.ingredient_id} onChange={(e) => setR(i, { ingredient_id: e.target.value })}>
              <option value="">Pilih bahan...</option>
              {ings.map((x) => <option key={x.id} value={x.id}>{x.name} ({x.unit})</option>)}
            </select>
            <input style={{ width: 90 }} inputMode="decimal" value={r.qty} onChange={(e) => setR(i, { qty: e.target.value })} placeholder={g?.unit || 'jumlah'} />
            <button className="ghost" onClick={() => setF({ ...f, recipe: f.recipe.filter((_, j) => j !== i) })}>✕</button>
          </div>
        )
      })}
      <button onClick={() => setF({ ...f, recipe: [...f.recipe, { ingredient_id: '', qty: '' }] })}>+ Bahan</button>
      <Err>{err}</Err>
      <button className="primary full" onClick={async () => {
        setErr('')
        try {
          await rpc('pos_menu_save', {
            p_id: f.id || null, p_name: f.name, p_category: f.category, p_price: Number(f.price) || 0, p_active: f.active,
            p_recipe: f.recipe.filter((r) => r.ingredient_id && Number(String(r.qty).replace(',', '.')) > 0)
              .map((r) => ({ ingredient_id: r.ingredient_id, qty: Number(String(r.qty).replace(',', '.')) })),
          })
          onSaved()
        } catch (e) { setErr(e.message) }
      }}>Simpan</button>
    </Modal>
  )
}
