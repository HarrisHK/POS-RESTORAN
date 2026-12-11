import React, { useEffect, useState } from 'react'
import { rpc, setDevice } from '../api.js'
import { PinPad, Err } from '../components/ui.jsx'

export default function Login({ onLogin, onForgetDevice, notice }) {
  const [list, setList] = useState(null)
  const [err, setErr] = useState('')
  const [sel, setSel] = useState(null)
  const [pin, setPin] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    rpc('pos_staff_list', {}, { auth: 'device' }).then(setList).catch((e) => setErr(e.message))
  }, [])

  const submit = async () => {
    if (pin.length < 4 || busy) return
    setBusy(true); setErr('')
    try {
      const r = await rpc('pos_login', { p_staff_id: sel.id, p_pin: pin }, { auth: 'device' })
      onLogin(r.token)
    } catch (e) { setErr(e.message); setPin('') } finally { setBusy(false) }
  }

  const forget = () => {
    if (!window.confirm('Lepas perangkat ini dari restoran? Untuk memakainya lagi, owner perlu login dengan email dan password.')) return
    setDevice(null)
    onForgetDevice()
  }

  return (
    <div className="center-page">
      <div className="card login">
        <h2>{list?.restaurant || 'POS Restoran'}</h2>
        {notice && <div className="warn-box">{notice}</div>}
        {list?.blocked && <div className="warn-box">{list.blocked}</div>}
        {!sel ? (
          <>
            <p className="muted">Pilih nama Anda</p>
            <div className="staff-grid">
              {list?.staff.map((s) => (
                <button key={s.id} onClick={() => { setSel(s); setPin(''); setErr('') }}>
                  <strong>{s.name}</strong><span className="muted small">{s.role}</span>
                </button>
              ))}
            </div>
          </>
        ) : (
          <>
            <p>Halo <strong>{sel.name}</strong>, masukkan PIN</p>
            <PinPad value={pin} onChange={setPin} onSubmit={submit} />
            <button className="ghost full" onClick={() => setSel(null)}>← Ganti nama</button>
          </>
        )}
        <Err>{err}</Err>
        <p className="muted small center">{list?.device ? `Perangkat: ${list.device} · ` : ''}<button className="link" onClick={forget}>Lepas perangkat</button></p>
      </div>
    </div>
  )
}
