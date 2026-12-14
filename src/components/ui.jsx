import React, { useEffect, useRef, useState, useCallback } from 'react'

export function Modal({ title, onClose, children, wide }) {
  return (
    <div className="modal-bg" onClick={onClose}>
      <div className={'modal' + (wide ? ' wide' : '')} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h3>{title}</h3>
          <button className="ghost" onClick={onClose} aria-label="Tutup">✕</button>
        </div>
        {children}
      </div>
    </div>
  )
}

export function PinPad({ value, onChange, onSubmit, max = 6 }) {
  const press = (k) => {
    if (k === 'del') onChange(value.slice(0, -1))
    else if (k === 'ok') onSubmit && onSubmit()
    else if (value.length < max) onChange(value + k)
  }
  // Ketik PIN pakai keyboard (laptop/PC): angka, Backspace, Enter.
  // Tidak memunculkan keyboard HP karena tidak memakai kolom input.
  const pressRef = useRef(press)
  pressRef.current = press
  useEffect(() => {
    const onKey = (e) => {
      if (e.ctrlKey || e.metaKey || e.altKey) return
      const t = e.target
      if (t && (t.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(t.tagName))) return
      let k = null
      if (/^[0-9]$/.test(e.key)) k = e.key
      else if (/^Numpad[0-9]$/.test(e.code)) k = e.code.slice(-1)
      else if (e.key === 'Backspace' || e.key === 'Delete') k = 'del'
      else if (e.key === 'Enter') k = 'ok'
      if (!k) return
      e.preventDefault()
      pressRef.current(k)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [])
  return (
    <div>
      <div className="pin-dots">{Array.from({ length: max }).map((_, i) => <span key={i} className={i < value.length ? 'on' : ''} />)}</div>
      <div className="pinpad">
        {['1', '2', '3', '4', '5', '6', '7', '8', '9', 'del', '0', 'ok'].map((k) => (
          <button key={k} type="button" className={k === 'ok' ? 'primary' : ''} onClick={() => press(k)}>
            {k === 'del' ? '⌫' : k === 'ok' ? 'OK' : k}
          </button>
        ))}
      </div>
      <p className="muted small pin-kbd-hint">Bisa juga ketik PIN pakai keyboard, lalu tekan Enter.</p>
    </div>
  )
}

// Dialog persetujuan owner: alasan + PIN owner.
export function OwnerApproval({ title, needReason = true, extra, onSubmit, onClose }) {
  const [reason, setReason] = useState('')
  const [pin, setPin] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async () => {
    if (needReason && !reason.trim()) return setErr('Alasan wajib diisi')
    if (pin.length < 4) return setErr('Masukkan PIN owner')
    setBusy(true); setErr('')
    try { await onSubmit({ reason: reason.trim(), pin }); onClose() }
    catch (e) { setErr(e.message); setPin('') }
    finally { setBusy(false) }
  }
  return (
    <Modal title={title} onClose={onClose}>
      {extra}
      {needReason && (
        <label>Alasan
          <input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Wajib diisi" autoFocus
            onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); e.currentTarget.blur() } }} />
        </label>
      )}
      <p className="muted small">Butuh persetujuan owner. Owner memasukkan PIN-nya sendiri.</p>
      <PinPad value={pin} onChange={setPin} onSubmit={submit} />
      {err && <div className="error">{err}</div>}
      {busy && <div className="muted">Memproses...</div>}
    </Modal>
  )
}

export function useLoad(fn, deps = []) {
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [loading, setLoading] = useState(true)
  const reload = useCallback(async () => {
    setLoading(true)
    try { setData(await fn()); setError('') } catch (e) { setError(e.message) } finally { setLoading(false) }
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps)
  useEffect(() => { reload() }, [reload])
  return { data, error, loading, reload, setData }
}

export function MoneyInput({ value, onChange, ...rest }) {
  const shown = value === '' || value == null ? '' : Number(value).toLocaleString('id-ID')
  return (
    <input inputMode="numeric" value={shown} {...rest}
      onChange={(e) => { const d = e.target.value.replace(/\D/g, ''); onChange(d === '' ? '' : Number(d)) }} />
  )
}

export function DateRange({ from, to, setFrom, setTo }) {
  return (
    <div className="row gap wrap">
      <label className="inline">Dari <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
      <label className="inline">Sampai <input type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>
    </div>
  )
}

export function Err({ children }) { return children ? <div className="error">{children}</div> : null }

// Kotak teks dengan tombol × untuk mengosongkan isi.
export function ClearInput({ value, onChange, className = '', ...rest }) {
  return (
    <div className={'clear-input ' + className}>
      <input {...rest} value={value} onChange={(e) => onChange(e.target.value)} />
      {value ? <button type="button" className="clear-x" aria-label="Hapus isi" onClick={() => onChange('')}>×</button> : null}
    </div>
  )
}
