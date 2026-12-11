import React, { useCallback, useEffect, useState } from 'react'
import { rpc, configured, getAdminToken, setAdminToken, setAdminExpiredHandler } from '../api.js'
import { Err, Modal } from '../components/ui.jsx'
import { dt } from '../format.js'

// Panel admin aplikasi (untuk pemilik aplikasi): daftar resto pelanggan,
// setujui pendaftaran, aktif/nonaktifkan, dan catat masa langganan.
export default function Admin() {
  const [token, setTok] = useState(getAdminToken())
  useEffect(() => { setAdminExpiredHandler(() => setTok(null)) }, [])
  if (!configured) return <div className="center-page">Aplikasi belum dikonfigurasi.</div>
  if (!token) return <AdminLogin onLogin={(t) => { setAdminToken(t); setTok(t) }} />
  return <AdminHome onLogout={async () => {
    try { await rpc('pos_admin_logout', {}, { auth: 'admin' }) } catch { /* sesi mungkin sudah habis */ }
    setAdminToken(null); setTok(null)
  }} />
}

function AdminLogin({ onLogin }) {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e) => {
    e.preventDefault()
    setBusy(true); setErr('')
    try { onLogin((await rpc('pos_admin_login', { p_email: email, p_password: password }, { auth: false })).token) }
    catch (e2) { setErr(e2.message) } finally { setBusy(false) }
  }
  return (
    <div className="center-page">
      <form className="card login wide-login" onSubmit={submit}>
        <h2>Admin aplikasi</h2>
        <label>Email<input type="email" autoComplete="username" value={email} onChange={(e) => setEmail(e.target.value)} required /></label>
        <label>Password<input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required /></label>
        <Err>{err}</Err>
        <button className="primary full" disabled={busy}>{busy ? 'Memproses...' : 'Masuk'}</button>
        <p className="muted small center"><a href="/">← Kembali ke kasir</a></p>
      </form>
    </div>
  )
}

const STATUS_LABEL = { menunggu: 'Menunggu persetujuan', aktif: 'Aktif', nonaktif: 'Nonaktif' }

function addDays(n) {
  const d = new Date(Date.now() + n * 86400000)
  return d.toLocaleDateString('en-CA', { timeZone: 'Asia/Jakarta' })
}

function AdminHome({ onLogout }) {
  const [data, setData] = useState(null)
  const [err, setErr] = useState('')
  const [edit, setEdit] = useState(null)
  const [reset, setReset] = useState(null)
  const [filter, setFilter] = useState('semua')

  const load = useCallback(async () => {
    try { setData(await rpc('pos_admin_overview', {}, { auth: 'admin' })); setErr('') } catch (e) { setErr(e.message) }
  }, [])
  useEffect(() => { load() }, [load])

  if (!data) return <div className="center-page muted">{err || 'Memuat...'}</div>
  const list = data.restaurants.filter((r) => filter === 'semua' || (filter === 'terkunci' ? r.blocked : r.status === filter))
  const count = (f) => data.restaurants.filter((r) => (f === 'terkunci' ? r.blocked : r.status === f)).length

  return (
    <div className="admin-page">
      <div className="row between wrap gap">
        <h2>Admin aplikasi</h2>
        <div className="row gap">
          <span className="muted small">{data.admin.email}</span>
          <button className="ghost" onClick={onLogout}>Keluar</button>
        </div>
      </div>
      <Err>{err}</Err>

      <div className="tiles">
        <div className="tile"><div className="tile-label">Total resto</div><div className="tile-value">{data.restaurants.length}</div></div>
        <div className={'tile' + (count('menunggu') ? ' warn' : '')}><div className="tile-label">Menunggu persetujuan</div><div className="tile-value">{count('menunggu')}</div></div>
        <div className="tile"><div className="tile-label">Aktif</div><div className="tile-value">{data.restaurants.filter((r) => !r.blocked).length}</div></div>
        <div className={'tile' + (data.db_size_mb > 400 ? ' bad' : '')}><div className="tile-label">Ukuran database (batas gratis 500 MB)</div><div className="tile-value">{data.db_size_mb} MB</div></div>
      </div>

      <PlatformSettings platform={data.platform} onSaved={load} />

      <div className="chips">
        {['semua', 'menunggu', 'aktif', 'nonaktif', 'terkunci'].map((f) => (
          <button key={f} className={filter === f ? 'active' : ''} onClick={() => setFilter(f)}>
            {f === 'semua' ? 'Semua' : f === 'terkunci' ? 'Tidak bisa dipakai' : STATUS_LABEL[f]}
          </button>
        ))}
      </div>

      {list.length === 0 && <p className="muted">Belum ada resto.</p>}
      {list.map((r) => (
        <div key={r.id} className={'card resto-card ' + r.status + (r.blocked ? ' blocked' : '')}>
          <div className="row between wrap gap">
            <div>
              <strong>{r.name}</strong>{' '}
              <span className={'badge ' + (r.blocked ? 'void' : 'paid')}>{STATUS_LABEL[r.status]}</span>
            </div>
            <div className="row gap wrap">
              {r.status === 'menunggu' && (
                <button className="primary" onClick={() => setEdit({ ...r, status: 'aktif', active_until: r.active_until || addDays(data.platform.trial_days) })}>Setujui</button>
              )}
              <button onClick={() => setEdit({ ...r })}>Ubah langganan</button>
              <button className="ghost" onClick={() => setReset(r)}>Reset password</button>
            </div>
          </div>
          <div className="resto-stats">
            <span>Owner: {r.owner_name || '-'} ({r.owner_email || 'belum ada email'})</span>
            {r.phone && <span>HP: <a href={'https://wa.me/' + r.phone.replace(/\D/g, '').replace(/^0/, '62')} target="_blank" rel="noreferrer">{r.phone}</a></span>}
            <span>Daftar: {dt(r.created_at)}</span>
            <span>Berlaku sampai: {r.active_until || 'tanpa batas'}</span>
          </div>
          <div className="resto-stats">
            <span>{r.staff_count} pegawai</span>
            <span>{r.device_count} perangkat</span>
            <span>{r.menu_count} menu</span>
            <span>{r.orders_30d} order lunas (30 hari)</span>
            <span>Aktivitas terakhir: {r.last_activity ? dt(r.last_activity) : '-'}</span>
          </div>
          {r.blocked && <div className="warn small">{r.blocked}</div>}
          {r.admin_note && <div className="muted small">Catatan: {r.admin_note}</div>}
        </div>
      ))}

      {edit && <EditRestaurant r={edit} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); load() }} />}
      {reset && <ResetPassword r={reset} onClose={() => setReset(null)} />}
    </div>
  )
}

function PlatformSettings({ platform, onSaved }) {
  const [mode, setMode] = useState(platform.signup_mode)
  const [days, setDays] = useState(platform.trial_days)
  const [msg, setMsg] = useState('')
  const [err, setErr] = useState('')
  const dirty = mode !== platform.signup_mode || Number(days) !== platform.trial_days
  return (
    <div className="card">
      <h3>Pendaftaran resto baru</h3>
      <p className="muted small">Alamat pendaftaran: <code>{window.location.origin}/daftar</code></p>
      <label className="inline"><input type="radio" checked={mode === 'persetujuan'} onChange={() => setMode('persetujuan')} /> Tunggu persetujuan saya dulu</label>{' '}
      <label className="inline"><input type="radio" checked={mode === 'trial'} onChange={() => setMode('trial')} /> Langsung bisa dipakai (masa coba)</label>
      <label>Lama masa coba / masa awal setelah disetujui (hari)
        <input type="number" min="1" max="365" value={days} onChange={(e) => setDays(e.target.value)} style={{ maxWidth: 120 }} />
      </label>
      <Err>{err}</Err>
      {msg && <div className="ok-box">{msg}</div>}
      {dirty && <button className="primary" onClick={async () => {
        setErr(''); setMsg('')
        try { await rpc('pos_admin_platform_save', { p_signup_mode: mode, p_trial_days: Number(days) }, { auth: 'admin' }); setMsg('Tersimpan'); onSaved() }
        catch (e) { setErr(e.message) }
      }}>Simpan</button>}
    </div>
  )
}

function EditRestaurant({ r, onClose, onSaved }) {
  const [status, setStatus] = useState(r.status)
  const [until, setUntil] = useState(r.active_until || '')
  const [note, setNote] = useState(r.admin_note || '')
  const [err, setErr] = useState('')
  const extend = (months) => {
    const base = until && until > addDays(0) ? new Date(until + 'T00:00:00') : new Date()
    base.setMonth(base.getMonth() + months)
    setUntil(base.toLocaleDateString('en-CA'))
    setStatus('aktif')
  }
  return (
    <Modal title={'Langganan: ' + r.name} onClose={onClose}>
      <label>Status
        <select value={status} onChange={(e) => setStatus(e.target.value)}>
          <option value="menunggu">Menunggu persetujuan</option>
          <option value="aktif">Aktif</option>
          <option value="nonaktif">Nonaktif (dikunci)</option>
        </select>
      </label>
      <label>Berlaku sampai (kosongkan = tanpa batas)
        <input type="date" value={until} onChange={(e) => setUntil(e.target.value)} />
      </label>
      <div className="row gap wrap">
        <button onClick={() => extend(1)}>+1 bulan</button>
        <button onClick={() => extend(3)}>+3 bulan</button>
        <button onClick={() => extend(12)}>+1 tahun</button>
        <button className="ghost" onClick={() => setUntil('')}>Tanpa batas</button>
      </div>
      <label>Catatan (misalnya: bayar Rp150.000 tgl 11/12 via transfer)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} />
      </label>
      <p className="muted small">Setelah tanggal berlaku lewat, resto otomatis tidak bisa dipakai sampai diperpanjang. Datanya tetap tersimpan.</p>
      <Err>{err}</Err>
      <button className="primary full" onClick={async () => {
        setErr('')
        try {
          await rpc('pos_admin_restaurant_save', { p_id: r.id, p_status: status, p_active_until: until || null, p_note: note }, { auth: 'admin' })
          onSaved()
        } catch (e) { setErr(e.message) }
      }}>Simpan</button>
    </Modal>
  )
}

function ResetPassword({ r, onClose }) {
  const [pw, setPw] = useState('')
  const [err, setErr] = useState('')
  const [ok, setOk] = useState(false)
  return (
    <Modal title={'Reset password owner: ' + r.name} onClose={onClose}>
      {ok ? (
        <>
          <div className="ok-box">Password baru untuk {r.owner_email} sudah aktif. Kirimkan ke owner, lalu minta owner menggantinya di menu Pengaturan.</div>
          <button className="full" onClick={onClose}>Tutup</button>
        </>
      ) : (
        <>
          <p className="muted small">Untuk owner yang lupa password email ({r.owner_email || 'belum ada email'}). PIN pegawai tidak berubah.</p>
          <label>Password baru (minimal 8 karakter)<input value={pw} onChange={(e) => setPw(e.target.value)} /></label>
          <Err>{err}</Err>
          <button className="primary full" onClick={async () => {
            setErr('')
            try { await rpc('pos_admin_reset_password', { p_restaurant_id: r.id, p_new_password: pw }, { auth: 'admin' }); setOk(true) }
            catch (e) { setErr(e.message) }
          }}>Reset</button>
        </>
      )}
    </Modal>
  )
}
