import React, { useState } from 'react'
import { rpc } from '../api.js'
import { rp, dt, num, today, daysAgo } from '../format.js'
import { MoneyInput, useLoad, Err, DateRange, Modal } from '../components/ui.jsx'

// Kompres foto nota jadi JPEG kecil supaya hemat penyimpanan.
function compress(file) {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.onload = () => {
      const scale = Math.min(1, 1000 / Math.max(img.width, img.height))
      const c = document.createElement('canvas')
      c.width = Math.round(img.width * scale); c.height = Math.round(img.height * scale)
      c.getContext('2d').drawImage(img, 0, 0, c.width, c.height)
      resolve(c.toDataURL('image/jpeg', 0.6))
      URL.revokeObjectURL(img.src)
    }
    img.onerror = reject
    img.src = URL.createObjectURL(file)
  })
}

export default function Belanja({ me }) {
  const isOwner = me.staff.role === 'owner'
  const ingredients = useLoad(() => rpc('pos_ingredient_list'), [])
  const [from, setFrom] = useState(daysAgo(isOwner ? 6 : 0))
  const [to, setTo] = useState(today())
  const list = useLoad(() => rpc('pos_purchase_list', { p_from: from, p_to: to }), [from, to])
  const [rows, setRows] = useState([{ ingredient_id: '', qty: '', total: '' }])
  const [supplier, setSupplier] = useState('')
  const [source, setSource] = useState(me.shift ? 'laci' : 'owner')
  const [note, setNote] = useState('')
  const [photo, setPhoto] = useState(null)
  const [err, setErr] = useState('')
  const [ok, setOk] = useState('')
  const [busy, setBusy] = useState(false)
  const [viewPhoto, setViewPhoto] = useState(null)

  const ings = (ingredients.data || []).filter((g) => g.active)
  const upd = (i, patch) => setRows(rows.map((r, j) => (j === i ? { ...r, ...patch } : r)))
  const grand = rows.reduce((s, r) => s + (Number(r.total) || 0), 0)

  const save = async () => {
    setErr(''); setOk('')
    const items = rows.filter((r) => r.ingredient_id).map((r) => {
      const qty = Number(String(r.qty).replace(',', '.'))
      return { ingredient_id: r.ingredient_id, qty, unit_price: qty > 0 ? (Number(r.total) || 0) / qty : 0 }
    })
    if (!items.length) return setErr('Isi minimal satu bahan')
    if (items.some((i) => !(i.qty > 0))) return setErr('Jumlah setiap bahan harus diisi')
    if (!photo && !window.confirm('Belum ada foto nota. Simpan tanpa foto?')) return
    setBusy(true)
    try {
      const r = await rpc('pos_purchase_create', { p_supplier: supplier, p_source: source, p_note: note, p_photo: photo, p_items: items })
      setOk(`Belanja tersimpan, total ${rp(r.total)}`)
      setRows([{ ingredient_id: '', qty: '', total: '' }]); setSupplier(''); setNote(''); setPhoto(null)
      list.reload()
    } catch (e) { setErr(e.message) } finally { setBusy(false) }
  }

  return (
    <div className="grid2">
      <div className="card">
        <h3>Input belanja bahan</h3>
        <label>Tempat belanja / supplier<input value={supplier} onChange={(e) => setSupplier(e.target.value)} placeholder="Pasar, toko, supplier..." /></label>
        <div className="chips">
          <button className={source === 'laci' ? 'active' : ''} onClick={() => setSource('laci')} disabled={!me.shift}>Uang dari laci kasir</button>
          <button className={source === 'owner' ? 'active' : ''} onClick={() => setSource('owner')}>Uang dari owner</button>
        </div>
        {rows.map((r, i) => {
          const g = ings.find((x) => x.id === r.ingredient_id)
          return (
            <div key={i} className="purchase-row">
              <select value={r.ingredient_id} onChange={(e) => upd(i, { ingredient_id: e.target.value })}>
                <option value="">Pilih bahan...</option>
                {ings.map((x) => <option key={x.id} value={x.id}>{x.name} ({x.unit})</option>)}
              </select>
              <input inputMode="decimal" placeholder={`Jumlah${g ? ' (' + g.unit + ')' : ''}`} value={r.qty} onChange={(e) => upd(i, { qty: e.target.value })} />
              <MoneyInput placeholder="Total harga" value={r.total} onChange={(v) => upd(i, { total: v })} />
              <button className="ghost" onClick={() => setRows(rows.filter((_, j) => j !== i))}>✕</button>
            </div>
          )
        })}
        <button onClick={() => setRows([...rows, { ingredient_id: '', qty: '', total: '' }])}>+ Tambah bahan</button>
        {ings.length === 0 && <p className="muted small">Belum ada daftar bahan. Owner menambahkannya di tab Bahan.</p>}
        <label>Catatan<input value={note} onChange={(e) => setNote(e.target.value)} /></label>
        <label>Foto nota
          <input type="file" accept="image/*" capture="environment" onChange={async (e) => {
            const f = e.target.files[0]; if (f) setPhoto(await compress(f))
          }} />
        </label>
        {photo && <img src={photo} alt="nota" className="thumb" />}
        <p className="big">Total belanja: <strong>{rp(grand)}</strong></p>
        <Err>{err}</Err>
        {ok && <div className="ok-box">{ok}</div>}
        <button className="primary full" disabled={busy} onClick={save}>{busy ? 'Menyimpan...' : 'Simpan belanja'}</button>
      </div>
      <div className="card">
        <h3>Riwayat belanja {isOwner ? '' : '(milik Anda)'}</h3>
        <DateRange from={from} to={to} setFrom={setFrom} setTo={setTo} />
        <Err>{list.error}</Err>
        {(list.data || []).map((p) => (
          <div key={p.id} className="purchase-card">
            <div className="row between"><strong>{p.supplier || 'Belanja'}</strong><strong>{rp(p.total)}</strong></div>
            <div className="small muted">{dt(p.created_at)} · {p.by} · {p.source === 'laci' ? 'uang laci' : 'uang owner'}</div>
            <div className="small">{(p.items || []).map((i) => `${i.name} ${num(i.qty)} ${i.unit} (${rp(i.subtotal)})`).join(', ')}</div>
            {p.note && <div className="small muted">{p.note}</div>}
            {isOwner && p.has_photo && <button className="ghost small" onClick={async () => setViewPhoto((await rpc('pos_purchase_photo', { p_id: p.id })).photo)}>Lihat nota</button>}
            {!p.has_photo && <span className="small warn">Tanpa foto nota</span>}
          </div>
        ))}
      </div>
      {viewPhoto && <Modal title="Foto nota" onClose={() => setViewPhoto(null)} wide><img src={viewPhoto} alt="nota" style={{ width: '100%' }} /></Modal>}
    </div>
  )
}
