-- Uji alur lengkap. Jalankan di database UJI (bukan produksi):
--   psql -v ON_ERROR_STOP=1 -f supabase/schema.sql -f supabase/tests/flow_test.sql
select pos.create_owner('Owner Uji', '111111');

set role anon;

do $$
declare
  r jsonb; owner_tok text; kasir_tok text; kasir_id uuid; owner_id uuid;
  beras uuid; telur uuid; nasgor uuid; teh uuid; o1 jsonb; o2 jsonb; o3 jsonb; i int;
  denied boolean;
begin
  -- Anon tidak bisa baca tabel langsung
  begin
    perform * from pos.staff;
    raise exception 'GAGAL: anon bisa baca pos.staff';
  exception when insufficient_privilege then null;
  end;

  r := pos_staff_list();
  owner_id := (r->'staff'->0->>'id')::uuid;
  r := pos_login(owner_id, '000000');
  assert r->>'ok' = 'false', 'PIN salah harus ditolak';
  r := pos_login(owner_id, '111111');
  owner_tok := r->>'token';
  assert owner_tok is not null, 'login owner gagal';

  r := pos_staff_save(owner_tok, null, 'Budi', 'kasir', '2222', true);
  kasir_id := (r->>'id')::uuid;
  kasir_tok := pos_login(kasir_id, '2222')->>'token';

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
  r := pos_purchase_create(kasir_tok, 'Pasar', 'laci', '', null, jsonb_build_array(
    jsonb_build_object('ingredient_id', beras, 'qty', 5000, 'unit_price', 14),
    jsonb_build_object('ingredient_id', telur, 'qty', 30, 'unit_price', 2000)));
  assert (r->>'total')::bigint = 130000, 'total belanja salah: ' || r::text;

  o1 := pos_order_create(kasir_tok, 'Meja 1', jsonb_build_array(
    jsonb_build_object('menu_item_id', nasgor, 'qty', 2, 'note', 'pedas'),
    jsonb_build_object('menu_item_id', teh, 'qty', 2)));
  assert (o1->>'total')::bigint = 50000, 'total order salah';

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
  assert (r->>'print_no')::int = 1, 'struk pertama';
  r := pos_receipt(kasir_tok, (o1->>'id')::uuid);
  assert (r->>'print_no')::int = 2, 'struk ulang';

  -- Order 2 QRIS, order 3 dibatalkan
  o2 := pos_order_create(kasir_tok, 'Bungkus', jsonb_build_array(jsonb_build_object('menu_item_id', nasgor, 'qty', 1)));
  perform pos_order_pay(kasir_tok, (o2->>'id')::uuid, 'qris', null, 'ref123');
  o3 := pos_order_create(kasir_tok, 'Meja 3', jsonb_build_array(jsonb_build_object('menu_item_id', teh, 'qty', 1)));
  r := pos_order_void(kasir_tok, (o3->>'id')::uuid, 'pelanggan pergi', '111111');
  assert r->>'status' = 'void', 'order 3 harus void';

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
  assert (r->0->>'expected')::bigint = 105000, 'kas seharusnya salah: ' || (r->0)::text;
  assert (r->0->>'diff')::bigint = -5000, 'selisih salah';

  r := pos_report_summary(owner_tok, current_date - 1, current_date + 1);
  assert (r->'sales'->>'total')::bigint = 65000, 'total penjualan salah: ' || r::text;
  assert (r->'by_method'->>'qris')::bigint = 20000, 'qris salah';
  assert (r->>'reprints')::int = 1, 'cetak ulang salah';
  assert (r->>'failed_logins')::int = 2, 'gagal login/persetujuan salah: ' || (r->>'failed_logins');

  r := pos_report_stock(owner_tok, current_date - 1, current_date + 1);
  assert (select (e->>'opname')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Telur') = -2, 'selisih opname telur salah';
  assert (select (e->>'opname_value')::numeric from jsonb_array_elements(r) e where e->>'name' = 'Telur') = -4000, 'nilai selisih salah';

  -- Kasir tidak boleh lihat laporan
  denied := false;
  begin perform pos_report_summary(kasir_tok, current_date, current_date);
  exception when others then denied := true; end;
  assert denied, 'kasir bisa lihat laporan';

  -- Kunci akun setelah 5x salah PIN
  for i in 1..5 loop perform pos_login(kasir_id, '0000'); end loop;
  r := pos_login(kasir_id, '2222');
  assert r->>'error' like 'Akun terkunci%', 'akun harus terkunci';

  -- Logout mencabut sesi
  perform pos_logout(owner_tok);
  denied := false;
  begin perform pos_me(owner_tok); exception when others then denied := true; end;
  assert denied, 'sesi harus dicabut setelah logout';

  -- Impor menu: owner login lagi
  owner_tok := pos_login(owner_id, '111111')->>'token';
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
