import React, { Fragment, useEffect, useMemo, useRef, useState } from 'react'
import { rpc } from '../api.js'
import { rp, time, METHOD_LABEL } from '../format.js'
import { Modal, OwnerApproval, useLoad, MoneyInput, Err } from '../components/ui.jsx'
import { printKitchenTicket, printReceipt, getAutoKitchen } from '../print.js'

async function sendToKitchen(orderId) {
  const t = await rpc('pos_kitchen_ticket', { p_order_id: orderId })
  if (getAutoKitchen() && t.ticket_no > 1) {
    // Tiket tambahan: sertakan juga ringkasan pesanan sebelumnya di meja yang sama.
    try {
      const o = await rpc('pos_order_get', { p_order_id: orderId })
      t.previous = o.items.filter((i) => i.status === 'active' && i.ticket_no != null && i.ticket_no < t.ticket_no)
    } catch { /* tetap cetak item baru */ }
  }
  if (getAutoKitchen()) printKitchenTicket(t)
  return t
}

export default function Kasir({ me, goTo }) {
  const menu = useLoad(() => rpc('pos_menu_list'), [])
  const orders = useLoad(() => rpc('pos_order_list'), [])
  const [selId, setSelId] = useState(null)   // order terpilih
  const [mode, setMode] = useState(null)     // 'new' | 'add' | null
  const [err, setErr] = useState('')
  const mainRef = useRef(null)
  // Di HP daftar order ada di atas: gulir ke detail/keranjang saat order dipilih.
  const narrow = useNarrow(900)
  useEffect(() => {
    if (!narrow) return
    if (mode && mainRef.current) mainRef.current.scrollIntoView({ behavior: 'smooth', block: 'start' })
    else if (selId) document.querySelector('.order-row.active')?.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }, [selId, mode, narrow])

  if (!me.shift) {
    return (
      <div className="card">
        <h3>Shift kasir belum dibuka</h3>
        <p>Buka shift dan hitung modal awal laci sebelum menerima order.</p>
        <button className="primary" onClick={() => goTo('shift')}>Buka shift</button>
      </div>
    )
  }

  const list = orders.data || []
  const sel = list.find((o) => o.id === selId)
  const open = list.filter((o) => o.status === 'open')
  const done = list.filter((o) => o.status !== 'open')

  const afterChange = async (o) => {
    await orders.reload()
    if (o) setSelId(o.id)
  }

  // Di HP detail order dibuka langsung di bawah order yang diketuk (ketuk lagi untuk menutup).
  const row = (o) => {
    const active = o.id === selId
    return (
      <Fragment key={o.id}>
        <OrderRow o={o} active={active} onClick={() => { setSelId(narrow && active && !mode ? null : o.id); setMode(null) }} />
        {narrow && active && !mode && (
          <div className="order-inline"><OrderDetail o={o} me={me} onAdd={() => setMode('add')} onChanged={afterChange} /></div>
        )}
      </Fragment>
    )
  }

  return (
    <div className={'kasir' + (mode ? ' in-cart' : '')}>
      <aside className="order-list">
        <button className="primary full" onClick={() => { setSelId(null); setMode('new') }}>+ Order baru</button>
        <h4>Belum bayar ({open.length})</h4>
        {open.map(row)}
        <h4>Hari ini</h4>
        {done.map(row)}
        <Err>{orders.error}</Err>
      </aside>
      <section className="order-main" ref={mainRef}>
        <Err>{err || menu.error}</Err>
        {mode && (
          <Cart
            menu={menu.data || []}
            title={mode === 'new' ? 'Order baru' : `Tambah item ke #${sel?.no}`}
            withLabel={mode === 'new'}
            onCancel={() => setMode(null)}
            onSubmit={async (label, items, send) => {
              setErr('')
              try {
                const o = mode === 'new'
                  ? await rpc('pos_order_create', { p_label: label, p_items: items })
                  : await rpc('pos_order_add_items', { p_order_id: sel.id, p_items: items })
                if (send) await sendToKitchen(o.id)
                setMode(null)
                await afterChange(o)
              } catch (e) { setErr(e.message) }
            }}
          />
        )}
        {!mode && !narrow && sel && <OrderDetail o={sel} me={me} onAdd={() => setMode('add')} onChanged={afterChange} />}
        {!mode && !narrow && !sel && <div className="card muted">Pilih order di kiri atau buat order baru.</div>}
      </section>
    </div>
  )
}

function OrderRow({ o, active, onClick }) {
  return (
    <button className={'order-row ' + o.status + (active ? ' active' : '')} onClick={onClick}>
      <span><strong>#{o.no}</strong> {o.label}</span>
      <span className="small">{o.status === 'void' ? 'BATAL' : rp(o.total)} · {time(o.created_at)}{o.status === 'open' && o.pending > 0 ? ' · DRAF' : ''}</span>
    </button>
  )
}

function Cart({ menu, title, withLabel, onSubmit, onCancel }) {
  const [label, setLabel] = useState('')
  const [cart, setCart] = useState([]) // {menu_item_id, name, price, qty, note}
  const [cat, setCat] = useState('Semua')
  const [busy, setBusy] = useState(false)
  const [q, setQ] = useState('')
  const cartRef = useRef(null)
  const cats = useMemo(() => ['Semua', ...new Set(menu.map((m) => m.category))], [menu])
  const shown = menu.filter((m) => (cat === 'Semua' || m.category === cat) && (!q || m.name.toLowerCase().includes(q.toLowerCase())))
  const count = cart.reduce((s, x) => s + x.qty, 0)
  const add = (m) => setCart((c) => {
    const i = c.findIndex((x) => x.menu_item_id === m.id && !x.note)
    if (i >= 0) return c.map((x, j) => (j === i ? { ...x, qty: x.qty + 1 } : x))
    return [...c, { menu_item_id: m.id, name: m.name, price: m.price, qty: 1, note: '' }]
  })
  const upd = (i, patch) => setCart((c) => c.map((x, j) => (j === i ? { ...x, ...patch } : x)).filter((x) => x.qty > 0))
  const total = cart.reduce((s, x) => s + x.price * x.qty, 0)
  const submit = async (send) => {
    setBusy(true)
    await onSubmit(label, cart.map(({ menu_item_id, qty, note }) => ({ menu_item_id, qty, note })), send)
    setBusy(false)
  }

  return (
    <div className="cart-wrap">
      <div className="menu-pane">
        <input type="search" placeholder="Cari menu..." value={q} onChange={(e) => setQ(e.target.value)} />
        <div className="chips">{cats.map((c) => <button key={c} className={c === cat ? 'active' : ''} onClick={() => setCat(c)}>{c}</button>)}</div>
        <div className="menu-grid">
          {shown.map((m) => (
            <button key={m.id} onClick={() => add(m)}><strong>{m.name}</strong><span>{rp(m.price)}</span></button>
          ))}
          {menu.length === 0 && <p className="muted">Belum ada menu. Owner bisa menambah di tab Menu.</p>}
        </div>
      </div>
      {count > 0 && (
        <button className="primary cart-sticky" onClick={() => cartRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' })}>
          {count} item · {rp(total)} · Lihat pesanan ↓
        </button>
      )}
      <div className="cart card" ref={cartRef}>
        <h3>{title}</h3>
        {withLabel && <input placeholder="Meja / nama pelanggan / bungkus" value={label} onChange={(e) => setLabel(e.target.value)} />}
        {cart.map((x, i) => (
          <div key={i} className="cart-item">
            <div className="row between"><strong>{x.name}</strong><span>{rp(x.price * x.qty)}</span></div>
            <div className="row gap">
              <button onClick={() => upd(i, { qty: x.qty - 1 })}>−</button>
              <span className="qty">{x.qty}</span>
              <button onClick={() => upd(i, { qty: x.qty + 1 })}>+</button>
              <input className="grow" placeholder="Catatan (pedas, tanpa es...)" value={x.note} onChange={(e) => upd(i, { note: e.target.value })} />
            </div>
          </div>
        ))}
        {cart.length === 0 && <p className="muted">Ketuk menu untuk menambah.</p>}
        <div className="row between total"><span>Total</span><strong>{rp(total)}</strong></div>
        <p className="muted small">Simpan sebagai draf kalau pelanggan masih mungkin mengubah pesanan. Dapur baru menerima pesanan setelah dikonfirmasi.</p>
        <div className="row gap wrap">
          <button onClick={onCancel}>Batal</button>
          <button className="grow" disabled={!cart.length || busy} onClick={() => submit(false)}>Simpan draf</button>
          <button className="primary grow" disabled={!cart.length || busy} onClick={() => submit(true)}>
            {busy ? 'Memproses...' : 'Konfirmasi & kirim ke dapur'}
          </button>
        </div>
      </div>
    </div>
  )
}

function OrderDetail({ o, me, onAdd, onChanged }) {
  const [dialog, setDialog] = useState(null)
  const [err, setErr] = useState('')
  const act = async (fn) => { setErr(''); try { await fn() } catch (e) { setErr(e.message) } }
  const isOpen = o.status === 'open'
  const isDraft = isOpen && o.items.every((i) => i.ticket_no == null)
  const updDraft = (i, qty, note) => act(async () => {
    const r = await rpc('pos_order_item_update', { p_item_id: i.id, p_qty: qty, p_note: note ?? i.note })
    await onChanged(r)
  })

  return (
    <div className="card">
      <div className="row between">
        <h3>#{o.no} {o.label}</h3>
        <span className={'badge ' + o.status}>{o.status === 'open' ? 'Belum bayar' : o.status === 'paid' ? 'Lunas' : 'Dibatalkan'}</span>
      </div>
      <p className="muted small">Dibuat {time(o.created_at)} oleh {o.created_by}{o.paid_at ? ` · dibayar ${time(o.paid_at)} (${METHOD_LABEL[o.payment_method]}) oleh ${o.paid_by}` : ''}</p>
      <table className="tbl order-items">
        <tbody>
          {o.items.map((i) => (
            <tr key={i.id} className={i.status === 'void' ? 'void' : ''}>
              <td className="nowrap">
                {isOpen && i.status === 'active' && i.ticket_no == null ? (
                  <span className="row gap">
                    <button className="small" onClick={() => updDraft(i, i.qty - 1)}>−</button>
                    <span>{i.qty}</span>
                    <button className="small" onClick={() => updDraft(i, i.qty + 1)}>+</button>
                  </span>
                ) : `${i.qty}×`}
              </td>
              <td>
                {i.name}
                {isOpen && i.status === 'active' && i.ticket_no == null && <span className="badge open"> draf</span>}
                {i.note && <div className="small muted">{i.note}</div>}
                {i.status === 'void' && <div className="small">Batal: {i.void_reason}</div>}
              </td>
              <td className="r">{rp(i.qty * i.price)}</td>
              <td className="r nowrap">
                {isOpen && i.status === 'active' && i.ticket_no == null && (
                  <>
                    <button className="ghost small" onClick={() => { const n = window.prompt('Catatan untuk ' + i.name, i.note || ''); if (n !== null) updDraft(i, i.qty, n) }}>Catatan</button>
                    <button className="ghost small" onClick={() => updDraft(i, 0)}>Hapus</button>
                  </>
                )}
                {isOpen && i.status === 'active' && i.ticket_no != null && <button className="ghost small" onClick={() => setDialog({ type: 'voidItem', item: i })}>Batal</button>}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="row between"><span>Subtotal</span><span>{rp(o.subtotal)}</span></div>
      {o.discount > 0 && <div className="row between"><span>Diskon ({o.discount_reason})</span><span>-{rp(o.discount)}</span></div>}
      <div className="row between total"><span>Total</span><strong>{rp(o.total)}</strong></div>
      {o.status === 'void' && <p className="error">Dibatalkan: {o.void_reason}</p>}
      <Err>{err}</Err>
      {isOpen && o.pending > 0 && (
        <div className="warn-box">
          {o.pending} item belum dikirim ke dapur. Pastikan pesanan pelanggan sudah lengkap, lalu konfirmasi.
          <button className="primary full big" onClick={() => act(async () => { await sendToKitchen(o.id); await onChanged(o) })}>
            Konfirmasi & kirim ke dapur
          </button>
        </div>
      )}
      <div className="actions">
        {isOpen && <button className="primary big" disabled={o.pending > 0} title={o.pending > 0 ? 'Konfirmasi ke dapur dulu' : ''} onClick={() => setDialog({ type: 'pay' })}>Bayar</button>}
        {isOpen && <button onClick={onAdd}>+ Tambah item</button>}
        {isOpen && <button onClick={() => setDialog({ type: 'discount' })}>Diskon</button>}
        <button onClick={() => act(async () => { printReceipt(await rpc('pos_receipt', { p_order_id: o.id })); await onChanged(o) })}>
          {o.receipt_prints > 0 ? 'Cetak ulang struk' : isOpen ? 'Cetak tagihan' : 'Cetak struk'}
        </button>
        {isOpen && !isDraft && <button onClick={() => act(async () => printKitchenTicket(await rpc('pos_kitchen_reprint', { p_order_id: o.id })))}>Cetak ulang tiket dapur</button>}
        {o.status !== 'void' && <button className="danger" onClick={() => setDialog({ type: isDraft ? 'voidDraft' : 'void' })}>Batalkan order</button>}
      </div>

      {dialog?.type === 'pay' && <PayDialog o={o} onClose={() => setDialog(null)} onPaid={onChanged} />}
      {dialog?.type === 'voidItem' && (
        <OwnerApproval title={`Batalkan ${dialog.item.qty}× ${dialog.item.name}`} onClose={() => setDialog(null)}
          extra={dialog.item.ticket_no && <p className="warn small">Item ini sudah dikirim ke dapur.</p>}
          onSubmit={async ({ reason, pin }) => {
            const r = await rpc('pos_order_void_item', { p_item_id: dialog.item.id, p_reason: reason, p_owner_pin: pin })
            await onChanged(r)
          }} />
      )}
      {dialog?.type === 'void' && (
        <OwnerApproval title={`Batalkan order #${o.no}`} onClose={() => setDialog(null)}
          extra={o.status === 'paid' && <p className="warn small">Order ini sudah dibayar {METHOD_LABEL[o.payment_method]} {rp(o.total)}. {o.payment_method === 'tunai' ? 'Uang dianggap dikembalikan dari laci.' : ''}</p>}
          onSubmit={async ({ reason, pin }) => {
            const r = await rpc('pos_order_void', { p_order_id: o.id, p_reason: reason, p_owner_pin: pin })
            await onChanged(r)
          }} />
      )}
      {dialog?.type === 'voidDraft' && <VoidDraftDialog o={o} onClose={() => setDialog(null)} onChanged={onChanged} />}
      {dialog?.type === 'discount' && <DiscountDialog o={o} onClose={() => setDialog(null)} onChanged={onChanged} />}
    </div>
  )
}

// Order yang belum dikirim ke dapur: batal cukup dengan alasan, tanpa PIN owner (tetap tercatat).
function VoidDraftDialog({ o, onClose, onChanged }) {
  const [reason, setReason] = useState('')
  const [err, setErr] = useState('')
  return (
    <Modal title={`Batalkan draf order #${o.no}`} onClose={onClose}>
      <p className="muted small">Order ini belum dikirim ke dapur, jadi tidak perlu PIN owner. Pembatalan tetap tercatat di laporan.</p>
      <label>Alasan<input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Wajib diisi" autoFocus /></label>
      <Err>{err}</Err>
      <button className="danger full" disabled={!reason.trim()} onClick={async () => {
        setErr('')
        try { await onChanged(await rpc('pos_order_void', { p_order_id: o.id, p_reason: reason.trim(), p_owner_pin: null })); onClose() }
        catch (e) { setErr(e.message) }
      }}>Batalkan order</button>
    </Modal>
  )
}

function DiscountDialog({ o, onClose, onChanged }) {
  const [amount, setAmount] = useState(o.discount || '')
  return (
    <OwnerApproval title={`Diskon order #${o.no}`} onClose={onClose}
      extra={
        <label>Jumlah diskon (Rp), subtotal {rp(o.subtotal)}
          <MoneyInput value={amount} onChange={setAmount} />
          <div className="row gap">
            {[10, 20, 50].map((p) => <button type="button" key={p} onClick={() => setAmount(Math.round(o.subtotal * p / 100))}>{p}%</button>)}
            <button type="button" onClick={() => setAmount(0)}>Hapus diskon</button>
          </div>
        </label>
      }
      onSubmit={async ({ reason, pin }) => {
        const r = await rpc('pos_order_discount', { p_order_id: o.id, p_amount: Number(amount) || 0, p_reason: reason, p_owner_pin: pin })
        await onChanged(r)
      }} />
  )
}

function PayDialog({ o, onClose, onPaid }) {
  const [method, setMethod] = useState('tunai')
  const [received, setReceived] = useState('')
  const [ref, setRef] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(null)
  const quick = [o.total, ...[20000, 50000, 100000, 200000].filter((v) => v > o.total)].slice(0, 4)

  const pay = async () => {
    setBusy(true); setErr('')
    try {
      const r = await rpc('pos_order_pay', { p_order_id: o.id, p_method: method, p_amount_received: method === 'tunai' ? Number(received) || 0 : null, p_ref: ref })
      setDone(r)
      printReceipt(await rpc('pos_receipt', { p_order_id: o.id }))
      await onPaid(r)
    } catch (e) { setErr(e.message) } finally { setBusy(false) }
  }

  if (done) {
    return (
      <Modal title="Pembayaran berhasil" onClose={onClose}>
        {done.payment_method === 'tunai' && <p className="huge">Kembalian: <strong>{rp(done.change)}</strong></p>}
        <p>Struk sedang dicetak. Berikan struk ke pelanggan.</p>
        <button className="primary full" onClick={onClose}>Selesai</button>
      </Modal>
    )
  }
  return (
    <Modal title={`Bayar #${o.no} · ${rp(o.total)}`} onClose={onClose}>
      <div className="chips">
        {Object.entries(METHOD_LABEL).map(([k, v]) => <button key={k} className={k === method ? 'active' : ''} onClick={() => setMethod(k)}>{v}</button>)}
      </div>
      {method === 'tunai' ? (
        <>
          <label>Uang diterima<MoneyInput value={received} onChange={setReceived} autoFocus /></label>
          <div className="row gap wrap">{quick.map((v) => <button key={v} onClick={() => setReceived(v)}>{v === o.total ? 'Uang pas' : rp(v)}</button>)}</div>
          {Number(received) >= o.total && <p>Kembalian: <strong>{rp(Number(received) - o.total)}</strong></p>}
        </>
      ) : (
        <>
          <p className="warn small">Pastikan dana {rp(o.total)} sudah benar-benar masuk (cek notifikasi/aplikasi bank) sebelum menekan Konfirmasi.</p>
          <label>No. referensi / 4 digit terakhir (opsional)<input value={ref} onChange={(e) => setRef(e.target.value)} /></label>
        </>
      )}
      <Err>{err}</Err>
      <button className="primary full big" disabled={busy || (method === 'tunai' && !(Number(received) >= o.total))} onClick={pay}>
        {busy ? 'Memproses...' : 'Konfirmasi pembayaran'}
      </button>
    </Modal>
  )
}

function useNarrow(px) {
  const q = `(max-width: ${px}px)`
  const [n, setN] = useState(() => window.matchMedia(q).matches)
  useEffect(() => {
    const m = window.matchMedia(q); const f = () => setN(m.matches)
    m.addEventListener('change', f); return () => m.removeEventListener('change', f)
  }, [q])
  return n
}
