# POS Restoran

Aplikasi kasir (POS) berbasis web untuk restoran kecil, dengan fokus utama **mencegah uang dan stok bocor**.
Bisa dibuka di tablet, HP, atau laptop. Owner bisa memantau dari HP sendiri di mana saja.

## Fitur

**Kasir dan dapur**
- Login per pegawai dengan PIN. Logout otomatis setelah 5 menit tidak dipakai.
- Order per meja/pelanggan, catatan per item (pedas, tanpa es).
- **Tiket dapur tercetak otomatis** setiap order baru atau tambahan item, bernomor (`#12-1`, `#12-2` untuk tambahan). Layar Dapur juga menampilkan antrian.
- Pembayaran tunai (dengan kembalian), QRIS, transfer, debit. **Struk tercetak otomatis** setelah bayar.
- Buka/tutup shift dengan **hitung buta**: kasir menghitung laci tanpa melihat jumlah seharusnya.
- Kas masuk/keluar di luar penjualan (beli es batu, setor ke owner) wajib dicatat dengan alasan.

**Belanja dan stok**
- Input belanja bahan dengan foto nota, sumber uang (laci kasir atau uang owner).
- Resep per menu: stok bahan otomatis berkurang setiap menu terjual.
- Catat bahan rusak/basi, dan stok opname (hitung fisik). Pegawai tidak melihat stok sistem saat menghitung.

**Kontrol owner (anti-kecurangan)**
- Batal item, batal order, dan diskon **wajib PIN owner** plus alasan. PIN salah tercatat; 5 kali salah dalam 15 menit mengunci persetujuan.
- Order tidak bisa dihapus, hanya dibatalkan, dan tetap tampil di laporan.
- Cetak ulang struk/tiket bertanda **CETAK ULANG** dan tercatat.
- **Log aktivitas** semua pegawai (siapa, kapan, apa) yang tidak bisa diubah atau dihapus.
- Dashboard: penjualan per metode bayar, selisih kas per shift, diskon, pembatalan, selisih stok (dalam rupiah), bahan rusak, cetak ulang, PIN salah, stok menipis.
- Uang di laci "seharusnya" saat ini, untuk cek mendadak.
- Rekonsiliasi stok: belanja masuk vs terpakai menurut penjualan vs rusak vs selisih hitung fisik.

## Cara pasang (sekali saja, sekitar 20 menit)

Butuh akun gratis di [Supabase](https://supabase.com) (database) dan [Vercel](https://vercel.com) (hosting web). Keduanya bisa daftar pakai akun GitHub.

### 1. Database di Supabase
1. Buat project baru. Pilih region **Southeast Asia (Singapore)**. Simpan password database di tempat aman.
2. Buka **SQL Editor** > New query. Salin seluruh isi file [`supabase/schema.sql`](supabase/schema.sql), tempel, lalu **Run**.
3. Di query baru, buat akun owner (ganti nama dan PIN 6 angka Anda):
   ```sql
   select pos.create_owner('Harris', '123456');
   ```
4. Catat dua hal ini:
   - **Project URL**: klik tombol hijau **Connect** di bagian atas, atau buka **Project Settings > Data API**. Bentuknya `https://xxxxxxxx.supabase.co`.
   - **Publishable key**: di **Project Settings > API Keys**, bagian *Publishable key*, salin yang diawali `sb_publishable_...`. (Kunci lama "anon" di *View legacy API keys* juga bisa, tapi akan dihentikan Supabase tahun 2027.)
   - **Jangan pakai Secret key** (`sb_secret_...`). Kunci itu tidak boleh dimasukkan ke aplikasi web.

### 2. Web di Vercel
1. Di Vercel: **Add New > Project**, pilih repo `pos-restoran` dari GitHub.
2. Framework: **Vite** (terdeteksi otomatis).
3. Di **Environment Variables** tambahkan:
   - `VITE_SUPABASE_URL` = Project URL dari Supabase
   - `VITE_SUPABASE_ANON_KEY` = publishable key (`sb_publishable_...`)
4. Klik **Deploy**. Setelah selesai, Anda dapat alamat seperti `https://pos-restoran-xxx.vercel.app`. Buka di tablet kasir dan tambahkan ke layar utama (menu browser > "Tambahkan ke layar utama").

### 3. Isi data awal (login sebagai owner)
1. **Pengaturan**: nama, alamat, telepon restoran untuk struk. Atur lebar kertas printer dan coba **Tes cetak**.
2. **Bahan**: daftar bahan baku dengan satuan kecil (gram, ml, butir, porsi).
3. **Menu**: menu, harga, dan resep per porsi. Untuk menu yang banyak, pakai **Impor dari Excel** (template bisa diunduh di dialog itu).
4. **Pegawai**: tambah setiap pegawai dengan PIN masing-masing.
5. **Stok**: lakukan stok opname pertama untuk mengisi stok awal.

#### Memperbarui aplikasi
Vercel otomatis memasang versi terbaru setiap ada perubahan di repo. Jika pembaruan menyebut **"perlu update database"**, buka Supabase > SQL Editor, tempel ulang seluruh isi `supabase/schema.sql`, lalu Run. File ini aman dijalankan berulang kali: data yang ada tidak terhapus.

## Printer struk
Aplikasi mencetak lewat dialog cetak browser, ukuran 58 mm atau 80 mm.
- **Laptop/PC**: pasang driver printer thermal, lalu pilih printer tersebut di dialog cetak. Atur margin "Tidak ada" dan matikan header/footer. Di Chrome, jalankan dengan opsi `--kiosk-printing` agar langsung tercetak tanpa dialog.
- **Tablet Android + printer Bluetooth**: pasang aplikasi layanan cetak (misalnya RawBT), sambungkan printer, lalu pilih di dialog cetak.
- Tiket dapur bisa dimatikan per perangkat di **Pengaturan** (misalnya jika dapur memakai layar Dapur).

## Kebiasaan owner supaya tidak ada yang bocor

1. **Setiap hari**: buka Dashboard. Perhatikan kotak berwarna kuning/merah (selisih kas, pembatalan, diskon, cetak ulang).
2. **Cocokkan QRIS/transfer** di Dashboard dengan mutasi rekening/aplikasi QRIS. Kasir bisa saja mencatat "QRIS" padahal pelanggan bayar tunai.
3. **Jangan berikan PIN owner** ke pegawai. Kalau owner tidak di tempat, pembatalan menunggu atau ditolak.
4. **Stok opname mingguan** untuk bahan mahal (daging, ayam, minyak). Lihat Laporan > Rekonsiliasi stok.
5. **Wajib struk**: pasang tulisan "Minta struk setiap transaksi" di kasir. Order yang tidak diinput tidak punya struk.
6. **Dapur hanya masak dari tiket** atau layar Dapur. Makanan tanpa nomor order = penjualan tidak tercatat.
7. Sesekali **cek laci mendadak** dan bandingkan dengan "uang di laci seharusnya" di Dashboard.

## Keamanan teknis

- Semua tabel ada di schema `pos` yang tidak dibuka ke API. Aplikasi hanya bisa memanggil fungsi `public.pos_*`, yang memeriksa sesi login dan peran setiap kali.
- PIN disimpan sebagai hash bcrypt. 5 kali salah PIN mengunci akun 15 menit.
- Log audit dan mutasi stok dikunci trigger database, tidak bisa diubah atau dihapus.
- Alamat web dan anon key memang terlihat di browser; tanpa PIN yang benar tidak ada data yang bisa dibaca atau diubah.

## Pengembangan

```bash
npm install
cp .env.example .env   # isi URL dan key Supabase
npm run dev
```

Uji database (di database Postgres uji, bukan produksi):
```bash
psql -v ON_ERROR_STOP=1 -c "create schema if not exists extensions" -f supabase/schema.sql -f supabase/tests/flow_test.sql
```

Struktur:
- `supabase/schema.sql`: tabel, aturan, dan semua fungsi API (bisa dijalankan ulang untuk pembaruan).
- `src/pages/`: halaman Order, Dapur, Shift & Kas, Belanja, Stok, Dashboard, Laporan, Menu, Bahan, Pegawai, Pengaturan.
- `src/print.js`: format struk dan tiket dapur.

## Belum ada di versi ini
- Varian menu (level pedas, ukuran) dengan harga berbeda. Saat ini pakai catatan per item.
- QRIS dinamis yang otomatis terverifikasi (butuh payment gateway).
- Persetujuan owner jarak jauh lewat HP.
- Ekspor laporan ke Excel.
