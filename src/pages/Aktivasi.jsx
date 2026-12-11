import React, { useState } from 'react'
import { rpc, setDevice, guessDeviceName } from '../api.js'
import { Err } from '../components/ui.jsx'

// Layar pertama di perangkat baru: aktifkan perangkat (owner login email + password)
// atau daftarkan resto baru.
export default function Aktivasi({ onActivated, startMode = 'aktifkan' }) {
  const [mode, setMode] = useState(startMode)
  return (
    <div className="center-page">
      <div className="card login wide-login">
        <h2>POS Restoran</h2>
        <div className="chips">
          <button className={mode === 'aktifkan' ? 'active' : ''} onClick={() => setMode('aktifkan')}>Aktifkan perangkat ini</button>
          <button className={mode === 'daftar' ? 'active' : ''} onClick={() => setMode('daftar')}>Daftar resto baru</button>
        </div>
        {mode === 'aktifkan' ? <Activate onActivated={onActivated} /> : <Signup onActivated={onActivated} />}
      </div>
    </div>
  )
}

function Activate({ onActivated }) {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [name, setName] = useState(guessDeviceName())
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e) => {
    e.preventDefault()
    if (busy) return
    setBusy(true); setErr('')
    try {
      const r = await rpc('pos_device_activate', { p_email: email, p_password: password, p_device_name: name }, { auth: false })
      setDevice(r.device_token)
      onActivated()
    } catch (e2) { setErr(e2.message) } finally { setBusy(false) }
  }
  return (
    <form onSubmit={submit}>
      <p className="muted small">Owner resto mengaktifkan setiap tablet/HP kasir satu kali saja. Setelah itu pegawai cukup memilih nama dan memasukkan PIN.</p>
      <label>Email owner<input type="email" autoComplete="username" value={email} onChange={(e) => setEmail(e.target.value)} required /></label>
      <label>Password<input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required /></label>
      <label>Nama perangkat ini<input value={name} onChange={(e) => setName(e.target.value)} placeholder="misalnya Tablet kasir depan" /></label>
      <Err>{err}</Err>
      <button className="primary full" disabled={busy}>{busy ? 'Memproses...' : 'Aktifkan'}</button>
      <p className="muted small">Lupa password? Hubungi admin aplikasi untuk reset.</p>
    </form>
  )
}

function Signup({ onActivated }) {
  const [f, setF] = useState({ resto: '', owner: '', phone: '', email: '', password: '', pin: '', pin2: '', device: guessDeviceName() })
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const submit = async (e) => {
    e.preventDefault()
    if (busy) return
    if (f.password.length < 8) return setErr('Password minimal 8 karakter')
    if (!/^[0-9]{4,6}$/.test(f.pin)) return setErr('PIN owner harus 4 sampai 6 angka')
    if (f.pin !== f.pin2) return setErr('Ulangi PIN tidak sama')
    setBusy(true); setErr('')
    try {
      const r = await rpc('pos_signup', {
        p_restaurant: f.resto, p_owner_name: f.owner, p_email: f.email, p_password: f.password,
        p_pin: f.pin, p_phone: f.phone, p_device_name: f.device,
      }, { auth: false })
      setDevice(r.device_token)
      onActivated()
    } catch (e2) { setErr(e2.message) } finally { setBusy(false) }
  }
  return (
    <form onSubmit={submit}>
      <label>Nama restoran<input value={f.resto} onChange={set('resto')} required maxLength={80} /></label>
      <label>Nama owner<input value={f.owner} onChange={set('owner')} required maxLength={60} /></label>
      <label>No. HP/WhatsApp<input inputMode="tel" value={f.phone} onChange={set('phone')} maxLength={30} /></label>
      <label>Email (untuk login owner)<input type="email" autoComplete="username" value={f.email} onChange={set('email')} required /></label>
      <label>Password (minimal 8 karakter)<input type="password" autoComplete="new-password" value={f.password} onChange={set('password')} required /></label>
      <div className="row gap">
        <label>PIN owner (4-6 angka)<input type="password" inputMode="numeric" value={f.pin} onChange={set('pin')} required /></label>
        <label>Ulangi PIN<input type="password" inputMode="numeric" value={f.pin2} onChange={set('pin2')} required /></label>
      </div>
      <p className="muted small">PIN owner dipakai untuk masuk ke kasir dan untuk menyetujui pembatalan/diskon. Jangan berikan ke pegawai.</p>
      <label>Nama perangkat ini<input value={f.device} onChange={set('device')} /></label>
      <Err>{err}</Err>
      <button className="primary full" disabled={busy}>{busy ? 'Memproses...' : 'Daftar'}</button>
    </form>
  )
}
