import React, { useState } from 'react'
import { rpc } from '../api.js'
import { Err, useLoad } from '../components/ui.jsx'
import { dt } from '../format.js'
import { getPaper, setPaper, getAutoKitchen, setAutoKitchen, printReceipt, printKitchenTicket } from '../print.js'

export default function Pengaturan({ me, refreshMe }) {
  const isOwner = me.staff.role === 'owner'
  const [paper, setP] = useState(getPaper())
  const [auto, setA] = useState(getAutoKitchen())
  const [s, setS] = useState(me.settings || {})
  const [err, setErr] = useState('')
  const [ok, setOk] = useState('')

  const sample = { no: 0, label: 'Contoh', status: 'paid', created_at: new Date().toISOString(), paid_at: new Date().toISOString(),
    created_by: me.staff.name, paid_by: me.staff.name, subtotal: 25000, discount: 0, total: 25000, payment_method: 'tunai', amount_received: 50000,
    items: [{ status: 'active', name: 'Nasi Goreng', qty: 1, price: 20000 }, { status: 'active', name: 'Es Teh', qty: 1, price: 5000 }],
    print_no: 1, settings: s }

  return (
    <div className="grid2">
      <div className="card">
        <h3>Printer (perangkat ini)</h3>
        <label>Lebar kertas thermal
          <select value={paper} onChange={(e) => { setP(e.target.value); setPaper(e.target.value) }}>
            <option value="58">58 mm</option><option value="80">80 mm</option>
          </select>
        </label>
        <label className="inline"><input type="checkbox" checked={auto} onChange={(e) => { setA(e.target.checked); setAutoKitchen(e.target.checked) }} /> Cetak tiket dapur otomatis saat order dikirim</label>
        <div className="row gap wrap">
          <button onClick={() => printReceipt(sample)}>Tes cetak struk</button>
          <button onClick={() => printKitchenTicket({ order_no: 0, ticket_no: 1, label: 'Contoh', by: me.staff.name, printed_at: new Date().toISOString(), items: [{ qty: 2, name: 'Nasi Goreng', note: 'pedas' }] })}>Tes cetak tiket dapur</button>
        </div>
        <p className="muted small">Di dialog cetak, pilih printer thermal, atur margin "Tidak ada", dan matikan header/footer. Android: pasang aplikasi layanan cetak untuk printer Bluetooth (misalnya RawBT) lalu pilih printernya di dialog cetak.</p>
      </div>
      {isOwner && (
        <div className="card">
          <h3>Data restoran (untuk struk)</h3>
          <label>Nama<input value={s.name || ''} onChange={(e) => setS({ ...s, name: e.target.value })} /></label>
          <label>Alamat<input value={s.address || ''} onChange={(e) => setS({ ...s, address: e.target.value })} /></label>
          <label>Telepon<input value={s.phone || ''} onChange={(e) => setS({ ...s, phone: e.target.value })} /></label>
          <label>Catatan bawah struk<input value={s.receipt_footer || ''} onChange={(e) => setS({ ...s, receipt_footer: e.target.value })} /></label>
          <label>Zona waktu
            <select value={s.timezone || 'Asia/Jakarta'} onChange={(e) => setS({ ...s, timezone: e.target.value })}>
              <option value="Asia/Jakarta">WIB (Jakarta)</option>
              <option value="Asia/Makassar">WITA (Makassar, Bali)</option>
              <option value="Asia/Jayapura">WIT (Jayapura)</option>
            </select>
          </label>
          <Err>{err}</Err>
          {ok && <div className="ok-box">{ok}</div>}
          <button className="primary" onClick={async () => {
            setErr(''); setOk('')
            try { await rpc('pos_settings_save', { p_name: s.name, p_address: s.address, p_phone: s.phone, p_footer: s.receipt_footer, p_timezone: s.timezone || 'Asia/Jakarta' }); setOk('Tersimpan'); refreshMe() }
            catch (e) { setErr(e.message) }
          }}>Simpan</button>
        </div>
      )}
      {isOwner && <Devices me={me} />}
      {isOwner && <Account me={me} />}
    </div>
  )
}

function Devices({ me }) {
  const list = useLoad(() => rpc('pos_device_list'), [])
  const [err, setErr] = useState('')
  return (
    <div className="card">
      <h3>Perangkat aktif</h3>
      <p className="muted small">Tablet/HP yang boleh dipakai login pegawai. Cabut perangkat yang hilang, rusak, atau dibawa pulang pegawai yang keluar.</p>
      {list.data?.map((d) => (
        <div key={d.id} className="row between gap purchase-card">
          <div>
            <strong>{d.name}</strong>{d.id === me.device_id && <span className="badge paid"> perangkat ini</span>}
            <div className="muted small">Aktif sejak {dt(d.created_at)} · terakhir dipakai {d.last_seen_at ? dt(d.last_seen_at) : '-'}</div>
          </div>
          <button className="ghost" onClick={async () => {
            const self = d.id === me.device_id
            if (!window.confirm(self ? 'Ini perangkat yang sedang Anda pakai. Cabut dan keluar sekarang?' : `Cabut perangkat "${d.name}"? Pegawai yang login di sana akan langsung keluar.`)) return
            setErr('')
            try { await rpc('pos_device_revoke', { p_device_id: d.id }); if (self) window.location.reload(); else list.reload() }
            catch (e) { setErr(e.message) }
          }}>Cabut</button>
        </div>
      ))}
      <Err>{err || list.error}</Err>
      <p className="muted small">Untuk menambah perangkat: buka alamat aplikasi di perangkat baru, lalu login dengan email dan password owner.</p>
    </div>
  )
}

function Account({ me }) {
  const acc = useLoad(() => rpc('pos_account_get'), [])
  const [email, setEmail] = useState('')
  const [cur, setCur] = useState('')
  const [pw, setPw] = useState('')
  const [err, setErr] = useState('')
  const [ok, setOk] = useState('')
  const sub = me.settings || {}
  return (
    <div className="card">
      <h3>Akun owner & langganan</h3>
      <p className="muted small">Langganan: {sub.status === 'aktif' ? 'aktif' : sub.status}{sub.active_until ? `, berlaku sampai ${sub.active_until}` : ', tanpa batas'}.</p>
      <p className="muted small">Email login saat ini: <strong>{acc.data?.email || '-'}</strong></p>
      <label>Email baru (kosongkan jika tidak diganti)<input type="email" value={email} onChange={(e) => setEmail(e.target.value)} /></label>
      <label>Password baru (kosongkan jika tidak diganti)<input type="password" autoComplete="new-password" value={pw} onChange={(e) => setPw(e.target.value)} /></label>
      <label>Password saat ini (wajib)<input type="password" autoComplete="current-password" value={cur} onChange={(e) => setCur(e.target.value)} /></label>
      <Err>{err}</Err>
      {ok && <div className="ok-box">{ok}</div>}
      <button className="primary" disabled={!cur || (!email && !pw)} onClick={async () => {
        setErr(''); setOk('')
        try {
          await rpc('pos_account_update', { p_current_password: cur, p_new_email: email, p_new_password: pw })
          setOk('Tersimpan'); setCur(''); setPw(''); setEmail(''); acc.reload()
        } catch (e) { setErr(e.message) }
      }}>Simpan</button>
    </div>
  )
}
