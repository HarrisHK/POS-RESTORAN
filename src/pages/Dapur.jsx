import React, { useEffect } from 'react'
import { rpc } from '../api.js'
import { time } from '../format.js'
import { useLoad, Err } from '../components/ui.jsx'

export default function Dapur() {
  const orders = useLoad(() => rpc('pos_order_list'), [])
  useEffect(() => { const t = setInterval(orders.reload, 15000); return () => clearInterval(t) }, [orders.reload])
  const open = (orders.data || []).filter((o) => o.status !== 'void' && o.items.some((i) => i.status === 'active' && i.ticket_no != null && !i.served_at))

  return (
    <div>
      <div className="row between"><h3>Antrian dapur</h3><button onClick={orders.reload}>Muat ulang</button></div>
      <p className="muted small">Dapur hanya memasak pesanan yang ada tiket/nomor ordernya. Layar ini diperbarui tiap 15 detik.</p>
      <Err>{orders.error}</Err>
      <div className="kitchen-grid">
        {open.map((o) => (
          <div key={o.id} className="card kitchen-card">
            <div className="row between"><strong className="big">#{o.no}</strong><span>{time(o.created_at)}</span></div>
            {o.label && <div className="b">{o.label}</div>}
            {o.items.filter((i) => i.status === 'active' && i.ticket_no != null).map((i) => (
              <div key={i.id} className={'k-item' + (i.served_at ? ' done' : '')}>
                <span><strong>{i.qty}×</strong> {i.name}{i.note && <em> · {i.note}</em>}</span>
                {!i.served_at && <button className="small" onClick={async () => { await rpc('pos_item_served', { p_item_id: i.id }); orders.reload() }}>Siap</button>}
              </div>
            ))}
          </div>
        ))}
        {open.length === 0 && <p className="muted">Tidak ada pesanan yang menunggu.</p>}
      </div>
    </div>
  )
}
