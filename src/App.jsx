import React, { useEffect, useState, useCallback, useRef } from 'react'
import { configured, rpc, getToken, setToken, getDevice, setSessionExpiredHandler, setDeviceInvalidHandler } from './api.js'
import { setTimezone } from './format.js'
import Login from './pages/Login.jsx'
import Aktivasi from './pages/Aktivasi.jsx'
import Kasir from './pages/Kasir.jsx'
import Shift from './pages/Shift.jsx'
import Belanja from './pages/Belanja.jsx'
import Stok from './pages/Stok.jsx'
import Dapur from './pages/Dapur.jsx'
import Dashboard from './pages/Dashboard.jsx'
import Laporan from './pages/Laporan.jsx'
import Menu from './pages/Menu.jsx'
import Bahan from './pages/Bahan.jsx'
import Pegawai from './pages/Pegawai.jsx'
import Pengaturan from './pages/Pengaturan.jsx'

const IDLE_MINUTES = 5

const TABS = [
  { id: 'kasir', label: 'Order', comp: Kasir },
  { id: 'dapur', label: 'Dapur', comp: Dapur },
  { id: 'shift', label: 'Shift & Kas', comp: Shift },
  { id: 'belanja', label: 'Belanja', comp: Belanja },
  { id: 'stok', label: 'Stok', comp: Stok },
  { id: 'dashboard', label: 'Dashboard', comp: Dashboard, owner: true },
  { id: 'laporan', label: 'Laporan', comp: Laporan, owner: true },
  { id: 'menu', label: 'Menu', comp: Menu, owner: true },
  { id: 'bahan', label: 'Bahan', comp: Bahan, owner: true },
  { id: 'pegawai', label: 'Pegawai', comp: Pegawai, owner: true },
  { id: 'pengaturan', label: 'Pengaturan', comp: Pengaturan },
]

export default function App() {
  const [me, setMe] = useState(null)
  const [checking, setChecking] = useState(true)
  const [tab, setTab] = useState('kasir')
  const [hasDevice, setHasDevice] = useState(Boolean(getDevice()))
  const [notice, setNotice] = useState('')
  const idleTimer = useRef(null)

  const refreshMe = useCallback(async () => {
    if (!getToken() || !getDevice()) { setMe(null); setChecking(false); return }
    try {
      const m = await rpc('pos_me')
      setTimezone(m.settings?.timezone)
      setMe(m)
    } catch (e) { setMe(null); setNotice(e.message) } finally { setChecking(false) }
  }, [])

  const logout = useCallback(async () => {
    try { await rpc('pos_logout') } catch { /* sesi mungkin sudah habis */ }
    setToken(null); setMe(null); setTab('kasir')
  }, [])

  useEffect(() => {
    setSessionExpiredHandler(() => setMe(null))
    setDeviceInvalidHandler(() => { setMe(null); setHasDevice(false) })
    refreshMe()
  }, [refreshMe])

  // Logout otomatis jika tidak ada aktivitas, supaya pegawai lain tidak memakai akun orang lain.
  useEffect(() => {
    if (!me) return
    const reset = () => {
      clearTimeout(idleTimer.current)
      idleTimer.current = setTimeout(logout, IDLE_MINUTES * 60000)
    }
    const evs = ['pointerdown', 'keydown']
    evs.forEach((e) => window.addEventListener(e, reset))
    reset()
    return () => { evs.forEach((e) => window.removeEventListener(e, reset)); clearTimeout(idleTimer.current) }
  }, [me, logout])

  if (!configured) {
    return (
      <div className="center-page"><div className="card">
        <h2>Belum dikonfigurasi</h2>
        <p>Isi <code>VITE_SUPABASE_URL</code> dan <code>VITE_SUPABASE_ANON_KEY</code> (lihat README).</p>
      </div></div>
    )
  }
  if (checking) return <div className="center-page muted">Memuat...</div>
  if (!hasDevice) {
    const startMode = window.location.pathname.startsWith('/daftar') ? 'daftar' : 'aktifkan'
    return <Aktivasi startMode={startMode} onActivated={() => { setHasDevice(true); setNotice(''); if (window.location.pathname !== '/') window.history.replaceState(null, '', '/') }} />
  }
  if (!me) {
    return <Login notice={notice} onForgetDevice={() => { setToken(null); setHasDevice(false) }}
      onLogin={(token) => { setToken(token); setNotice(''); setChecking(true); refreshMe() }} />
  }

  const isOwner = me.staff.role === 'owner'
  const tabs = TABS.filter((t) => !t.owner || isOwner)
  const Active = (tabs.find((t) => t.id === tab) || tabs[0]).comp

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">{me.settings?.name || 'POS'}</div>
        <nav className="tabs">
          {tabs.map((t) => (
            <button key={t.id} className={t.id === tab ? 'active' : ''} onClick={() => setTab(t.id)}>{t.label}</button>
          ))}
        </nav>
        <div className="who">
          <span className={'shift-pill ' + (me.shift ? 'open' : 'closed')}>{me.shift ? 'Shift buka' : 'Shift tutup'}</span>
          <span>{me.staff.name}{isOwner ? ' (owner)' : ''}</span>
          <button className="ghost" onClick={logout}>Keluar</button>
        </div>
      </header>
      {isOwner && me.settings?.days_left != null && me.settings.days_left <= 7 && (
        <div className="warn-box banner">Masa langganan berakhir {me.settings.days_left <= 0 ? 'hari ini' : `dalam ${me.settings.days_left} hari`} ({me.settings.active_until}). Hubungi admin aplikasi untuk memperpanjang.</div>
      )}
      <main className="content">
        <Active me={me} refreshMe={refreshMe} goTo={setTab} />
      </main>
    </div>
  )
}
