import React, { useState } from 'react'
import readExcelFile from 'read-excel-file/browser'
import { rpc } from '../api.js'
import { rp } from '../format.js'
import { Modal, Err } from '../components/ui.jsx'

const clean = (v) => (v == null ? '' : String(v).trim())
const toNum = (v) => {
  if (v == null || v === '') return null
  if (typeof v === 'number') return v
  const s = String(v).replace(/rp/i, '').replace(/\s/g, '')
  // "25.000" atau "25,000" = ribuan; "0,5" = desimal
  if (/^\d{1,3}([.,]\d{3})+$/.test(s)) return Number(s.replace(/[.,]/g, ''))
  const n = Number(s.replace(',', '.'))
  return Number.isFinite(n) ? n : NaN
}

// "Nasi putih 1; Ayam 100; Telur 0,5" -> [{ingredient, qty}]
function parseRecipe(text) {
  const t = clean(text)
  if (!t) return { recipe: null }
  const out = []
  for (const part of t.split(/[;\n]/).map((p) => p.trim()).filter(Boolean)) {
    const m = part.match(/^(.*\S)\s+([\d]+(?:[.,]\d+)?)\s*$/)
    if (!m) return { error: `resep "${part}" harus berformat: nama bahan jumlah` }
    out.push({ ingredient: m[1].trim(), qty: Number(m[2].replace(',', '.')) })
  }
  return { recipe: out }
}

function parseCsv(text) {
  const first = text.split(/\r?\n/)[0] || ''
  const sep = (first.match(/;/g) || []).length > (first.match(/,/g) || []).length ? ';' : ','
  return text.split(/\r?\n/).filter((l) => l.trim()).map((line) => {
    const cells = []; let cur = ''; let q = false
    for (const ch of line) {
      if (ch === '"') q = !q
      else if (ch === sep && !q) { cells.push(cur); cur = '' } else cur += ch
    }
    cells.push(cur)
    return cells
  })
}

const isHeader = (row) => /nama/i.test(clean(row?.[0]))

async function readFile(file) {
  if (/\.csv$/i.test(file.name)) {
    return { menuRows: parseCsv(await file.text()), bahanRows: [] }
  }
  const sheets = await readExcelFile(file)
  const find = (re) => sheets.find((x) => re.test(x.sheet))
  const menuSheet = find(/menu/i) || sheets.find((x) => !/petunjuk|bahan/i.test(x.sheet)) || sheets[0]
  const bahanSheet = find(/bahan/i)
  const menuRows = menuSheet ? menuSheet.data : []
  const bahanRows = bahanSheet ? bahanSheet.data : []
  return { menuRows, bahanRows }
}

function analyse({ menuRows, bahanRows }) {
  const ingredients = []; const menu = []; const problems = []; const skipped = []
  const bRows = isHeader(bahanRows[0]) ? bahanRows.slice(1) : bahanRows
  bRows.forEach((r, i) => {
    const name = clean(r[0]); if (!name) return
    const unit = clean(r[1]); const min = toNum(r[2])
    if (!unit) problems.push(`Bahan baris ${i + 2} (${name}): satuan kosong`)
    else if (Number.isNaN(min)) problems.push(`Bahan baris ${i + 2} (${name}): stok minimum bukan angka`)
    else ingredients.push({ name, unit, min_stock: min ?? 0 })
  })
  const mRows = isHeader(menuRows[0]) ? menuRows.slice(1) : menuRows
  const seen = new Set()
  mRows.forEach((r, i) => {
    const name = clean(r[0]); if (!name) return
    const row = i + 2
    const price = toNum(r[2])
    if (seen.has(name.toLowerCase())) { problems.push(`Menu baris ${row}: "${name}" dobel`); return }
    seen.add(name.toLowerCase())
    if (price == null) { skipped.push(name); return }
    if (Number.isNaN(price) || price < 0) { problems.push(`Menu baris ${row} (${name}): harga "${r[2]}" bukan angka`); return }
    const rc = parseRecipe(r[3])
    if (rc.error) { problems.push(`Menu baris ${row} (${name}): ${rc.error}`); return }
    menu.push({ name, category: clean(r[1]) || 'Lainnya', price: Math.round(price), recipe: rc.recipe })
  })
  return { ingredients, menu, problems, skipped }
}

export default function ImportMenu({ onClose, onDone }) {
  const [data, setData] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState(null)

  const pick = async (e) => {
    const f = e.target.files[0]; if (!f) return
    setErr(''); setData(null); setResult(null)
    try { setData(analyse(await readFile(f))) } catch (x) { setErr('File tidak bisa dibaca. Pakai file .xlsx dari template atau .csv. (' + x.message + ')') }
  }

  const go = async () => {
    setBusy(true); setErr('')
    try {
      const r = await rpc('pos_menu_import', { p_ingredients: data.ingredients, p_menu: data.menu })
      setResult(r); onDone()
    } catch (x) { setErr(x.message) } finally { setBusy(false) }
  }

  const cats = data ? [...new Set(data.menu.map((m) => m.category))] : []

  return (
    <Modal title="Impor menu dari Excel" onClose={onClose} wide>
      {!result && (
        <>
          <ol className="small">
            <li><a href="/template-impor-menu.xlsx" download>Unduh template Excel</a>, isi sheet <b>Menu</b> (Nama, Kategori, Harga, Resep opsional) dan sheet <b>Bahan</b> jika memakai resep.</li>
            <li>Pilih file yang sudah diisi di bawah, cek pratinjau, lalu tekan Impor.</li>
          </ol>
          <input type="file" accept=".xlsx,.csv" onChange={pick} />
        </>
      )}
      <Err>{err}</Err>
      {data && !result && (
        <>
          <div className="ok-box">
            Siap diimpor: <b>{data.menu.length} menu</b> dalam {cats.length} kategori
            {data.ingredients.length > 0 && <>, <b>{data.ingredients.length} bahan</b></>}.
            Menu yang namanya sudah ada akan diperbarui, tidak dobel.
          </div>
          {data.skipped.length > 0 && (
            <p className="warn small">{data.skipped.length} menu dilewati karena harganya kosong: {data.skipped.slice(0, 15).join(', ')}{data.skipped.length > 15 ? ', ...' : ''}</p>
          )}
          {data.problems.length > 0 && (
            <div className="error small">
              <b>Perbaiki dulu di file ({data.problems.length}):</b>
              <ul>{data.problems.slice(0, 20).map((p, i) => <li key={i}>{p}</li>)}</ul>
            </div>
          )}
          <div style={{ maxHeight: 300, overflowY: 'auto' }}>
            <table className="tbl">
              <thead><tr><th>Menu</th><th>Kategori</th><th className="r">Harga</th><th>Resep</th></tr></thead>
              <tbody>{data.menu.map((m) => (
                <tr key={m.name}><td>{m.name}</td><td>{m.category}</td><td className="r">{rp(m.price)}</td>
                  <td className="small">{m.recipe ? m.recipe.map((r) => `${r.ingredient} ${r.qty}`).join(', ') : '-'}</td></tr>
              ))}</tbody>
            </table>
          </div>
          <button className="primary full" disabled={busy || data.problems.length > 0 || (data.menu.length + data.ingredients.length === 0)} onClick={go}>
            {busy ? 'Mengimpor...' : `Impor ${data.menu.length} menu`}
          </button>
        </>
      )}
      {result && (
        <div>
          <div className="ok-box">
            Impor selesai: {result.menu_baru} menu baru, {result.menu_diperbarui} menu diperbarui
            {result.harga_berubah > 0 && ` (${result.harga_berubah} harga berubah)`}, {result.bahan_baru} bahan baru, {result.bahan_diperbarui} bahan diperbarui.
          </div>
          <button className="primary full" onClick={onClose}>Selesai</button>
        </div>
      )}
    </Modal>
  )
}
