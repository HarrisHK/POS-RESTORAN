// Cetak struk dan tiket dapur lewat dialog cetak browser.
// Ukuran kertas thermal (58 atau 80 mm) disimpan per perangkat.
import { rp, dt, METHOD_LABEL } from './format.js'

export function getPaper() { return localStorage.getItem('pos_paper') || '58' }
export function setPaper(v) { localStorage.setItem('pos_paper', v) }
export function getAutoKitchen() { return localStorage.getItem('pos_auto_kitchen') !== '0' }
export function setAutoKitchen(v) { localStorage.setItem('pos_auto_kitchen', v ? '1' : '0') }

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]))

function printHtml(body) {
  const w = getPaper() === '80' ? '72mm' : '48mm'
  const html = `<!doctype html><html><head><meta charset="utf-8"><style>
    @page { size: ${getPaper()}mm auto; margin: 0; }
    * { box-sizing: border-box; }
    body { margin: 0; padding: 2mm; width: ${w}; font: 12px/1.35 'Courier New', monospace; color: #000; }
    .c { text-align: center; } .b { font-weight: bold; } .big { font-size: 16px; } .huge { font-size: 22px; } .sm { font-size: 10px; }
    .row { display: flex; justify-content: space-between; gap: 4px; }
    .row span:last-child { white-space: nowrap; }
    hr { border: 0; border-top: 1px dashed #000; margin: 4px 0; }
    .note { padding-left: 8px; font-style: italic; }
    .rev { background: #000; color: #fff; padding: 2px 0; }
  </style></head><body>${body}</body></html>`
  const iframe = document.createElement('iframe')
  iframe.style.cssText = 'position:fixed;right:0;bottom:0;width:0;height:0;border:0'
  document.body.appendChild(iframe)
  const doc = iframe.contentWindow.document
  doc.open(); doc.write(html); doc.close()
  setTimeout(() => {
    iframe.contentWindow.focus()
    iframe.contentWindow.print()
    setTimeout(() => iframe.remove(), 60000)
  }, 250)
}

export function printKitchenTicket(t) {
  if (!t || !t.items || t.items.length === 0) return false
  const items = t.items.map((i) => `
    <div class="big b">${i.qty} x ${esc(i.name)}</div>
    ${i.note ? `<div class="note big">* ${esc(i.note)}</div>` : ''}`).join('')
  printHtml(`
    ${t.reprint ? '<div class="c b rev">CETAK ULANG</div>' : ''}
    <div class="c b">TIKET DAPUR</div>
    <div class="c huge b">#${t.order_no}${t.ticket_no ? '-' + t.ticket_no : ''}</div>
    ${t.label ? `<div class="c big b">${esc(t.label)}</div>` : ''}
    <div class="c">${dt(t.printed_at)} · ${esc(t.by)}</div>
    ${t.ticket_no > 1 ? '<div class="c b">TAMBAHAN</div>' : ''}
    <hr>${items}<hr>
    ${t.previous && t.previous.length ? `
      <div class="b">Sudah dipesan sebelumnya:</div>
      ${t.previous.map((i) => `<div>${i.qty} x ${esc(i.name)}${i.note ? ` (${esc(i.note)})` : ''}</div>`).join('')}
      <hr>
      <div class="b">Total meja ini: ${t.previous.reduce((n, i) => n + i.qty, 0) + t.items.reduce((n, i) => n + i.qty, 0)} porsi</div>
      <hr>` : ''}`)
  return true
}

export function printReceipt(r) {
  const s = r.settings || {}
  const items = r.items.filter((i) => i.status === 'active').map((i) => `
    <div>${esc(i.name)}</div>
    <div class="row"><span>&nbsp;${i.qty} x ${rp(i.price).replace(/^Rp\s/, '')}</span><span>${rp(i.qty * i.price).replace(/^Rp\s/, '')}</span></div>`).join('')
  const unpaid = r.status === 'open'
  const voided = r.status === 'void'
  printHtml(`
    ${r.print_no > 1 ? `<div class="c b rev">CETAK ULANG KE-${r.print_no}</div>` : ''}
    ${voided ? '<div class="c b rev">DIBATALKAN</div>' : ''}
    <div class="c b big">${esc(s.name)}</div>
    ${s.address ? `<div class="c sm">${esc(s.address)}</div>` : ''}
    ${s.phone ? `<div class="c sm">${esc(s.phone)}</div>` : ''}
    <hr>
    <div class="row"><span>No. ${r.no}</span><span>${dt(r.paid_at || r.created_at)}</span></div>
    ${r.label ? `<div>${esc(r.label)}</div>` : ''}
    <div>Kasir: ${esc(r.paid_by || r.created_by)}</div>
    <hr>${items}<hr>
    <div class="row"><span>Subtotal</span><span>${rp(r.subtotal)}</span></div>
    ${r.discount > 0 ? `<div class="row"><span>Diskon</span><span>-${rp(r.discount)}</span></div>` : ''}
    <div class="row b big"><span>TOTAL</span><span>${rp(r.total)}</span></div>
    ${unpaid ? '<div class="c b">BELUM DIBAYAR</div>' : ''}
    ${r.payment_method ? `<div class="row"><span>${METHOD_LABEL[r.payment_method]}</span><span>${rp(r.amount_received)}</span></div>` : ''}
    ${r.payment_method === 'tunai' ? `<div class="row"><span>Kembali</span><span>${rp(r.amount_received - r.total)}</span></div>` : ''}
    <hr>
    ${s.receipt_footer ? `<div class="c sm">${esc(s.receipt_footer)}</div>` : ''}
    <div class="c sm">Minta struk setiap transaksi</div>
    <br>`)
}
