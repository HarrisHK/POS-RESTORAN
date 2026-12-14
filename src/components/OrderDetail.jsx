import React from 'react'
import { rpc } from '../api.js'
import { rp, dt, METHOD_LABEL } from '../format.js'
import { ACTION_LABEL, detailText } from '../labels.js'
import { Modal, useLoad, Err } from './ui.jsx'

const STATUS = { open: 'Belum bayar', paid: 'Lunas', void: 'DIBATALKAN' }

function ItemStatus({ i }) {
  if (i.status === 'void') return <span className="badge void">Dibatalkan</span>
  if (i.status === 'removed') return <span className="badge muted-badge">Dihapus dari draf</span>
  if (i.ticket_no == null) return <span className="badge open">Draf, belum ke dapur</span>
  return null
}

// Rincian lengkap satu transaksi untuk owner (dibuka dari Dashboard / Laporan).
export default function OrderDetail({ orderId, onClose }) {
  const r = useLoad(() => rpc('pos_order_detail', { p_order_id: orderId }), [orderId])
  const o = r.data
  return (
    <Modal title={o ? `Order #${o.no}${o.label ? ' · ' + o.label : ''}` : 'Rincian order'} onClose={onClose} wide>
      <Err>{r.error}</Err>
      {r.loading && !o && <p className="muted">Memuat...</p>}
      {o && (
        <div className="od">
          <div className="row between wrap gap">
            <span className={'badge ' + o.status}>{STATUS[o.status]}</span>
            <span className="big b">{rp(o.total)}</span>
          </div>

          {o.status === 'void' && (
            <div className="od-alert bad">
              <div className="b">Order dibatalkan {dt(o.voided_at)}</div>
              <div>Alasan: {o.void_reason}</div>
              <div>Dibatalkan oleh <strong>{o.voided_by || '-'}</strong> · {o.void_approved_by ? <>disetujui owner <strong>{o.void_approved_by}</strong></> : 'tanpa PIN owner (masih draf)'}</div>
              {o.payment_method && <div>Sebelumnya sudah dibayar {METHOD_LABEL[o.payment_method]} {rp(o.total)}{o.payment_method === 'tunai' ? ' (uang dianggap dikembalikan dari laci)' : ''}</div>}
            </div>
          )}
          {o.discount > 0 && (
            <div className="od-alert">
              <div className="b">Diskon {rp(o.discount)}</div>
              <div>Alasan: {o.discount_reason || '-'}</div>
              <div>Diminta <strong>{o.discount_by || '-'}</strong> · disetujui owner <strong>{o.discount_approved_by || '-'}</strong></div>
            </div>
          )}

          <div className="od-info small">
            <div><span className="muted">Dibuat</span> {dt(o.created_at)} oleh <strong>{o.created_by}</strong></div>
            {o.shift && <div><span className="muted">Shift</span> dibuka {dt(o.shift.opened_at)} oleh {o.shift.opened_by}{o.shift.closed_at ? '' : ' (masih buka)'}</div>}
            {o.paid_at && <div><span className="muted">Dibayar</span> {dt(o.paid_at)} oleh <strong>{o.paid_by}</strong> · {METHOD_LABEL[o.payment_method]}{o.payment_ref ? ` (ref ${o.payment_ref})` : ''}</div>}
            {o.paid_at && o.payment_method === 'tunai' && <div><span className="muted">Uang diterima</span> {rp(o.amount_received)} · kembalian {rp(o.amount_received - o.total)}</div>}
            <div className={o.receipt_prints > 1 ? 'warn' : ''}><span className="muted">Struk dicetak</span> {o.receipt_prints}×</div>
          </div>

          <h4>Item</h4>
          {o.all_items.map((i) => (
            <div key={i.id} className={'od-item' + (i.status !== 'active' ? ' gone' : '')}>
              <div className="row between gap">
                <span className="grow"><span className="od-name">{i.qty}× {i.name}</span> <ItemStatus i={i} /></span>
                <span className="nowrap od-name">{rp(i.qty * i.price)}</span>
              </div>
              <div className="small muted">
                @ {rp(i.price)} · ditambah {dt(i.created_at)} oleh {i.created_by}{i.ticket_no ? ` · tiket dapur ${i.ticket_no}` : ''}{i.note ? ` · catatan: ${i.note}` : ''}
              </div>
              {i.status === 'void' && (
                <div className="small neg">Dibatalkan {dt(i.voided_at)} oleh {i.voided_by} · disetujui {i.void_approved_by} · alasan: {i.void_reason}</div>
              )}
            </div>
          ))}
          <div className="od-total">
            <div className="row between"><span>Subtotal</span><span>{rp(o.subtotal)}</span></div>
            {o.discount > 0 && <div className="row between warn"><span>Diskon</span><span>−{rp(o.discount)}</span></div>}
            <div className="row between b"><span>Total</span><span>{rp(o.total)}</span></div>
          </div>

          <h4>Riwayat</h4>
          <p className="muted small">Semua kejadian order ini dari log, urut dari awal. Log tidak bisa diubah atau dihapus.</p>
          {o.timeline.map((e, k) => (
            <div key={k} className="od-tl">
              <div className="nowrap small muted">{dt(e.at)}</div>
              <div>
                <span className={'b ' + (WARN_ACTIONS.has(e.action) ? 'warn' : '')}>{ACTION_LABEL[e.action] || e.action}</span>
                <span className="small"> · {e.by || '-'}{e.approved_by ? ` · disetujui ${e.approved_by}` : ''}</span>
                {detailText(e.details) && <div className="small muted">{detailText(e.details)}</div>}
              </div>
            </div>
          ))}
        </div>
      )}
    </Modal>
  )
}

export const WARN_ACTIONS = new Set(['order_batal', 'item_batal', 'diskon', 'item_hapus_draf', 'struk_cetak_ulang',
  'tiket_dapur_ulang', 'persetujuan_gagal'])
