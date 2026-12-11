// Semua akses data lewat fungsi RPC Supabase (public.pos_*).
const URL = import.meta.env.VITE_SUPABASE_URL
const KEY = import.meta.env.VITE_SUPABASE_ANON_KEY
const TOKEN_KEY = 'pos_token'

export const configured = Boolean(URL && KEY)

let onSessionExpired = () => {}
export function setSessionExpiredHandler(fn) { onSessionExpired = fn }

export function getToken() { return localStorage.getItem(TOKEN_KEY) }
export function setToken(t) { t ? localStorage.setItem(TOKEN_KEY, t) : localStorage.removeItem(TOKEN_KEY) }

export async function rpc(fn, params = {}, { auth = true } = {}) {
  const body = auth ? { p_token: getToken(), ...params } : params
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
    throw new Error(msg)
  }
  if (data && data.ok === false) throw new Error(data.error)
  return data
}
