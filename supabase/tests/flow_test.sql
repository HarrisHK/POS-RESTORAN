-- Uji alur lengkap multi-resto. Jalankan di database UJI (bukan produksi):
--   psql -v ON_ERROR_STOP=1 -c "create schema if not exists extensions" -f supabase/schema.sql -f supabase/tests/flow_test.sql
select pos.setup_admin('admin@uji.com', 'rahasia123', 'Admin Uji');

set role anon;

do $$
declare
  r jsonb; owner_tok text; kasir_tok text; kasir_id uuid; owner_id uuid; dev_a text; dev_a2 text; dev_b text;
  admin_tok text; rid_a uuid; rid_b uuid; b_tok text; b_owner uuid; dev_a2_id uuid;
  beras uuid; telur uuid; nasgor uuid; teh uuid; o1 jsonb; o2 jsonb; o3 jsonb; i int; a_item uuid; a_purchase uuid;
  b_menu uuid; denied boolean; msg text;
begin
  -- Anon tidak bisa baca tabel langsung
  begin
    perform * from pos.staff;
    raise exception 'GAGAL: anon bisa baca pos.staff';
  exception when insufficient_privilege then null;
  end;
  begin
    perform pos.setup_admin('x@x.com', 'rahasia123');
    raise exception 'GAGAL: anon bisa buat admin';
  exception when insufficient_privilege then null;
  end;

  -- Tanpa perangkat aktif, daftar pegawai tidak bisa dilihat
  denied := false;
  begin perform pos_staff_list('token-palsu'); exception when others then denied := sqlerrm like 'PERANGKAT_TIDAK_DIKENAL%'; end;
  assert denied, 'daftar pegawai tanpa perangkat harus ditolak';

  -- Pendaftaran resto A (mode persetujuan): belum bisa dipakai
  r := pos_signup('Warung A', 'Owner A', 'OwnerA@Uji.com', 'passwordA1', '111111', '0811', 'Tablet kasir');
  dev_a := r->>'device_token';
  rid_a := (r->'restaurant'->>'id')::uuid;
  assert dev_a is not null and r->>'blocked' like '%menunggu%', 'daftar resto A: ' || r::text;
  r := pos_signup('Warung Lain', 'X', 'ownera@uji.com', 'passwordA1', '111111', '', '');
  assert r->>'ok' = 'false', 'email ganda harus ditolak';
  r := pos_staff_list(dev_a);
  assert r->>'blocked' is not null and jsonb_array_length(r->'staff') = 1, 'staff list resto menunggu: ' || r::text;
  owner_id := (r->'staff'->0->>'id')::uuid;
  r := pos_login(dev_a, owner_id, '111111');
  assert r->>'ok' = 'false', 'login resto yang belum disetujui harus ditolak';

  -- Admin menyetujui
  r := pos_admin_login('admin@uji.com', 'salah-password');
  assert r->>'ok' = 'false', 'admin password salah';
  r := pos_device_activate('admin@uji.com', 'rahasia123', 'x');
  assert r->>'ok' = 'false', 'akun admin saja tidak bisa aktifkan perangkat';
  admin_tok := pos_admin_login('admin@uji.com', 'rahasia123')->>'token';
  assert admin_tok is not null, 'admin login gagal';
  r := pos_admin_overview(admin_tok);
  assert jsonb_array_length(r->'restaurants') = 1 and r->'restaurants'->0->>'status' = 'menunggu', 'overview: ' || r::text;
  perform pos_admin_restaurant_save(admin_tok, rid_a, 'aktif', current_date + 30, 'pilot');

  r := pos_login(dev_a, owner_id, '000000');
  assert r->>'ok' = 'false', 'PIN salah harus ditolak';
  r := pos_login(dev_a, owner_id, '111111');
  owner_tok := r->>'token';
  assert owner_tok is not null, 'login owner gagal: ' || r::text;
  r := pos_me(owner_tok);
  assert r->'settings'->>'name' = 'Warung A' and (r->'settings'->>'days_left')::int = 30, 'pos_me: ' || r::text;

  r := pos_staff_save(owner_tok, null, 'Budi', 'kasir', '2222', true);
  kasir_id := (r->>'id')::uuid;

  -- Perangkat kedua diaktifkan dengan email + password owner
  r := pos_device_activate('ownera@uji.com', 'salah', 'HP');
  assert r->>'ok' = 'false', 'aktivasi password salah';
  r := pos_device_activate(' OWNERA@uji.com ', 'passwordA1', 'Tablet dapur');
  dev_a2 := r->>'device_token';
  assert dev_a2 is not null, 'aktivasi perangkat 2: ' || r::text;
  kasir_tok := pos_login(dev_a2, kasir_id, '2222')->>'token';
  assert kasir_tok is not null, 'login kasir di perangkat 2';

  -- Kasir tidak boleh ubah menu
  denied := false;
  begin perform pos_menu_save(kasir_tok, null, 'X', 'X', 1000, true, null);
  exception when others then denied := true; end;
  assert denied, 'kasir bisa ubah menu';

  beras := (pos_ingredient_save(owner_tok, null, 'Beras', 'gram', 1000, true)->>'id')::uuid;
  telur := (pos_ingredient_save(owner_tok, null, 'Telur', 'butir', 10, true)->>'id')::uuid;
  nasgor := (pos_menu_save(owner_tok, null, 'Nasi Goreng', 'Makanan', 20000, true,
     jsonb_build_array(jsonb_build_object('ingredient_id', beras, 'qty', 150),
                       jsonb_build_object('ingredient_id', telur, 'qty', 1)))->>'id')::uuid;
  teh := (pos_menu_save(owner_tok, null, 'Es Teh', 'Minuman', 5000, true, '[]')->>'id')::uuid;

  -- Order tanpa shift ditolak
  denied := false;
  begin perform pos_order_create(kasir_tok, 'Meja 1', jsonb_build_array(jsonb_build_object('menu_item_id', nasgor, 'qty', 1)));
  exception when others then denied := true; end;
  assert denied, 'order tanpa shift harus ditolak';

  perform pos_shift_open(kasir_tok, 200000);

  -- Belanja dari laci: 5000 gram beras @ 14, 30 telur @ 2000
  r := pos_purchase_create(kasir_tok, 'Pasar', 'laci', '', 'data:image/jpeg;base64,xx', jsonb_build_array(
    jsonb_build_object('ingredient_id', beras, 'qty', 5000, 'unit_price', 14),
    jsonb_build_object('ingredient_id', telur, 'qty', 30, 'unit_price', 2000)));
  assert (r->>'total')::bigint = 130000, 'total belanja salah: ' || r::text;
  a_purchase := (r->>'id')::uuid;

  o1 := pos_order_create(kasir_tok, 'Meja 1', jsonb_build_array(
    jsonb_build_object('menu_item_id', nasgor, 'qty', 2, 'note', 'pedas'),
    jsonb_build_object('menu_item_id', teh, 'qty', 2)));
  assert (o1->>'total')::bigint = 50000, 'total order salah';
  assert (o1->>'no')::int = 1, 'nomor order pertama resto A harus 1';

  r := pos_kitchen_ticket(kasir_tok, (o1->>'id')::uuid);
  assert (r->>'ticket_no')::int = 1 and jsonb_array_length(r->'items') = 2, 'tiket dapur 1 salah';
  r := pos_kitchen_ticket(kasir_tok, (o1->>'id')::uuid);
  assert r->>'ticket_no' is null, 'tiket tanpa item baru harus kosong';
  o1 := pos_order_add_items(kasir_tok, (o1->>'id')::uuid, jsonb_build_array(jsonb_build_object('menu_item_id', teh, 'qty', 1)));
  r := pos_kitchen_ticket(kasir_tok, (o1->>'id')::uuid);
  assert (r->>'ticket_no')::int = 2 and jsonb_array_length(r->'items') = 1, 'tiket dapur 2 salah';
  o1 := pos_order_get(kasir_tok, (o1->>'id')::uuid);

  -- Batal item: PIN salah ditolak, tapi tercatat
  r := pos_order_void_item(kasir_tok, (select (e->>'id')::uuid from jsonb_array_elements(o1->'items') e where (e->>'ticket_no')::int = 2), 'salah input', '999999');
  assert r->>'ok' = 'false', 'void dengan PIN salah harus ditolak';
  o1 := pos_order_void_item(kasir_tok, (select (e->>'id')::uuid from jsonb_array_elements(o1->'items') e where (e->>'ticket_no')::int = 2), 'salah input', '111111');
  assert (o1->>'total')::bigint = 50000, 'total setelah void salah';

  -- Diskon 5000 dengan PIN owner
  o1 := pos_order_discount(kasir_tok, (o1->>'id')::uuid, 5000, 'langganan', '111111');
  assert (o1->>'total')::bigint = 45000, 'total setelah diskon salah';

  -- Bayar tunai kurang ditolak
  denied := false;
  begin perform pos_order_pay(kasir_tok, (o1->>'id')::uuid, 'tunai', 40000, null);
  exception when others then denied := true; end;
  assert denied, 'bayar kurang harus ditolak';
  r := pos_order_pay(kasir_tok, (o1->>'id')::uuid, 'tunai', 50000, null);
  assert (r->>'change')::bigint = 5000, 'kembalian salah';

  r := pos_receipt(kasir_tok, (o1->>'id')::uuid);
  assert (r->>'print_no')::int = 1 and r->'settings'->>'name' = 'Warung A', 'struk pertama';
  r := pos_receipt(kasir_tok, (o1->>'id')::uuid);
  assert (r->>'print_no')::int = 2, 'struk ulang';

  -- Order 2 QRIS (dibiarkan terbuka dulu untuk uji antar resto), order 3 dibatalkan
  o2 := pos_order_create(kasir_tok, 'Bungkus', jsonb_build_array(jsonb_build_object('menu_item_id', nasgor, 'qty', 1)));
  a_item := (o2->'items'->0->>'id')::uuid;
  r := pos_kitchen_ticket(kasir_tok, (o2->>'id')::uuid);
  assert (r->>'ticket_no')::int = 1, 'tiket order 2';
  -- Draf: order disimpan tanpa dikirim ke dapur, pelanggan masih boleh ganti pesanan
  o3 := pos_order_create(kasir_tok, 'Meja 3', jsonb_build_array(
    jsonb_build_object('menu_item_id', teh, 'qty', 1), jsonb_build_object('menu_item_id', nasgor, 'qty', 1)));
  assert (o3->>'pending')::int = 2, 'item baru harus berstatus draf';
  denied := false; begin perform pos_order_pay(kasir_tok, (o3->>'id')::uuid, 'qris', null, null); exception when others then denied := sqlerrm like '%belum dikonfirmasi%'; end;
  assert denied, 'order draf tidak boleh dibayar sebelum dikirim ke dapur';
  o3 := pos_order_item_update(kasir_tok, (select (e->>'id')::uuid from jsonb_array_elements(o3->'items') e where e->>'name' = 'Es Teh'), 3, 'tanpa gula');
  o3 := pos_order_item_update(kasir_tok, (select (e->>'id')::uuid from jsonb_array_elements(o3->'items') e where e->>'name' = 'Nasi Goreng'), 0, null);
  assert jsonb_array_length(o3->'items') = 1 and (o3->>'total')::bigint = 15000, 'ubah/hapus draf: ' || o3::text;
  denied := false; begin perform pos_order_void_item(kasir_tok, (o3->'items'->0->>'id')::uuid, 'x', '111111'); exception when others then denied := true; end;
  assert denied, 'item draf dihapus lewat ubah draf, bukan batal item';
  -- Order yang belum dikirim ke dapur boleh dibatalkan tanpa PIN owner
  r := pos_order_void(kasir_tok, (o3->>'id')::uuid, 'pelanggan pergi', null);
  assert r->>'status' = 'void', 'order 3 harus void';

  -- ================= Resto B: tidak boleh menyentuh data resto A =================
  perform pos_admin_platform_save(admin_tok, 'trial', 14);
  r := pos_signup('Resto B', 'Owner B', 'b@uji.com', 'passwordB1', '111111', '', 'Kasir B');
  dev_b := r->>'device_token';
  rid_b := (r->'restaurant'->>'id')::uuid;
  assert r->>'blocked' is null and (r->'restaurant'->>'days_left')::int = 14, 'mode trial harus langsung aktif: ' || r::text;
  r := pos_staff_list(dev_b);
  assert jsonb_array_length(r->'staff') = 1 and r->>'restaurant' = 'Resto B', 'staff resto B hanya miliknya: ' || r::text;
  b_owner := (r->'staff'->0->>'id')::uuid;
  -- Login B ke pegawai A lewat perangkat B
  r := pos_login(dev_b, kasir_id, '2222');
  assert r->>'ok' = 'false', 'perangkat B tidak boleh login sebagai pegawai A';
  b_tok := pos_login(dev_b, b_owner, '111111')->>'token';
  assert b_tok is not null, 'login owner B';

  assert jsonb_array_length(pos_menu_list(b_tok)) = 0, 'menu B harus kosong';
  assert jsonb_array_length(pos_ingredient_list(b_tok)) = 0, 'bahan B harus kosong';
  assert jsonb_array_length(pos_order_list(b_tok)) = 0, 'order B harus kosong';
  assert jsonb_array_length(pos_staff_admin_list(b_tok)) = 1, 'pegawai B hanya 1';
  assert (pos_report_summary(b_tok, current_date - 1, current_date + 1)->'sales'->>'count')::int = 0, 'laporan B harus kosong';
  assert jsonb_array_length(pos_audit_list(b_tok, current_date - 1, current_date + 1, null)) > 0, 'log B ada';
  assert not exists (select 1 from jsonb_array_elements(pos_audit_list(b_tok, current_date - 1, current_date + 1, null)) e
                     where e->>'by' in ('Budi', 'Owner A')), 'log B tidak boleh berisi kejadian resto A';
  assert (pos_purchase_photo(b_tok, a_purchase)->>'photo') is null, 'B tidak boleh lihat foto nota A';
  assert jsonb_array_length(pos_purchase_list(b_tok, current_date - 1, current_date + 1)) = 0, 'belanja B kosong';

  denied := false; begin perform pos_order_get(b_tok, (o2->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'B bisa lihat order A';
  perform pos_shift_open(b_tok, 0);  -- shift B boleh buka walau shift A sedang terbuka
  denied := false; begin perform pos_order_pay(b_tok, (o2->>'id')::uuid, 'qris', null, null); exception when others then denied := true; end;
  assert denied, 'B bisa bayar order A';
  denied := false; begin perform pos_order_add_items(b_tok, (o2->>'id')::uuid, jsonb_build_array(jsonb_build_object('menu_item_id', teh, 'qty', 1))); exception when others then denied := true; end;
  assert denied, 'B bisa tambah item ke order A';
  denied := false; begin perform pos_order_void_item(b_tok, a_item, 'x', '111111'); exception when others then denied := true; end;
  assert denied, 'B bisa batalkan item A';
  denied := false; begin perform pos_order_void(b_tok, (o2->>'id')::uuid, 'x', '111111'); exception when others then denied := true; end;
  denied := false; begin perform pos_order_item_update(b_tok, a_item, 0, null); exception when others then denied := true; end;
  assert denied, 'B bisa hapus item draf A';
  assert denied, 'B bisa batalkan order A';
  denied := false; begin perform pos_receipt(b_tok, (o2->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'B bisa cetak struk A';
  denied := false; begin perform pos_kitchen_ticket(b_tok, (o2->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'B bisa cetak tiket A';
  denied := false; begin perform pos_order_create(b_tok, 'x', jsonb_build_array(jsonb_build_object('menu_item_id', nasgor, 'qty', 1))); exception when others then denied := true; end;
  assert denied, 'B bisa pesan menu A';
  denied := false; begin perform pos_menu_save(b_tok, nasgor, 'Hack', 'X', 1, true, null); exception when others then denied := true; end;
  assert denied, 'B bisa ubah menu A';
  denied := false; begin perform pos_ingredient_save(b_tok, beras, 'Hack', 'g', 0, true); exception when others then denied := true; end;
  assert denied, 'B bisa ubah bahan A';
  denied := false; begin perform pos_staff_save(b_tok, kasir_id, 'Hack', 'kasir', '9999', true); exception when others then denied := true; end;
  assert denied, 'B bisa ubah pegawai A';
  denied := false; begin perform pos_stock_waste(b_tok, beras, 1, 'x'); exception when others then denied := true; end;
  assert denied, 'B bisa catat rusak bahan A';
  denied := false; begin perform pos_stock_opname(b_tok, jsonb_build_array(jsonb_build_object('ingredient_id', beras, 'counted', 0))); exception when others then denied := true; end;
  assert denied, 'B bisa opname bahan A';
  denied := false; begin perform pos_purchase_create(b_tok, 'x', 'owner', '', null, jsonb_build_array(jsonb_build_object('ingredient_id', beras, 'qty', 1, 'unit_price', 1))); exception when others then denied := true; end;
  assert denied, 'B bisa belanja bahan A';
  b_menu := (pos_menu_save(b_tok, null, 'Menu B', 'X', 1000, true, null)->>'id')::uuid;
  denied := false; begin perform pos_menu_save(b_tok, b_menu, 'Menu B', 'X', 1000, true, jsonb_build_array(jsonb_build_object('ingredient_id', beras, 'qty', 1))); exception when others then denied := true; end;
  assert denied, 'B bisa pakai bahan A di resep';
  perform pos_item_served(b_tok, a_item);
  assert (select (e->>'served_at') from jsonb_array_elements(pos_order_get(kasir_tok, (o2->>'id')::uuid)->'items') e limit 1) is null, 'B bisa tandai item A tersaji';
  r := pos_order_create(b_tok, 'B1', jsonb_build_array(jsonb_build_object('menu_item_id', b_menu, 'qty', 1)));
  assert (r->>'no')::int = 1, 'nomor order resto B mulai dari 1';
  -- PIN owner B tidak bisa menyetujui di resto A (PIN sama-sama 111111 tapi beda resto)
  perform pos_staff_save(b_tok, b_owner, 'Owner B', 'owner', '777777', true);
  b_tok := pos_login(dev_b, b_owner, '777777')->>'token';
  r := pos_order_void_item(kasir_tok, a_item, 'uji', '777777');
  assert r->>'ok' = 'false', 'PIN owner B tidak boleh menyetujui di resto A';

  -- Kembali ke resto A: konfirmasi ke dapur, lalu bayar
  denied := false; begin perform pos_order_item_update(kasir_tok, a_item, 5, null); exception when others then denied := true; end;
  assert denied, 'item yang sudah dikirim ke dapur tidak boleh diubah tanpa PIN';
  perform pos_order_pay(kasir_tok, (o2->>'id')::uuid, 'qris', null, 'ref123');
  denied := false; begin perform pos_kitchen_ticket(kasir_tok, (o2->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'tiket dapur untuk order lunas harus ditolak';

  -- Stok: beras 5000 - 3*150 = 4550, telur 30 - 3 = 27
  r := pos_ingredient_list(kasir_tok);
  assert (r->0->>'stock') is null, 'kasir tidak boleh lihat stok sistem';
  r := pos_ingredient_list(owner_tok);
  assert (select (e->>'stock')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Beras') = 4550, 'stok beras salah';
  assert (select (e->>'stock')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Telur') = 27, 'stok telur salah';

  -- Rusak 2 telur, opname telur fisik 23 (hilang 2)
  perform pos_stock_waste(kasir_tok, telur, 2, 'pecah');
  r := pos_stock_opname(kasir_tok, jsonb_build_array(jsonb_build_object('ingredient_id', telur, 'counted', 23)));
  assert r->>'ok' = 'true', 'kasir tidak boleh lihat hasil opname';

  perform pos_cash_move(kasir_tok, 'keluar', 10000, 'beli es batu');

  -- Seharusnya: 200000 + 45000 - 130000 - 10000 = 105000. Kasir hitung 100000 (kurang 5000)
  r := pos_shift_close(kasir_tok, 100000, '');
  assert r->>'diff' is null, 'kasir tidak boleh lihat selisih';

  r := pos_report_shifts(owner_tok, current_date - 1, current_date + 1);
  assert jsonb_array_length(r) = 1, 'laporan shift A hanya shift A';
  assert (r->0->>'expected')::bigint = 105000, 'kas seharusnya salah: ' || (r->0)::text;
  assert (r->0->>'diff')::bigint = -5000, 'selisih salah';

  r := pos_report_summary(owner_tok, current_date - 1, current_date + 1);
  assert (r->'sales'->>'total')::bigint = 65000, 'total penjualan salah: ' || r::text;
  assert (r->'by_method'->>'qris')::bigint = 20000, 'qris salah';
  assert (r->>'reprints')::int = 1, 'cetak ulang salah';
  assert (r->>'failed_logins')::int = 3, 'gagal login/persetujuan salah: ' || (r->>'failed_logins');

  r := pos_report_stock(owner_tok, current_date - 1, current_date + 1);
  assert (select (e->>'opname')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Telur') = -2, 'selisih opname telur salah';
  assert (select (e->>'opname_value')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Telur') = -4000, 'nilai selisih salah';

  -- Dashboard: daftar pembatalan/diskon/cetak ulang + rincian transaksi
  r := pos_report_events(owner_tok, current_date - 1, current_date + 1);
  assert (select count(*) from jsonb_array_elements(r) e where e->>'action' = 'item_batal'
          and e->>'approved_by' is not null and (e->>'order_id')::uuid = (o1->>'id')::uuid) = 1, 'event batal item: ' || r::text;
  assert (select count(*) from jsonb_array_elements(r) e where e->>'action' = 'order_batal'
          and (e->>'order_id')::uuid = (o3->>'id')::uuid) = 1, 'event batal order';
  assert (select count(*) from jsonb_array_elements(r) e where e->>'action' = 'item_hapus_draf') = 1, 'event hapus draf';
  assert (select count(*) from jsonb_array_elements(r) e where e->>'action' = 'persetujuan_gagal') >= 1, 'event PIN owner salah';
  r := pos_order_detail(owner_tok, (o1->>'id')::uuid);
  assert r->>'discount_approved_by' is not null and r->>'discount_by' is not null, 'rincian diskon: ' || r::text;
  assert (select count(*) from jsonb_array_elements(r->'all_items') e where e->>'status' = 'void'
          and e->>'void_approved_by' is not null and e->>'voided_by' is not null) = 1, 'rincian item batal';
  assert (select count(*) from jsonb_array_elements(r->'timeline') e where e->>'action' = 'persetujuan_gagal') = 1, 'timeline PIN salah: ' || (r->'timeline')::text;
  assert (select count(*) from jsonb_array_elements(r->'timeline') e where e->>'action' = 'bayar') = 1, 'timeline bayar';
  r := pos_order_detail(owner_tok, (o3->>'id')::uuid);
  assert (select count(*) from jsonb_array_elements(r->'all_items') e where e->>'status' = 'removed') = 1, 'rincian item draf dihapus';
  assert r->>'voided_by' is not null and r->>'void_approved_by' is null, 'rincian batal order draf';
  denied := false; begin perform pos_order_detail(kasir_tok, (o1->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'kasir tidak boleh lihat rincian owner';
  denied := false; begin perform pos_order_detail(b_tok, (o1->>'id')::uuid); exception when others then denied := true; end;
  assert denied, 'resto B tidak boleh lihat rincian order A';
  assert jsonb_array_length(pos_report_events(b_tok, current_date - 1, current_date + 1)) = 0, 'event resto B harus kosong';

  -- Kasir tidak boleh lihat laporan
  denied := false;
  begin perform pos_report_summary(kasir_tok, current_date, current_date);
  exception when others then denied := true; end;
  assert denied, 'kasir bisa lihat laporan';

  -- Cabut perangkat 2: sesi kasir di perangkat itu ikut mati
  r := pos_device_list(owner_tok);
  assert jsonb_array_length(r) = 2, 'resto A punya 2 perangkat: ' || r::text;
  dev_a2_id := (select (e->>'id')::uuid from jsonb_array_elements(r) e where e->>'name' = 'Tablet dapur');
  denied := false; begin perform pos_device_revoke(b_tok, dev_a2_id); exception when others then denied := true; end;
  assert denied, 'B bisa cabut perangkat A';
  perform pos_device_revoke(owner_tok, dev_a2_id);
  denied := false; begin perform pos_me(kasir_tok); exception when others then denied := sqlerrm like 'SESI_HABIS%'; end;
  assert denied, 'sesi di perangkat yang dicabut harus mati';
  denied := false; begin perform pos_staff_list(dev_a2); exception when others then denied := true; end;
  assert denied, 'perangkat yang dicabut tidak bisa lihat pegawai';

  -- Kunci akun setelah 5x salah PIN
  for i in 1..5 loop perform pos_login(dev_a, kasir_id, '0000'); end loop;
  r := pos_login(dev_a, kasir_id, '2222');
  assert r->>'error' like 'Akun terkunci%', 'akun harus terkunci';

  -- Kunci email setelah 5x salah password
  for i in 1..5 loop perform pos_device_activate('b@uji.com', 'salah', ''); end loop;
  r := pos_device_activate('b@uji.com', 'passwordB1', '');
  assert r->>'error' like 'Akun terkunci%', 'akun email harus terkunci: ' || r::text;

  -- Ganti password owner A
  r := pos_account_update(owner_tok, 'salah', '', 'passwordBaru1');
  assert r->>'ok' = 'false', 'ganti password dengan password lama salah harus ditolak';
  r := pos_account_update(owner_tok, 'passwordA1', '', 'passwordBaru1');
  assert r->>'ok' = 'true', 'ganti password';
  assert pos_device_activate('ownera@uji.com', 'passwordBaru1', 'HP owner')->>'device_token' is not null, 'login password baru';

  -- Logout mencabut sesi
  perform pos_logout(owner_tok);
  denied := false;
  begin perform pos_me(owner_tok); exception when others then denied := true; end;
  assert denied, 'sesi harus dicabut setelah logout';

  -- Impor menu: owner login lagi
  owner_tok := pos_login(dev_a, owner_id, '111111')->>'token';
  r := pos_menu_import(owner_tok,
    '[{"name":"Ayam","unit":"potong","min_stock":5},{"name":"beras","unit":"gram"}]',
    '[{"name":"Ayam Goreng","category":"Makanan","price":18000,"recipe":[{"ingredient":"Ayam","qty":1},{"ingredient":"Beras","qty":150}]},
      {"name":"nasi goreng","category":"","price":22000,"recipe":null}]');
  assert (r->>'menu_baru')::int = 1 and (r->>'menu_diperbarui')::int = 1 and (r->>'harga_berubah')::int = 1, 'impor menu salah: ' || r::text;
  assert (r->>'bahan_baru')::int = 1 and (r->>'bahan_diperbarui')::int = 1, 'impor bahan salah: ' || r::text;
  r := pos_menu_list(owner_tok);
  assert (select jsonb_array_length(e->'recipe') from jsonb_array_elements(r) e where e->>'name' = 'Nasi Goreng') = 2, 'resep lama harus tetap jika kolom resep kosong';
  assert (select (e->>'price')::int from jsonb_array_elements(r) e where e->>'name' = 'Nasi Goreng') = 22000, 'harga baru';
  denied := false;
  begin perform pos_menu_import(owner_tok, '[]', '[{"name":"X","price":1000,"recipe":[{"ingredient":"Tidak Ada","qty":1}]}]');
  exception when others then denied := true; end;
  assert denied, 'bahan resep tak dikenal harus ditolak';
  assert not exists (select 1 from jsonb_array_elements(pos_menu_list(owner_tok)) e where e->>'name' = 'X'), 'impor gagal harus batal semua';
  -- Impor di resto B dengan nama menu yang sama tidak mengubah menu A
  r := pos_menu_import(b_tok, '[]', '[{"name":"Nasi Goreng","price":1,"recipe":null}]');
  assert (r->>'menu_baru')::int = 1, 'impor B harus jadi menu baru di B';
  assert (select (e->>'price')::int from jsonb_array_elements(pos_menu_list(owner_tok)) e where e->>'name' = 'Nasi Goreng') = 22000, 'impor B mengubah menu A';

  -- Masa langganan habis: resto terkunci, data tetap ada
  perform pos_admin_restaurant_save(admin_tok, rid_a, 'aktif', current_date - 1, 'telat bayar');
  denied := false; begin perform pos_me(owner_tok); exception when others then denied := sqlerrm like 'RESTO_NONAKTIF%Masa langganan%'; end;
  assert denied, 'resto yang habis masa langganan harus terkunci';
  r := pos_staff_list(dev_a);
  assert r->>'blocked' like 'Masa langganan%', 'layar login harus menampilkan alasan terkunci';
  perform pos_admin_restaurant_save(admin_tok, rid_a, 'aktif', current_date + 30, 'sudah bayar');
  assert (pos_me(owner_tok)->'staff'->>'name') = 'Owner A', 'setelah diperpanjang bisa dipakai lagi';
  perform pos_admin_restaurant_save(admin_tok, rid_b, 'nonaktif', null, '');
  denied := false; begin perform pos_me(b_tok); exception when others then denied := sqlerrm like 'RESTO_NONAKTIF%'; end;
  assert denied, 'resto nonaktif harus terkunci';

  -- Reset password owner oleh admin
  perform pos_admin_reset_password(admin_tok, rid_b, 'resetan123');
  assert pos_device_activate('b@uji.com', 'resetan123', 'x')->>'device_token' is not null, 'reset password admin membuka kunci';

  r := pos_admin_overview(admin_tok);
  assert jsonb_array_length(r->'restaurants') = 2, 'admin melihat 2 resto';
  assert (select (e->>'orders_30d')::int from jsonb_array_elements(r->'restaurants') e where e->>'name' = 'Warung A') = 2, 'jumlah order A di admin';

  -- Bukan admin tidak bisa buka panel admin
  r := pos_admin_login('ownera@uji.com', 'passwordBaru1');
  assert r->>'ok' = 'false', 'owner biasa tidak boleh login admin';
  denied := false; begin perform pos_admin_overview(owner_tok); exception when others then denied := true; end;
  assert denied, 'token pegawai tidak boleh dipakai di admin';

  raise notice 'SEMUA UJI LULUS';
end $$;

reset role;
-- Log audit tidak bisa dihapus bahkan oleh admin database lewat SQL biasa
do $$ begin
  begin delete from pos.audit_log; raise exception 'GAGAL: log bisa dihapus';
  exception when raise_exception then
    if sqlerrm like 'GAGAL%' then raise; end if;
  end;
  raise notice 'Log audit terkunci: OK';
end $$;

-- Foreign key gabungan: data satu resto tidak bisa menunjuk data resto lain, bahkan lewat SQL langsung
do $$
declare v_a uuid; v_b uuid;
begin
  select id into v_a from pos.restaurants where name = 'Warung A';
  select id into v_b from pos.restaurants where name = 'Resto B';
  begin
    insert into pos.recipes (restaurant_id, menu_item_id, ingredient_id, qty)
    values (v_b, (select id from pos.menu_items where restaurant_id = v_b limit 1),
                 (select id from pos.ingredients where restaurant_id = v_a limit 1), 1);
    raise exception 'GAGAL: resep B bisa memakai bahan A';
  exception when foreign_key_violation then null;
  end;
  raise notice 'Foreign key antar resto: OK';
end $$;
