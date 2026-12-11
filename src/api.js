// Semua akses data lewat fungsi RPC Supabase (public.pos_*).
const URL = import.meta.env.VITE_SUPABASE_URL
const KEY = import.meta.env.VITE_SUPABASE_ANON_KEY
const TOKEN_KEY = 'pos_token'        // sesi pegawai (PIN)
const DEVICE_KEY = 'pos_device'      // token perangkat (diaktifkan owner sekali)
const ADMIN_KEY = 'pos_admin_token'  // sesi panel admin aplikasi

export const configured = Boolean(URL && KEY)

let onSessionExpired = () => {}
let onDeviceInvalid = () => {}
let onAdminExpired = () => {}
export function setSessionExpiredHandler(fn) { onSessionExpired = fn }
export function setDeviceInvalidHandler(fn) { onDeviceInvalid = fn }
export function setAdminExpiredHandler(fn) { onAdminExpired = fn }

function store(key, v) { v ? localStorage.setItem(key, v) : localStorage.removeItem(key) }
export function getToken() { return localStorage.getItem(TOKEN_KEY) }
export function setToken(t) { store(TOKEN_KEY, t) }
export function getDevice() { return localStorage.getItem(DEVICE_KEY) }
export function setDevice(t) { store(DEVICE_KEY, t) }
export function getAdminToken() { return localStorage.getItem(ADMIN_KEY) }
export function setAdminToken(t) { store(ADMIN_KEY, t) }

// auth: 'staff' (default, kirim token sesi pegawai), 'device' (kirim token perangkat),
// 'admin' (kirim token admin), atau false (tanpa token).
export async function rpc(fn, params = {}, { auth = 'staff' } = {}) {
  let body = params
  if (auth === true || auth === 'staff') body = { p_token: getToken(), ...params }
  else if (auth === 'device') body = { p_device: getDevice(), ...params }
  else if (auth === 'admin') body = { p_token: getAdminToken(), ...params }
  const headers = { 'Content-Type': 'application/json', apikey: KEY }
  // Kunci publishable (sb_publishable_...) cukup di header apikey dan tidak boleh dikirim sebagai Authorization.
  // Kunci anon lama (JWT, diawali eyJ) juga dikirim sebagai Authorization.
  if (KEY && KEY.startsWith('eyJ')) headers.Authorization = `Bearer ${KEY}`
  let res
  try {
    res = await fetch(`${URL}/rest/v1/rpc/${fn}`, { method: 'POST', headers, body: JSON.stringify(body) })
  } catch {
    throw new Error('Tidak bisa terhubung ke server. Periksa koneksi internet.')
  }
  const text = await res.text()
  const data = text ? JSON.parse(text) : null
  if (!res.ok) {
    const msg = (data && (data.message || data.hint)) || `Error ${res.status}`
    if (msg.startsWith('SESI_HABIS')) {
      setToken(null)
      onSessionExpired()
      throw new Error('Sesi login habis, silakan login ulang')
    }
    if (msg.startsWith('RESTO_NONAKTIF:')) {
      setToken(null)
      onSessionExpired()
      throw new Error(msg.slice('RESTO_NONAKTIF:'.length).trim())
    }
    if (msg.startsWith('PERANGKAT_TIDAK_DIKENAL')) {
      setDevice(null); setToken(null)
      onDeviceInvalid()
      throw new Error('Perangkat ini belum diaktifkan atau sudah dicabut owner. Aktifkan lagi dengan email dan password owner.')
    }
    if (msg.startsWith('ADMIN_SESI_HABIS')) {
      setAdminToken(null)
      onAdminExpired()
      throw new Error('Sesi admin habis, silakan login ulang')
    }
    throw new Error(msg)
  }
  if (data && data.ok === false) throw new Error(data.error)
  return data
}

// Nama perangkat bawaan, misalnya "Android" atau "Windows".
export function guessDeviceName() {
  const ua = navigator.userAgent
  if (/iPad/.test(ua)) return 'iPad'
  if (/iPhone/.test(ua)) return 'iPhone'
  if (/Android/.test(ua)) return /Mobile/.test(ua) ? 'HP Android' : 'Tablet Android'
  if (/Windows/.test(ua)) return 'Laptop/PC Windows'
  if (/Mac/.test(ua)) return 'Mac'
  return 'Perangkat'
}
