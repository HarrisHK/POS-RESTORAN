// Zona waktu resto yang sedang login (WIB/WITA/WIT), diatur dari data pos_me.
export let TZ = 'Asia/Jakarta'
export function setTimezone(tz) { if (tz) TZ = tz }

export function rp(n) {
  return 'Rp\u00a0' + Math.round(Number(n) || 0).toLocaleString('id-ID')
}
export function num(n) {
  return (Number(n) || 0).toLocaleString('id-ID', { maximumFractionDigits: 3 })
}
export function dt(s) {
  if (!s) return '-'
  // Spasi tidak terputus supaya tanggal tidak turun baris di layar sempit.
  return new Date(s).toLocaleString('id-ID', { timeZone: TZ, day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' }).replace(/ /g, '\u00a0')
}
export function time(s) {
  if (!s) return '-'
  return new Date(s).toLocaleTimeString('id-ID', { timeZone: TZ, hour: '2-digit', minute: '2-digit' })
}
export function today() {
  return new Date().toLocaleDateString('en-CA', { timeZone: TZ })
}
export function daysAgo(n) {
  const d = new Date(Date.now() - n * 86400000)
  return d.toLocaleDateString('en-CA', { timeZone: TZ })
}
export const METHOD_LABEL = { tunai: 'Tunai', qris: 'QRIS', transfer: 'Transfer', debit: 'Debit' }
