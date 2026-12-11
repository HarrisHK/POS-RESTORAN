export const ACTION_LABEL = {
  login: 'Login', logout: 'Logout', login_gagal: 'Login gagal (PIN salah)',
  persetujuan_gagal: 'PIN owner salah saat minta persetujuan',
  shift_buka: 'Buka shift', shift_tutup: 'Tutup shift',
  kas_masuk: 'Kas masuk', kas_keluar: 'Kas keluar',
  order_buat: 'Buat order', order_tambah_item: 'Tambah item', tiket_dapur: 'Tiket dapur',
  tiket_dapur_ulang: 'Cetak ulang tiket dapur', item_batal: 'Batal item', order_batal: 'Batal order',
  diskon: 'Diskon', bayar: 'Pembayaran', struk_cetak: 'Cetak struk', struk_cetak_ulang: 'Cetak ulang struk',
  belanja: 'Belanja', stok_rusak: 'Bahan rusak', stok_opname: 'Stok opname',
  menu_tambah: 'Tambah menu', menu_ubah: 'Ubah menu', resep_ubah: 'Ubah resep',
  bahan_tambah: 'Tambah bahan', bahan_ubah: 'Ubah bahan',
  pegawai_tambah: 'Tambah pegawai', pegawai_ubah: 'Ubah pegawai', owner_dibuat: 'Owner dibuat',
  pengaturan_ubah: 'Ubah pengaturan', impor_menu: 'Impor menu dari Excel',
}

const KEY_LABEL = {
  no: 'order #', total: 'total', nilai: 'nilai', alasan: 'alasan', metode: 'metode', diterima: 'diterima',
  diskon: 'diskon', jumlah: 'jumlah', bahan: 'bahan', item: 'item', qty: 'qty', label: 'label',
  modal_awal: 'modal awal', uang_dihitung: 'dihitung', seharusnya: 'seharusnya', selisih: 'selisih',
  sumber: 'sumber', supplier: 'supplier', nama: 'nama', harga_lama: 'harga lama', harga_baru: 'harga baru',
  harga: 'harga', ke: 'cetakan ke', untuk: 'untuk', status_sebelum: 'status sebelumnya',
  sudah_ke_dapur: 'sudah ke dapur', tiket: 'tiket', subtotal: 'subtotal', peran: 'peran', aktif: 'aktif',
}
const MONEY = new Set(['total', 'nilai', 'diterima', 'diskon', 'modal_awal', 'uang_dihitung', 'seharusnya', 'selisih', 'harga_lama', 'harga_baru', 'harga', 'subtotal', 'diskon_lama'])

export function detailText(d) {
  if (!d) return ''
  return Object.entries(d)
    .filter(([k, v]) => v !== null && v !== '' && !['items', 'disetujui', 'resep', 'hasil', 'ada_foto', 'ref'].includes(k))
    .map(([k, v]) => {
      const val = MONEY.has(k) ? 'Rp ' + Number(v).toLocaleString('id-ID') : typeof v === 'boolean' ? (v ? 'ya' : 'tidak') : String(v)
      return `${KEY_LABEL[k] || k}: ${val}`
    }).join(' · ')
}
