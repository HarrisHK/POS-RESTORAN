import React, { useState } from 'react'
import { rpc } from '../api.js'
import { useLoad, Err, Modal } from '../components/ui.jsx'

export default function Pegawai({ me }) {
  const list = useLoad(() => rpc('pos_staff_admin_list'), [])
  const [edit, setEdit] = useState(null)
  return (
    <div className="card">
      <div className="row between"><h3>Pegawai</h3><button className="primary" onClick={() => setEdit({ name: '', role: 'kasir', active: true })}>+ Pegawai baru</button></div>
      <p className="muted small">Setiap pegawai wajib punya PIN sendiri dan tidak boleh saling pinjam, supaya semua tindakan tercatat atas nama yang benar. PIN owner dipakai untuk menyetujui batal dan diskon, jangan diberitahu ke pegawai.</p>
      <Err>{list.error}</Err>
      <table className="tbl">
        <tbody>
          {(list.data || []).map((s) => (
            <tr key={s.id} className={s.active ? '' : 'void'}>
              <td>{s.name}</td><td>{s.role}</td><td>{!s.active ? 'nonaktif' : s.locked ? <span className="warn">terkunci</span> : 'aktif'}</td>
              <td><button className="ghost small" onClick={() => setEdit({ ...s })}>Ubah</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      {edit && <Form s={edit} me={me} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); list.reload() }} />}
    </div>
  )
}

function Form({ s, onClose, onSaved }) {
  const [f, setF] = useState({ ...s, pin: '' })
  const [err, setErr] = useState('')
  return (
    <Modal title={s.id ? 'Ubah pegawai' : 'Pegawai baru'} onClose={onClose}>
      <label>Nama<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
      <label>Peran
        <select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value })}>
          <option value="kasir">Kasir / pegawai</option>
          <option value="owner">Owner (bisa lihat laporan dan menyetujui)</option>
        </select>
      </label>
      <label>{s.id ? 'PIN baru (kosongkan jika tidak diganti)' : 'PIN (4-6 angka)'}
        <input inputMode="numeric" type="password" maxLength={6} value={f.pin} onChange={(e) => setF({ ...f, pin: e.target.value.replace(/\D/g, '') })} />
      </label>
      <label className="inline"><input type="checkbox" checked={f.active} onChange={(e) => setF({ ...f, active: e.target.checked })} /> Aktif</label>
      {s.locked && <p className="small">Menyimpan akan membuka kunci akun ini.</p>}
      <Err>{err}</Err>
      <button className="primary full" onClick={async () => {
        setErr('')
        try { await rpc('pos_staff_save', { p_id: f.id || null, p_name: f.name, p_role: f.role, p_pin: f.pin || null, p_active: f.active }); onSaved() }
        catch (e) { setErr(e.message) }
      }}>Simpan</button>
    </Modal>
  )
}
