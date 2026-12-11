import React, { useState } from 'react'
import { rpc } from '../api.js'
import { Err } from '../components/ui.jsx'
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
          <Err>{err}</Err>
          {ok && <div className="ok-box">{ok}</div>}
          <button className="primary" onClick={async () => {
            setErr(''); setOk('')
            try { await rpc('pos_settings_save', { p_name: s.name, p_address: s.address, p_phone: s.phone, p_footer: s.receipt_footer }); setOk('Tersimpan'); refreshMe() }
            catch (e) { setErr(e.message) }
          }}>Simpan</button>
        </div>
      )}
    </div>
  )
}
