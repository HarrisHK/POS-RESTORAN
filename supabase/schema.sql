-- =====================================================================
-- POS Restoran - skema database Supabase (versi multi-resto)
--
-- Cara pakai: buka Supabase > SQL Editor, tempel seluruh file ini, Run.
-- File ini aman dijalankan berulang kali. Database versi lama (satu resto)
-- otomatis dipindah menjadi resto pertama, tanpa ada data yang hilang.
--
-- Setelah Run pertama kali, buat akun admin (ganti email dan password):
--   select pos.setup_admin('email@anda.com', 'password-minimal-8');
--
-- Desain keamanan:
--   * Semua tabel ada di schema "pos" yang TIDAK dibuka ke API publik.
--   * Aplikasi hanya bisa memanggil fungsi public.pos_* (RPC).
--   * Setiap baris data punya restaurant_id. Fungsi selalu menyaring data
--     dengan resto milik sesi yang login, dan foreign key gabungan
--     (restaurant_id, id) membuat data satu resto tidak bisa menunjuk ke
--     data resto lain sama sekali.
--   * Perangkat (tablet/HP kasir) harus diaktifkan owner dengan email dan
--     password. Tanpa perangkat aktif, daftar pegawai tidak bisa dilihat.
--   * Tidak ada fungsi untuk menghapus order, item, belanja, atau log.
--     Pembatalan (void) dan diskon wajib PIN owner.
--   * Log audit dan mutasi stok dikunci trigger: tidak bisa diubah/dihapus.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists pos;
revoke all on schema pos from public;

-- Hapus semua fungsi API lama dulu, supaya tidak ada versi lama (tanpa
-- pemisahan resto) yang masih bisa dipanggil. Semuanya dibuat ulang di bawah.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'pos\_%' loop
    execute format('drop function %s', f.sig);
  end loop;
end $$;

-- Resto yang sedang dilayani di transaksi ini (diisi saat sesi diperiksa).
create or replace function pos.rid() returns uuid language plpgsql stable as $$
declare v text := current_setting('pos.rid', true);
begin
  if v is null or v = '' then raise exception 'Konteks restoran tidak ada'; end if;
  return v::uuid;
end $$;

create or replace function pos.rid_or_null() returns uuid language sql stable as $$
  select nullif(current_setting('pos.rid', true), '')::uuid
$$;

create or replace function pos.set_rid(p_rid uuid) returns void language sql as $$
  select set_config('pos.rid', p_rid::text, true);
$$;

-- ---------------------------------------------------------------------
-- Tabel platform: resto, akun owner/admin, perangkat
-- ---------------------------------------------------------------------

create table if not exists pos.restaurants (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  address text not null default '',
  phone text not null default '',
  receipt_footer text not null default 'Terima kasih atas kunjungan Anda',
  timezone text not null default 'Asia/Jakarta',
  status text not null default 'menunggu' check (status in ('menunggu', 'aktif', 'nonaktif')),
  active_until date,            -- kosong = tanpa batas
  admin_note text not null default '',
  order_seq bigint not null default 0,  -- nomor order terakhir resto ini
  created_at timestamptz not null default now()
);

create table if not exists pos.accounts (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid references pos.restaurants(id),  -- kosong untuk akun admin saja
  email text not null,
  name text not null default '',
  password_hash text not null,
  is_admin boolean not null default false,
  failed_attempts int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists accounts_email on pos.accounts (lower(email));

create table if not exists pos.devices (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  token_hash text not null unique,
  name text not null default '',
  activated_by uuid references pos.accounts(id),
  created_at timestamptz not null default now(),
  last_seen_at timestamptz,
  revoked_at timestamptz
);

create table if not exists pos.admin_sessions (
  token_hash text primary key,
  account_id uuid not null references pos.accounts(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz
);

create table if not exists pos.platform (
  id int primary key default 1 check (id = 1),
  signup_mode text not null default 'persetujuan' check (signup_mode in ('persetujuan', 'trial')),
  trial_days int not null default 30 check (trial_days between 1 and 365)
);
insert into pos.platform (id) values (1) on conflict do nothing;

-- ---------------------------------------------------------------------
-- Tabel operasional (setiap baris milik satu resto)
-- ---------------------------------------------------------------------

create table if not exists pos.staff (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  name text not null,
  role text not null check (role in ('owner', 'kasir')),
  pin_hash text not null,
  active boolean not null default true,
  failed_attempts int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists pos.sessions (
  token_hash text primary key,
  staff_id uuid not null references pos.staff(id),
  device_id uuid references pos.devices(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz
);

create table if not exists pos.menu_items (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  name text not null,
  category text not null default 'Lainnya',
  price bigint not null check (price >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists pos.ingredients (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  name text not null,
  unit text not null,
  stock numeric(14, 3) not null default 0,
  min_stock numeric(14, 3) not null default 0,
  last_price numeric(14, 2) not null default 0,  -- harga beli terakhir per satuan
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists pos.recipes (
  restaurant_id uuid not null references pos.restaurants(id),
  menu_item_id uuid not null references pos.menu_items(id),
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null check (qty > 0),
  primary key (menu_item_id, ingredient_id)
);

create table if not exists pos.shifts (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  opened_by uuid not null references pos.staff(id),
  opened_at timestamptz not null default now(),
  opening_cash bigint not null check (opening_cash >= 0),
  closed_by uuid references pos.staff(id),
  closed_at timestamptz,
  counted_cash bigint,
  expected_cash bigint,
  note text
);

create table if not exists pos.orders (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  no bigint not null,
  label text not null default '',
  status text not null default 'open' check (status in ('open', 'paid', 'void')),
  shift_id uuid not null references pos.shifts(id),
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default now(),
  discount bigint not null default 0 check (discount >= 0),
  discount_reason text,
  discount_by uuid references pos.staff(id),
  discount_approved_by uuid references pos.staff(id),
  total bigint,
  payment_method text check (payment_method in ('tunai', 'qris', 'transfer', 'debit')),
  amount_received bigint,
  payment_ref text,
  paid_at timestamptz,
  paid_by uuid references pos.staff(id),
  paid_shift_id uuid references pos.shifts(id),
  receipt_prints int not null default 0,
  void_reason text,
  voided_by uuid references pos.staff(id),
  void_approved_by uuid references pos.staff(id),
  voided_at timestamptz
);

create table if not exists pos.order_items (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  order_id uuid not null references pos.orders(id),
  menu_item_id uuid not null references pos.menu_items(id),
  name text not null,
  price bigint not null,
  qty int not null check (qty > 0),
  note text not null default '',
  -- active = dipesan; void = dibatalkan setelah dikirim ke dapur (PIN owner);
  -- removed = dihapus saat masih draf (belum dikirim ke dapur)
  status text not null default 'active',
  ticket_no int,               -- nomor tiket dapur; kosong = masih draf, belum dikirim ke dapur
  served_at timestamptz,
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default clock_timestamp(),
  void_reason text,
  voided_by uuid references pos.staff(id),
  void_approved_by uuid references pos.staff(id),
  voided_at timestamptz
);
create index if not exists order_items_order on pos.order_items (order_id);

create table if not exists pos.cash_movements (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  shift_id uuid not null references pos.shifts(id),
  kind text not null check (kind in ('masuk', 'keluar')),
  amount bigint not null check (amount > 0),
  reason text not null,
  ref_type text,
  ref_id uuid,
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default now()
);

create table if not exists pos.purchases (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  supplier text not null default '',
  source text not null check (source in ('laci', 'owner')),  -- uang dari laci kas atau dari owner
  shift_id uuid references pos.shifts(id),
  note text not null default '',
  photo text,                  -- foto nota (data URL JPEG terkompresi)
  total bigint not null,
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default now()
);

create table if not exists pos.purchase_items (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references pos.restaurants(id),
  purchase_id uuid not null references pos.purchases(id),
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null check (qty > 0),
  unit_price numeric(14, 2) not null check (unit_price >= 0),
  subtotal bigint not null
);

create table if not exists pos.stock_movements (
  id bigserial primary key,
  restaurant_id uuid not null references pos.restaurants(id),
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null,  -- positif = masuk, negatif = keluar
  kind text not null check (kind in ('belanja', 'penjualan', 'rusak', 'opname')),
  ref_id uuid,
  note text not null default '',
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default now()
);

create table if not exists pos.audit_log (
  id bigserial primary key,
  restaurant_id uuid references pos.restaurants(id),  -- kosong untuk kejadian tingkat platform
  at timestamptz not null default now(),
  staff_id uuid references pos.staff(id),
  action text not null,
  entity text,
  entity_id text,
  details jsonb not null default '{}'
);

-- Log audit dan mutasi stok tidak boleh diubah atau dihapus.
create or replace function pos.forbid_change() returns trigger language plpgsql as $$
begin
  raise exception 'Data ini tidak boleh diubah atau dihapus';
end $$;

-- ---------------------------------------------------------------------
-- Pindah dari versi lama (satu resto) ke multi-resto.
-- Hanya berjalan sekali, jika tabel lama pos.settings masih ada.
-- Semua data lama menjadi milik resto pertama. Tidak ada data yang dihapus.
-- ---------------------------------------------------------------------

do $$
declare
  v_rid uuid; t text;
  v_tables text[] := array['staff', 'menu_items', 'ingredients', 'recipes', 'shifts', 'orders', 'order_items',
                           'cash_movements', 'purchases', 'purchase_items', 'stock_movements', 'audit_log'];
begin
  if to_regclass('pos.settings') is null then return; end if;

  foreach t in array v_tables loop
    execute format('alter table pos.%I add column if not exists restaurant_id uuid references pos.restaurants(id)', t);
  end loop;
  alter table pos.sessions add column if not exists device_id uuid references pos.devices(id);

  if exists (select 1 from pos.staff) then
    insert into pos.restaurants (name, address, phone, receipt_footer, timezone, status, active_until, admin_note)
    select name, address, phone, receipt_footer, timezone, 'aktif', null, 'Resto pertama (dipindah dari versi satu resto)'
    from pos.settings where id = 1
    returning id into v_rid;

    -- Log audit dan mutasi stok dikunci; buka sebentar hanya untuk mengisi restaurant_id.
    alter table pos.audit_log disable trigger audit_log_lock;
    alter table pos.stock_movements disable trigger stock_movements_lock;
    foreach t in array v_tables loop
      execute format('update pos.%I set restaurant_id = $1 where restaurant_id is null', t) using v_rid;
    end loop;
    alter table pos.audit_log enable trigger audit_log_lock;
    alter table pos.stock_movements enable trigger stock_movements_lock;

    update pos.restaurants set order_seq = coalesce((select max(no) from pos.orders), 0) where id = v_rid;
    insert into pos.audit_log (restaurant_id, action, details)
    values (v_rid, 'migrasi_multi_resto', jsonb_build_object(
      'order', (select count(*) from pos.orders), 'pegawai', (select count(*) from pos.staff),
      'menu', (select count(*) from pos.menu_items)));
  end if;

  -- Sesi login lama dicabut: setiap tablet perlu diaktifkan sekali oleh owner.
  update pos.sessions set revoked_at = now() where revoked_at is null;

  -- Nomor order sekarang per resto, bukan satu urutan global.
  alter table pos.orders alter column no drop default;
  alter table pos.orders drop constraint if exists orders_no_key;
  drop sequence if exists pos.orders_no_seq;

  drop table pos.settings;
end $$;

-- ---------------------------------------------------------------------
-- Aturan dan index (aman dijalankan berulang)
-- ---------------------------------------------------------------------

create or replace function pos.add_constraint(p_table regclass, p_name text, p_def text) returns void
language plpgsql as $$
begin
  if not exists (select 1 from pg_constraint where conrelid = p_table and conname = p_name) then
    execute format('alter table %s add constraint %I %s', p_table, p_name, p_def);
  end if;
end $$;

-- Data di tabel-tabel ini selalu otomatis milik resto yang sedang login.
do $$
declare t text;
begin
  foreach t in array array['staff', 'menu_items', 'ingredients', 'recipes', 'shifts', 'orders', 'order_items',
                           'cash_movements', 'purchases', 'purchase_items', 'stock_movements'] loop
    execute format('alter table pos.%I alter column restaurant_id set default pos.rid()', t);
    execute format('alter table pos.%I alter column restaurant_id set not null', t);
  end loop;
  alter table pos.audit_log alter column restaurant_id set default pos.rid_or_null();
end $$;

-- Item order: draf yang dihapus sebelum dikirim ke dapur berstatus 'removed'.
alter table pos.order_items drop constraint if exists order_items_status_check;
select pos.add_constraint('pos.order_items', 'order_items_status_check2', 'check (status in (''active'', ''void'', ''removed''))');

-- Satu id hanya bisa dirujuk bersama resto pemiliknya.
select pos.add_constraint('pos.staff', 'staff_rid_id', 'unique (restaurant_id, id)');
select pos.add_constraint('pos.menu_items', 'menu_items_rid_id', 'unique (restaurant_id, id)');
select pos.add_constraint('pos.ingredients', 'ingredients_rid_id', 'unique (restaurant_id, id)');
select pos.add_constraint('pos.shifts', 'shifts_rid_id', 'unique (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_id', 'unique (restaurant_id, id)');
select pos.add_constraint('pos.purchases', 'purchases_rid_id', 'unique (restaurant_id, id)');

select pos.add_constraint('pos.recipes', 'recipes_rid_menu', 'foreign key (restaurant_id, menu_item_id) references pos.menu_items (restaurant_id, id)');
select pos.add_constraint('pos.recipes', 'recipes_rid_ingredient', 'foreign key (restaurant_id, ingredient_id) references pos.ingredients (restaurant_id, id)');
select pos.add_constraint('pos.shifts', 'shifts_rid_opened_by', 'foreign key (restaurant_id, opened_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.shifts', 'shifts_rid_closed_by', 'foreign key (restaurant_id, closed_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_shift', 'foreign key (restaurant_id, shift_id) references pos.shifts (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_paid_shift', 'foreign key (restaurant_id, paid_shift_id) references pos.shifts (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_created_by', 'foreign key (restaurant_id, created_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_paid_by', 'foreign key (restaurant_id, paid_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_void_approved_by', 'foreign key (restaurant_id, void_approved_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.orders', 'orders_rid_discount_approved_by', 'foreign key (restaurant_id, discount_approved_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.order_items', 'order_items_rid_order', 'foreign key (restaurant_id, order_id) references pos.orders (restaurant_id, id)');
select pos.add_constraint('pos.order_items', 'order_items_rid_menu', 'foreign key (restaurant_id, menu_item_id) references pos.menu_items (restaurant_id, id)');
select pos.add_constraint('pos.order_items', 'order_items_rid_created_by', 'foreign key (restaurant_id, created_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.order_items', 'order_items_rid_void_approved_by', 'foreign key (restaurant_id, void_approved_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.cash_movements', 'cash_movements_rid_shift', 'foreign key (restaurant_id, shift_id) references pos.shifts (restaurant_id, id)');
select pos.add_constraint('pos.cash_movements', 'cash_movements_rid_created_by', 'foreign key (restaurant_id, created_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.purchases', 'purchases_rid_shift', 'foreign key (restaurant_id, shift_id) references pos.shifts (restaurant_id, id)');
select pos.add_constraint('pos.purchases', 'purchases_rid_created_by', 'foreign key (restaurant_id, created_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.purchase_items', 'purchase_items_rid_purchase', 'foreign key (restaurant_id, purchase_id) references pos.purchases (restaurant_id, id)');
select pos.add_constraint('pos.purchase_items', 'purchase_items_rid_ingredient', 'foreign key (restaurant_id, ingredient_id) references pos.ingredients (restaurant_id, id)');
select pos.add_constraint('pos.stock_movements', 'stock_movements_rid_ingredient', 'foreign key (restaurant_id, ingredient_id) references pos.ingredients (restaurant_id, id)');
select pos.add_constraint('pos.stock_movements', 'stock_movements_rid_created_by', 'foreign key (restaurant_id, created_by) references pos.staff (restaurant_id, id)');
select pos.add_constraint('pos.audit_log', 'audit_log_rid_staff', 'foreign key (restaurant_id, staff_id) references pos.staff (restaurant_id, id)');

drop index if exists pos.staff_name_active;
drop index if exists pos.one_open_shift;
create unique index if not exists staff_name_active_rid on pos.staff (restaurant_id, lower(name)) where active;
-- Satu laci kas per resto: hanya boleh satu shift terbuka per resto.
create unique index if not exists one_open_shift_rid on pos.shifts (restaurant_id) where closed_at is null;
create unique index if not exists orders_rid_no on pos.orders (restaurant_id, no);
create index if not exists orders_rid_created on pos.orders (restaurant_id, created_at);
create index if not exists orders_rid_paid on pos.orders (restaurant_id, paid_at);
create index if not exists purchases_rid_created on pos.purchases (restaurant_id, created_at);
create index if not exists stock_movements_rid_created on pos.stock_movements (restaurant_id, created_at);
create index if not exists audit_log_rid_at on pos.audit_log (restaurant_id, at);
create index if not exists staff_rid on pos.staff (restaurant_id);
create index if not exists menu_items_rid on pos.menu_items (restaurant_id);
create index if not exists ingredients_rid on pos.ingredients (restaurant_id);
create index if not exists devices_rid on pos.devices (restaurant_id);
create index if not exists accounts_rid on pos.accounts (restaurant_id);

do $$
declare t text;
begin
  foreach t in array array['restaurants', 'accounts', 'devices', 'admin_sessions', 'platform', 'staff', 'sessions',
                           'menu_items', 'ingredients', 'recipes', 'shifts', 'orders', 'order_items', 'cash_movements',
                           'purchases', 'purchase_items', 'stock_movements', 'audit_log'] loop
    execute format('alter table pos.%I enable row level security', t);
  end loop;
end $$;

drop trigger if exists audit_log_lock on pos.audit_log;
create trigger audit_log_lock before update or delete on pos.audit_log
  for each row execute function pos.forbid_change();
drop trigger if exists stock_movements_lock on pos.stock_movements;
create trigger stock_movements_lock before update or delete on pos.stock_movements
  for each row execute function pos.forbid_change();

-- ---------------------------------------------------------------------
-- Fungsi bantu (internal, tidak bisa dipanggil dari aplikasi)
-- ---------------------------------------------------------------------

drop function if exists pos.create_owner(text, text);

create or replace function pos.tz() returns text language sql stable as $$
  select coalesce((select timezone from pos.restaurants where id = pos.rid_or_null()), 'Asia/Jakarta')
$$;

create or replace function pos.day_start(d date) returns timestamptz language sql stable as $$
  select (d::timestamp) at time zone pos.tz()
$$;

create or replace function pos.day_end(d date) returns timestamptz language sql stable as $$
  select ((d + 1)::timestamp) at time zone pos.tz()
$$;

create or replace function pos.today() returns date language sql stable as $$
  select (now() at time zone pos.tz())::date
$$;

drop function if exists pos.log(uuid, text, text, text, jsonb);
create or replace function pos.log(p_staff uuid, p_action text, p_entity text, p_entity_id text,
  p_details jsonb default '{}', p_rid uuid default null)
returns void language sql as $$
  insert into pos.audit_log (restaurant_id, staff_id, action, entity, entity_id, details)
  values (coalesce(p_rid, pos.rid_or_null()), p_staff, p_action, p_entity, p_entity_id, coalesce(p_details, '{}'));
$$;

create or replace function pos.check_pin_format(p_pin text) returns void language plpgsql as $$
begin
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then
    raise exception 'PIN harus 4 sampai 6 angka';
  end if;
end $$;

create or replace function pos.check_password_format(p_password text) returns void language plpgsql as $$
begin
  if p_password is null or length(p_password) < 8 then
    raise exception 'Password minimal 8 karakter';
  end if;
end $$;

create or replace function pos.norm_email(p_email text) returns text language plpgsql immutable as $$
declare v text := lower(trim(coalesce(p_email, '')));
begin
  if v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Format email tidak valid'; end if;
  return v;
end $$;

create or replace function pos.new_token() returns text language sql volatile
set search_path = pos, extensions, public as $$
  select encode(gen_random_bytes(32), 'hex')
$$;

create or replace function pos.hash_token(p_token text) returns text language sql immutable
set search_path = pos, extensions, public as $$
  select encode(digest(coalesce(p_token, ''), 'sha256'), 'hex')
$$;

-- Alasan resto tidak bisa dipakai, atau null jika bisa dipakai.
create or replace function pos.restaurant_block(p_rid uuid) returns text language plpgsql stable as $$
declare r pos.restaurants;
begin
  select * into r from pos.restaurants where id = p_rid;
  if not found then return 'Restoran tidak ditemukan'; end if;
  if r.status = 'menunggu' then return 'Pendaftaran restoran ini masih menunggu persetujuan admin.'; end if;
  if r.status = 'nonaktif' then return 'Restoran ini sedang dinonaktifkan. Hubungi admin aplikasi.'; end if;
  if r.active_until is not null and r.active_until < (now() at time zone r.timezone)::date then
    return 'Masa langganan berakhir tanggal ' || to_char(r.active_until, 'DD-MM-YYYY')
      || '. Hubungi admin aplikasi untuk memperpanjang. Data Anda tetap tersimpan.';
  end if;
  return null;
end $$;

create or replace function pos.restaurant_json(p_rid uuid) returns jsonb language sql stable as $$
  select jsonb_build_object('id', r.id, 'name', r.name, 'address', r.address, 'phone', r.phone,
    'receipt_footer', r.receipt_footer, 'timezone', r.timezone, 'status', r.status, 'active_until', r.active_until,
    'days_left', case when r.active_until is null then null
                      else r.active_until - (now() at time zone r.timezone)::date end)
  from pos.restaurants r where r.id = p_rid
$$;

-- Periksa token perangkat. Mengisi konteks resto.
create or replace function pos.device(p_device text) returns pos.devices
language plpgsql security definer set search_path = pos, extensions, public as $$
declare d pos.devices;
begin
  select * into d from pos.devices where token_hash = pos.hash_token(p_device) and revoked_at is null;
  if not found then
    raise exception 'PERANGKAT_TIDAK_DIKENAL: Perangkat ini belum diaktifkan atau sudah dicabut owner';
  end if;
  perform pos.set_rid(d.restaurant_id);
  if d.last_seen_at is null or d.last_seen_at < now() - interval '10 minutes' then
    update pos.devices set last_seen_at = now() where id = d.id;
  end if;
  return d;
end $$;

-- Validasi token sesi pegawai. Mengembalikan data pegawai yang login dan
-- mengisi konteks resto, sehingga semua query berikutnya hanya untuk resto itu.
create or replace function pos.auth(p_token text) returns pos.staff
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_block text;
begin
  select st.* into s
  from pos.sessions se
  join pos.staff st on st.id = se.staff_id
  join pos.devices d on d.id = se.device_id
  where se.token_hash = pos.hash_token(p_token)
    and se.revoked_at is null and se.expires_at > now() and st.active
    and d.revoked_at is null and d.restaurant_id = st.restaurant_id;
  if not found then
    raise exception 'SESI_HABIS: Sesi login habis, silakan login ulang';
  end if;
  perform pos.set_rid(s.restaurant_id);
  v_block := pos.restaurant_block(s.restaurant_id);
  if v_block is not null then raise exception 'RESTO_NONAKTIF: %', v_block; end if;
  return s;
end $$;

create or replace function pos.require_owner(s pos.staff) returns void language plpgsql as $$
begin
  if s.role <> 'owner' then
    raise exception 'Hanya owner yang boleh melakukan ini';
  end if;
end $$;

create or replace function pos.open_shift() returns pos.shifts language sql stable as $$
  select * from pos.shifts where restaurant_id = pos.rid() and closed_at is null limit 1
$$;

-- Persetujuan owner dengan PIN. Mengembalikan id owner, atau null jika salah.
-- Kegagalan dicatat; 5 kali gagal dalam 15 menit mengunci persetujuan (per resto).
create or replace function pos.approval_locked() returns boolean language sql stable as $$
  select count(*) >= 5 from pos.audit_log
  where restaurant_id = pos.rid() and action = 'persetujuan_gagal' and at > now() - interval '15 minutes'
$$;

create or replace function pos.approve(p_pin text, p_requester uuid, p_what text) returns uuid
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_owner uuid;
begin
  select id into v_owner from pos.staff
  where restaurant_id = pos.rid() and role = 'owner' and active
    and p_pin is not null and pin_hash = crypt(p_pin, pin_hash)
  limit 1;
  if v_owner is null then
    perform pos.log(p_requester, 'persetujuan_gagal', null, null, jsonb_build_object('untuk', p_what));
  end if;
  return v_owner;
end $$;

-- Cek email + password akun. Gagal 5 kali mengunci akun 15 menit.
-- Tidak memakai exception supaya hitungan gagal tetap tersimpan.
create or replace function pos.account_verify(p_email text, p_password text, out a pos.accounts, out err text)
language plpgsql security definer set search_path = pos, extensions, public as $$
begin
  select * into a from pos.accounts where lower(email) = lower(trim(coalesce(p_email, ''))) for update;
  if a.id is null then err := 'Email atau password salah'; return; end if;
  if a.locked_until is not null and a.locked_until > now() then
    err := 'Akun terkunci 15 menit karena salah password 5 kali. Coba lagi nanti.';
    a := null; return;
  end if;
  if p_password is null or a.password_hash <> crypt(p_password, a.password_hash) then
    update pos.accounts set
      failed_attempts = case when failed_attempts + 1 >= 5 then 0 else failed_attempts + 1 end,
      locked_until = case when failed_attempts + 1 >= 5 then now() + interval '15 minutes' else locked_until end
    where id = a.id;
    if a.restaurant_id is not null then
      perform pos.log(null, 'login_email_gagal', 'account', a.id::text, jsonb_build_object('email', a.email), a.restaurant_id);
    end if;
    err := 'Email atau password salah';
    a := null; return;
  end if;
  update pos.accounts set failed_attempts = 0, locked_until = null where id = a.id;
end $$;

create or replace function pos.create_device(p_rid uuid, p_name text, p_account uuid) returns text
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_token text := pos.new_token(); v_id uuid;
begin
  insert into pos.devices (restaurant_id, token_hash, name, activated_by)
  values (p_rid, pos.hash_token(v_token), left(coalesce(nullif(trim(p_name), ''), 'Perangkat'), 60), p_account)
  returning id into v_id;
  perform pos.log(null, 'perangkat_aktif', 'device', v_id::text, jsonb_build_object('nama', p_name), p_rid);
  return v_token;
end $$;

-- Akun admin aplikasi (untuk Anda sebagai pemilik aplikasi). Jalankan di SQL Editor:
--   select pos.setup_admin('email@anda.com', 'password-minimal-8');
-- Jika email sudah ada, password-nya diganti (cara reset password admin).
-- Jika ada resto hasil pindahan versi lama yang belum punya akun owner,
-- akun ini sekaligus menjadi akun owner resto tersebut.
create or replace function pos.setup_admin(p_email text, p_password text, p_name text default 'Admin') returns text
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_email text := pos.norm_email(p_email); v_rid uuid; v_id uuid;
begin
  perform pos.check_password_format(p_password);
  select id into v_id from pos.accounts where lower(email) = v_email;
  if v_id is not null then
    update pos.accounts set password_hash = crypt(p_password, gen_salt('bf')), is_admin = true,
      failed_attempts = 0, locked_until = null where id = v_id;
    update pos.admin_sessions set revoked_at = now() where account_id = v_id and revoked_at is null;
    return 'Password admin diperbarui untuk ' || v_email;
  end if;
  select r.id into v_rid from pos.restaurants r
  where not exists (select 1 from pos.accounts a where a.restaurant_id = r.id)
  order by r.created_at limit 1;
  if (select count(*) from pos.restaurants r where not exists (select 1 from pos.accounts a where a.restaurant_id = r.id)) > 1 then
    v_rid := null;
  end if;
  insert into pos.accounts (restaurant_id, email, name, password_hash, is_admin)
  values (v_rid, v_email, coalesce(nullif(trim(p_name), ''), 'Admin'), crypt(p_password, gen_salt('bf')), true);
  if v_rid is not null then
    return 'Akun admin dibuat, sekaligus akun owner untuk resto "' || (select name from pos.restaurants where id = v_rid) || '"';
  end if;
  return 'Akun admin dibuat untuk ' || v_email;
end $$;

create or replace function pos.admin_auth(p_token text) returns pos.accounts
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts;
begin
  select ac.* into a from pos.admin_sessions se join pos.accounts ac on ac.id = se.account_id
  where se.token_hash = pos.hash_token(p_token) and se.revoked_at is null and se.expires_at > now() and ac.is_admin;
  if not found then raise exception 'ADMIN_SESI_HABIS: Sesi admin habis, silakan login ulang'; end if;
  return a;
end $$;

create or replace function pos.fail(p_msg text) returns jsonb language sql immutable as $$
  select jsonb_build_object('ok', false, 'error', p_msg)
$$;

create or replace function pos.order_subtotal(p_order uuid) returns bigint language sql stable as $$
  select coalesce(sum(price * qty), 0)::bigint from pos.order_items
  where restaurant_id = pos.rid() and order_id = p_order and status = 'active'
$$;

create or replace function pos.shift_expected(p_shift uuid) returns bigint language sql stable as $$
  select sh.opening_cash
    + coalesce((select sum(o.total) from pos.orders o
                where o.restaurant_id = sh.restaurant_id and o.paid_shift_id = sh.id
                  and o.payment_method = 'tunai' and o.status = 'paid'), 0)
    + coalesce((select sum(case when m.kind = 'masuk' then m.amount else -m.amount end)
                from pos.cash_movements m where m.restaurant_id = sh.restaurant_id and m.shift_id = sh.id), 0)
  from pos.shifts sh where sh.id = p_shift and sh.restaurant_id = pos.rid()
$$;

create or replace function pos.order_json(p_order uuid) returns jsonb language sql stable as $$
  select jsonb_build_object(
    'id', o.id, 'no', o.no, 'label', o.label, 'status', o.status,
    'created_at', o.created_at, 'created_by', cb.name,
    'subtotal', pos.order_subtotal(o.id),
    'discount', o.discount, 'discount_reason', o.discount_reason,
    'total', coalesce(o.total, pos.order_subtotal(o.id) - o.discount),
    'payment_method', o.payment_method, 'amount_received', o.amount_received,
    'payment_ref', o.payment_ref, 'paid_at', o.paid_at, 'paid_by', pb.name,
    'receipt_prints', o.receipt_prints,
    'void_reason', o.void_reason, 'voided_at', o.voided_at,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', i.id, 'menu_item_id', i.menu_item_id, 'name', i.name, 'price', i.price,
        'qty', i.qty, 'note', i.note, 'status', i.status, 'ticket_no', i.ticket_no,
        'served_at', i.served_at, 'void_reason', i.void_reason, 'created_at', i.created_at
      ) order by i.created_at, i.name)
      from pos.order_items i where i.restaurant_id = o.restaurant_id and i.order_id = o.id and i.status <> 'removed'), '[]'::jsonb),
    'pending', (select count(*) from pos.order_items i where i.restaurant_id = o.restaurant_id and i.order_id = o.id
                and i.status = 'active' and i.ticket_no is null)
  )
  from pos.orders o
  join pos.staff cb on cb.id = o.created_by
  left join pos.staff pb on pb.id = o.paid_by
  where o.id = p_order and o.restaurant_id = pos.rid()
$$;

-- Ambil order milik resto ini (dikunci untuk diubah), atau error.
create or replace function pos.get_order(p_order uuid) returns pos.orders
language plpgsql as $$
declare o pos.orders;
begin
  select * into o from pos.orders where id = p_order and restaurant_id = pos.rid() for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  return o;
end $$;

-- Tambah item ke order (dipakai saat buat order dan tambah item).
create or replace function pos.add_items(p_order uuid, p_items jsonb, p_staff uuid) returns int
language plpgsql security definer set search_path = pos, extensions, public as $$
declare it jsonb; m pos.menu_items; v_qty int; v_count int := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Order belum ada itemnya';
  end if;
  for it in select * from jsonb_array_elements(p_items) loop
    select * into m from pos.menu_items
    where id = (it->>'menu_item_id')::uuid and restaurant_id = pos.rid() and active;
    if not found then raise exception 'Menu tidak ditemukan atau tidak aktif'; end if;
    v_qty := (it->>'qty')::int;
    if v_qty is null or v_qty <= 0 or v_qty > 999 then raise exception 'Jumlah item tidak valid'; end if;
    insert into pos.order_items (order_id, menu_item_id, name, price, qty, note, created_by)
    values (p_order, m.id, m.name, m.price, v_qty, left(coalesce(it->>'note', ''), 200), p_staff);
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- ---------------------------------------------------------------------
-- API: pendaftaran resto, aktivasi perangkat, login dan sesi
-- ---------------------------------------------------------------------

create or replace function public.pos_signup(p_restaurant text, p_owner_name text, p_email text, p_password text,
  p_pin text, p_phone text, p_device_name text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_email text; pf pos.platform; v_rid uuid; v_acc uuid; v_staff uuid; v_token text;
begin
  if coalesce(trim(p_restaurant), '') = '' then raise exception 'Nama restoran wajib diisi'; end if;
  if coalesce(trim(p_owner_name), '') = '' then raise exception 'Nama owner wajib diisi'; end if;
  v_email := pos.norm_email(p_email);
  perform pos.check_password_format(p_password);
  perform pos.check_pin_format(p_pin);
  if (select count(*) from pos.restaurants where created_at > now() - interval '1 hour') >= 10 then
    return pos.fail('Terlalu banyak pendaftaran baru saat ini. Coba lagi 1 jam lagi.');
  end if;
  if exists (select 1 from pos.accounts where lower(email) = v_email) then
    return pos.fail('Email ini sudah terdaftar. Gunakan menu Aktifkan perangkat untuk masuk.');
  end if;
  select * into pf from pos.platform where id = 1;
  insert into pos.restaurants (name, phone, status, active_until)
  values (left(trim(p_restaurant), 80), left(coalesce(trim(p_phone), ''), 30),
          case when pf.signup_mode = 'trial' then 'aktif' else 'menunggu' end,
          case when pf.signup_mode = 'trial' then (now() at time zone 'Asia/Jakarta')::date + pf.trial_days end)
  returning id into v_rid;
  perform pos.set_rid(v_rid);
  insert into pos.accounts (restaurant_id, email, name, password_hash)
  values (v_rid, v_email, left(trim(p_owner_name), 60), crypt(p_password, gen_salt('bf'))) returning id into v_acc;
  insert into pos.staff (name, role, pin_hash) values (left(trim(p_owner_name), 60), 'owner', crypt(p_pin, gen_salt('bf')))
  returning id into v_staff;
  perform pos.log(v_staff, 'resto_daftar', 'restaurant', v_rid::text, jsonb_build_object(
    'nama', p_restaurant, 'email', v_email, 'mode', pf.signup_mode));
  v_token := pos.create_device(v_rid, p_device_name, v_acc);
  return jsonb_build_object('device_token', v_token, 'restaurant', pos.restaurant_json(v_rid),
    'blocked', pos.restaurant_block(v_rid));
end $$;

-- Owner mengaktifkan tablet/HP kasir dengan email + password (sekali per perangkat).
create or replace function public.pos_device_activate(p_email text, p_password text, p_device_name text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v record; v_token text;
begin
  select * into v from pos.account_verify(p_email, p_password);
  if v.err is not null then return pos.fail(v.err); end if;
  if (v.a).restaurant_id is null then
    return pos.fail('Akun ini hanya akun admin, tidak terhubung ke restoran. Buka halaman /admin.');
  end if;
  perform pos.set_rid((v.a).restaurant_id);
  v_token := pos.create_device((v.a).restaurant_id, p_device_name, (v.a).id);
  return jsonb_build_object('device_token', v_token, 'restaurant', pos.restaurant_json((v.a).restaurant_id));
end $$;

create or replace function public.pos_staff_list(p_device text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare d pos.devices;
begin
  d := pos.device(p_device);
  return jsonb_build_object(
    'restaurant', (select name from pos.restaurants where id = d.restaurant_id),
    'blocked', pos.restaurant_block(d.restaurant_id),
    'device', d.name,
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role) order by role desc, name)
                       from pos.staff where restaurant_id = d.restaurant_id and active), '[]'::jsonb));
end $$;

create or replace function public.pos_login(p_device text, p_staff_id uuid, p_pin text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare d pos.devices; s pos.staff; v_token text; v_block text;
begin
  d := pos.device(p_device);
  v_block := pos.restaurant_block(d.restaurant_id);
  if v_block is not null then return pos.fail(v_block); end if;
  select * into s from pos.staff where id = p_staff_id and restaurant_id = d.restaurant_id and active for update;
  if not found then return pos.fail('Pegawai tidak ditemukan'); end if;
  if s.locked_until is not null and s.locked_until > now() then
    return pos.fail('Akun terkunci karena salah PIN 5 kali. Coba lagi setelah jam '
      || to_char(s.locked_until at time zone pos.tz(), 'HH24:MI') || ' atau minta owner membuka kunci.');
  end if;
  if p_pin is null or s.pin_hash <> crypt(p_pin, s.pin_hash) then
    update pos.staff set
      failed_attempts = case when failed_attempts + 1 >= 5 then 0 else failed_attempts + 1 end,
      locked_until = case when failed_attempts + 1 >= 5 then now() + interval '15 minutes' else locked_until end
    where id = s.id;
    perform pos.log(s.id, 'login_gagal', 'staff', s.id::text, jsonb_build_object('perangkat', d.name));
    return pos.fail('PIN salah');
  end if;
  update pos.staff set failed_attempts = 0, locked_until = null where id = s.id;
  v_token := pos.new_token();
  insert into pos.sessions (token_hash, staff_id, device_id, expires_at)
  values (pos.hash_token(v_token), s.id, d.id, now() + interval '16 hours');
  perform pos.log(s.id, 'login', 'staff', s.id::text, jsonb_build_object('perangkat', d.name));
  return jsonb_build_object('token', v_token,
    'staff', jsonb_build_object('id', s.id, 'name', s.name, 'role', s.role));
end $$;

create or replace function public.pos_logout(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  update pos.sessions set revoked_at = now() where token_hash = pos.hash_token(p_token);
  perform pos.log(s.id, 'logout', 'staff', s.id::text);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_me(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  return jsonb_build_object(
    'staff', jsonb_build_object('id', s.id, 'name', s.name, 'role', s.role),
    'settings', pos.restaurant_json(s.restaurant_id),
    'device_id', (select device_id from pos.sessions where token_hash = pos.hash_token(p_token)),
    'shift', case when sh.id is null then null else jsonb_build_object(
      'id', sh.id, 'opened_at', sh.opened_at, 'opened_by', (select name from pos.staff where id = sh.opened_by),
      'opening_cash', sh.opening_cash) end);
end $$;

-- Perangkat yang aktif di resto ini (owner bisa mencabut perangkat yang hilang/tidak dipakai).
create or replace function public.pos_device_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'created_at', d.created_at,
      'last_seen_at', d.last_seen_at, 'activated_by', a.email) order by d.created_at)
    from pos.devices d left join pos.accounts a on a.id = d.activated_by
    where d.restaurant_id = s.restaurant_id and d.revoked_at is null), '[]'::jsonb);
end $$;

create or replace function public.pos_device_revoke(p_token text, p_device_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; d pos.devices;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  update pos.devices set revoked_at = now()
  where id = p_device_id and restaurant_id = s.restaurant_id and revoked_at is null returning * into d;
  if d.id is null then raise exception 'Perangkat tidak ditemukan'; end if;
  update pos.sessions set revoked_at = now() where device_id = d.id and revoked_at is null;
  perform pos.log(s.id, 'perangkat_cabut', 'device', d.id::text, jsonb_build_object('nama', d.name));
  return jsonb_build_object('ok', true);
end $$;

-- Email login owner (untuk aktivasi perangkat).
create or replace function public.pos_account_get(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return jsonb_build_object('email', (select email from pos.accounts where restaurant_id = s.restaurant_id
                                       order by created_at limit 1));
end $$;

create or replace function public.pos_account_update(p_token text, p_current_password text, p_new_email text,
  p_new_password text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; a pos.accounts; v_email text;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  select * into a from pos.accounts where restaurant_id = s.restaurant_id order by created_at limit 1;
  if not found then return pos.fail('Resto ini belum punya akun email. Hubungi admin aplikasi.'); end if;
  if p_current_password is null or a.password_hash <> crypt(p_current_password, a.password_hash) then
    perform pos.log(s.id, 'ganti_password_gagal', 'account', a.id::text);
    return pos.fail('Password saat ini salah');
  end if;
  v_email := pos.norm_email(coalesce(nullif(trim(p_new_email), ''), a.email));
  if v_email <> lower(a.email) and exists (select 1 from pos.accounts where lower(email) = v_email) then
    return pos.fail('Email ini sudah dipakai akun lain');
  end if;
  if nullif(p_new_password, '') is not null then perform pos.check_password_format(p_new_password); end if;
  update pos.accounts set email = v_email,
    password_hash = case when nullif(p_new_password, '') is not null then crypt(p_new_password, gen_salt('bf')) else password_hash end
  where id = a.id;
  perform pos.log(s.id, 'akun_ubah', 'account', a.id::text, jsonb_build_object(
    'email_lama', a.email, 'email_baru', v_email, 'ganti_password', nullif(p_new_password, '') is not null));
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- API: shift kasir dan kas
-- ---------------------------------------------------------------------

create or replace function public.pos_shift_open(p_token text, p_opening_cash bigint) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_id uuid;
begin
  s := pos.auth(p_token);
  if (pos.open_shift()).id is not null then
    raise exception 'Masih ada shift yang terbuka. Tutup dulu shift sebelumnya.';
  end if;
  if p_opening_cash is null or p_opening_cash < 0 then raise exception 'Modal awal tidak valid'; end if;
  insert into pos.shifts (opened_by, opening_cash) values (s.id, p_opening_cash) returning id into v_id;
  perform pos.log(s.id, 'shift_buka', 'shift', v_id::text, jsonb_build_object('modal_awal', p_opening_cash));
  return jsonb_build_object('id', v_id);
end $$;

-- Tutup shift dengan hitung buta: kasir memasukkan uang di laci tanpa
-- melihat jumlah seharusnya. Selisih hanya ditampilkan ke owner.
create or replace function public.pos_shift_close(p_token text, p_counted_cash bigint, p_note text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts; v_expected bigint; v_open int;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then raise exception 'Tidak ada shift yang terbuka'; end if;
  if p_counted_cash is null or p_counted_cash < 0 then raise exception 'Jumlah uang tidak valid'; end if;
  select count(*) into v_open from pos.orders where restaurant_id = s.restaurant_id and status = 'open';
  if v_open > 0 then
    raise exception 'Masih ada % order belum dibayar. Selesaikan atau batalkan dulu sebelum tutup shift.', v_open;
  end if;
  v_expected := pos.shift_expected(sh.id);
  update pos.shifts set closed_at = now(), closed_by = s.id, counted_cash = p_counted_cash,
    expected_cash = v_expected, note = left(coalesce(p_note, ''), 500)
  where id = sh.id and restaurant_id = s.restaurant_id;
  perform pos.log(s.id, 'shift_tutup', 'shift', sh.id::text, jsonb_build_object(
    'uang_dihitung', p_counted_cash, 'seharusnya', v_expected, 'selisih', p_counted_cash - v_expected));
  if s.role = 'owner' then
    return jsonb_build_object('expected', v_expected, 'counted', p_counted_cash, 'diff', p_counted_cash - v_expected);
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_cash_move(p_token text, p_kind text, p_amount bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts; v_id uuid;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then raise exception 'Buka shift dulu'; end if;
  if p_kind not in ('masuk', 'keluar') then raise exception 'Jenis kas tidak valid'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Jumlah tidak valid'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan wajib diisi'; end if;
  insert into pos.cash_movements (shift_id, kind, amount, reason, created_by)
  values (sh.id, p_kind, p_amount, left(trim(p_reason), 200), s.id) returning id into v_id;
  perform pos.log(s.id, 'kas_' || p_kind, 'cash', v_id::text, jsonb_build_object('jumlah', p_amount, 'alasan', p_reason));
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.pos_cash_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', m.id, 'kind', m.kind, 'amount', m.amount, 'reason', m.reason,
      'created_at', m.created_at, 'by', st.name) order by m.created_at desc)
    from pos.cash_movements m join pos.staff st on st.id = m.created_by
    where m.restaurant_id = s.restaurant_id and m.shift_id = sh.id), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- API: menu, bahan, resep, pegawai, pengaturan
-- ---------------------------------------------------------------------

create or replace function public.pos_menu_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', m.id, 'name', m.name, 'category', m.category, 'price', m.price, 'active', m.active,
      'recipe', coalesce((select jsonb_agg(jsonb_build_object('ingredient_id', r.ingredient_id, 'qty', r.qty,
                  'name', g.name, 'unit', g.unit))
                from pos.recipes r join pos.ingredients g on g.id = r.ingredient_id
                where r.restaurant_id = s.restaurant_id and r.menu_item_id = m.id), '[]'::jsonb)
    ) order by m.category, m.name)
    from pos.menu_items m where m.restaurant_id = s.restaurant_id and (m.active or s.role = 'owner')), '[]'::jsonb);
end $$;

create or replace function public.pos_menu_save(p_token text, p_id uuid, p_name text, p_category text,
  p_price bigint, p_active boolean, p_recipe jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_id uuid; old pos.menu_items; r jsonb;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  if coalesce(trim(p_name), '') = '' then raise exception 'Nama menu wajib diisi'; end if;
  if p_price is null or p_price < 0 then raise exception 'Harga tidak valid'; end if;
  if p_id is null then
    insert into pos.menu_items (name, category, price, active)
    values (trim(p_name), coalesce(nullif(trim(p_category), ''), 'Lainnya'), p_price, coalesce(p_active, true))
    returning id into v_id;
    perform pos.log(s.id, 'menu_tambah', 'menu', v_id::text, jsonb_build_object('nama', p_name, 'harga', p_price));
  else
    select * into old from pos.menu_items where id = p_id and restaurant_id = s.restaurant_id;
    if not found then raise exception 'Menu tidak ditemukan'; end if;
    update pos.menu_items set name = trim(p_name), category = coalesce(nullif(trim(p_category), ''), 'Lainnya'),
      price = p_price, active = coalesce(p_active, true) where id = p_id and restaurant_id = s.restaurant_id;
    v_id := p_id;
    perform pos.log(s.id, 'menu_ubah', 'menu', v_id::text, jsonb_build_object(
      'nama', p_name, 'harga_lama', old.price, 'harga_baru', p_price, 'aktif', p_active));
  end if;
  if p_recipe is not null then
    delete from pos.recipes where restaurant_id = s.restaurant_id and menu_item_id = v_id;
    for r in select * from jsonb_array_elements(p_recipe) loop
      if (r->>'qty')::numeric > 0 then
        if not exists (select 1 from pos.ingredients where id = (r->>'ingredient_id')::uuid and restaurant_id = s.restaurant_id) then
          raise exception 'Bahan resep tidak ditemukan';
        end if;
        insert into pos.recipes (menu_item_id, ingredient_id, qty)
        values (v_id, (r->>'ingredient_id')::uuid, (r->>'qty')::numeric)
        on conflict (menu_item_id, ingredient_id) do update set qty = excluded.qty;
      end if;
    end loop;
    perform pos.log(s.id, 'resep_ubah', 'menu', v_id::text, jsonb_build_object('resep', p_recipe));
  end if;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.pos_ingredient_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object(
      -- Stok sistem hanya untuk owner, supaya hitung opname oleh pegawai tetap jujur (hitung buta).
      'id', id, 'name', name, 'unit', unit,
      'stock', case when s.role = 'owner' then stock end,
      'min_stock', case when s.role = 'owner' then min_stock end,
      'last_price', case when s.role = 'owner' then last_price end, 'active', active) order by name)
    from pos.ingredients where restaurant_id = s.restaurant_id and (active or s.role = 'owner')), '[]'::jsonb);
end $$;

create or replace function public.pos_ingredient_save(p_token text, p_id uuid, p_name text, p_unit text,
  p_min_stock numeric, p_active boolean) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_id uuid;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  if coalesce(trim(p_name), '') = '' or coalesce(trim(p_unit), '') = '' then
    raise exception 'Nama dan satuan bahan wajib diisi';
  end if;
  if p_id is null then
    insert into pos.ingredients (name, unit, min_stock, active)
    values (trim(p_name), trim(p_unit), coalesce(p_min_stock, 0), coalesce(p_active, true)) returning id into v_id;
    perform pos.log(s.id, 'bahan_tambah', 'bahan', v_id::text, jsonb_build_object('nama', p_name, 'satuan', p_unit));
  else
    update pos.ingredients set name = trim(p_name), unit = trim(p_unit), min_stock = coalesce(p_min_stock, 0),
      active = coalesce(p_active, true) where id = p_id and restaurant_id = s.restaurant_id returning id into v_id;
    if v_id is null then raise exception 'Bahan tidak ditemukan'; end if;
    perform pos.log(s.id, 'bahan_ubah', 'bahan', v_id::text, jsonb_build_object('nama', p_name, 'aktif', p_active));
  end if;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.pos_staff_admin_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role, 'active', active,
      'locked', locked_until is not null and locked_until > now()) order by active desc, role desc, name)
    from pos.staff where restaurant_id = s.restaurant_id), '[]'::jsonb);
end $$;

create or replace function public.pos_staff_save(p_token text, p_id uuid, p_name text, p_role text,
  p_pin text, p_active boolean) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_id uuid;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  if coalesce(trim(p_name), '') = '' then raise exception 'Nama wajib diisi'; end if;
  if p_role not in ('owner', 'kasir') then raise exception 'Peran tidak valid'; end if;
  if p_id is null then
    perform pos.check_pin_format(p_pin);
    insert into pos.staff (name, role, pin_hash, active)
    values (trim(p_name), p_role, crypt(p_pin, gen_salt('bf')), coalesce(p_active, true)) returning id into v_id;
    perform pos.log(s.id, 'pegawai_tambah', 'staff', v_id::text, jsonb_build_object('nama', p_name, 'peran', p_role));
  else
    if p_id = s.id and (p_role <> 'owner' or p_active = false) then
      raise exception 'Anda tidak bisa menurunkan atau menonaktifkan akun sendiri';
    end if;
    if nullif(p_pin, '') is not null then perform pos.check_pin_format(p_pin); end if;
    update pos.staff set name = trim(p_name), role = p_role, active = coalesce(p_active, true),
      pin_hash = case when nullif(p_pin, '') is not null then crypt(p_pin, gen_salt('bf')) else pin_hash end,
      failed_attempts = 0, locked_until = null
    where id = p_id and restaurant_id = s.restaurant_id returning id into v_id;
    if v_id is null then raise exception 'Pegawai tidak ditemukan'; end if;
    if coalesce(p_active, true) = false or nullif(p_pin, '') is not null then
      update pos.sessions set revoked_at = now() where staff_id = v_id and revoked_at is null;
    end if;
    perform pos.log(s.id, 'pegawai_ubah', 'staff', v_id::text, jsonb_build_object(
      'nama', p_name, 'peran', p_role, 'aktif', p_active, 'ganti_pin', nullif(p_pin, '') is not null));
  end if;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.pos_settings_save(p_token text, p_name text, p_address text, p_phone text,
  p_footer text, p_timezone text default null) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  if p_timezone is not null and p_timezone not in ('Asia/Jakarta', 'Asia/Makassar', 'Asia/Jayapura') then
    raise exception 'Zona waktu tidak valid';
  end if;
  update pos.restaurants set name = coalesce(nullif(left(trim(p_name), 80), ''), name), address = coalesce(p_address, ''),
    phone = coalesce(p_phone, ''), receipt_footer = coalesce(p_footer, ''), timezone = coalesce(p_timezone, timezone)
  where id = s.restaurant_id;
  perform pos.log(s.id, 'pengaturan_ubah', 'restaurant', s.restaurant_id::text,
    jsonb_build_object('nama', p_name, 'zona_waktu', p_timezone));
  return jsonb_build_object('ok', true);
end $$;

-- Impor banyak bahan dan menu sekaligus (dari file Excel/CSV). Owner saja.
-- Dicocokkan berdasarkan nama (huruf besar/kecil diabaikan): yang sudah ada
-- diperbarui, yang belum ada ditambahkan. Semua atau tidak sama sekali.
-- p_ingredients: [{name, unit, min_stock}]
-- p_menu: [{name, category, price, recipe: [{ingredient, qty}] | null}]
create or replace function public.pos_menu_import(p_token text, p_ingredients jsonb, p_menu jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; it jsonb; r jsonb; v_id uuid; v_ing uuid; v_old bigint;
  n_ing_new int := 0; n_ing_upd int := 0; n_menu_new int := 0; n_menu_upd int := 0; n_price int := 0;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  for it in select * from jsonb_array_elements(coalesce(p_ingredients, '[]'::jsonb)) loop
    if coalesce(trim(it->>'name'), '') = '' or coalesce(trim(it->>'unit'), '') = '' then
      raise exception 'Bahan "%" : nama dan satuan wajib diisi', coalesce(it->>'name', '');
    end if;
    v_id := null;
    select id into v_id from pos.ingredients
    where restaurant_id = s.restaurant_id and lower(name) = lower(trim(it->>'name')) order by active desc limit 1;
    if v_id is null then
      insert into pos.ingredients (name, unit, min_stock) values (trim(it->>'name'), trim(it->>'unit'), coalesce((it->>'min_stock')::numeric, 0));
      n_ing_new := n_ing_new + 1;
    else
      update pos.ingredients set unit = trim(it->>'unit'), active = true,
        min_stock = coalesce((it->>'min_stock')::numeric, min_stock) where id = v_id and restaurant_id = s.restaurant_id;
      n_ing_upd := n_ing_upd + 1;
    end if;
  end loop;
  for it in select * from jsonb_array_elements(coalesce(p_menu, '[]'::jsonb)) loop
    if coalesce(trim(it->>'name'), '') = '' then raise exception 'Ada menu tanpa nama'; end if;
    if (it->>'price') is null or (it->>'price')::bigint < 0 then raise exception 'Harga menu "%" tidak valid', it->>'name'; end if;
    v_id := null;
    select id, price into v_id, v_old from pos.menu_items
    where restaurant_id = s.restaurant_id and lower(name) = lower(trim(it->>'name')) order by active desc limit 1;
    if v_id is null then
      insert into pos.menu_items (name, category, price)
      values (trim(it->>'name'), coalesce(nullif(trim(it->>'category'), ''), 'Lainnya'), (it->>'price')::bigint)
      returning id into v_id;
      n_menu_new := n_menu_new + 1;
    else
      update pos.menu_items set price = (it->>'price')::bigint, active = true,
        category = coalesce(nullif(trim(it->>'category'), ''), category) where id = v_id and restaurant_id = s.restaurant_id;
      n_menu_upd := n_menu_upd + 1;
      if v_old <> (it->>'price')::bigint then
        n_price := n_price + 1;
        perform pos.log(s.id, 'menu_ubah', 'menu', v_id::text, jsonb_build_object(
          'nama', it->>'name', 'harga_lama', v_old, 'harga_baru', (it->>'price')::bigint, 'lewat', 'impor'));
      end if;
    end if;
    if jsonb_typeof(it->'recipe') = 'array' then
      delete from pos.recipes where restaurant_id = s.restaurant_id and menu_item_id = v_id;
      for r in select * from jsonb_array_elements(it->'recipe') loop
        v_ing := null;
        select id into v_ing from pos.ingredients
        where restaurant_id = s.restaurant_id and lower(name) = lower(trim(r->>'ingredient')) and active limit 1;
        if v_ing is null then
          raise exception 'Resep menu "%": bahan "%" tidak ada di daftar bahan', it->>'name', r->>'ingredient';
        end if;
        if (r->>'qty')::numeric <= 0 then raise exception 'Resep menu "%": jumlah % harus lebih dari 0', it->>'name', r->>'ingredient'; end if;
        insert into pos.recipes (menu_item_id, ingredient_id, qty) values (v_id, v_ing, (r->>'qty')::numeric)
        on conflict (menu_item_id, ingredient_id) do update set qty = excluded.qty;
      end loop;
    end if;
  end loop;
  perform pos.log(s.id, 'impor_menu', null, null, jsonb_build_object(
    'bahan_baru', n_ing_new, 'bahan_diperbarui', n_ing_upd, 'menu_baru', n_menu_new,
    'menu_diperbarui', n_menu_upd, 'harga_berubah', n_price));
  return jsonb_build_object('bahan_baru', n_ing_new, 'bahan_diperbarui', n_ing_upd, 'menu_baru', n_menu_new,
    'menu_diperbarui', n_menu_upd, 'harga_berubah', n_price);
end $$;

-- ---------------------------------------------------------------------
-- API: order, dapur, pembayaran, struk
-- ---------------------------------------------------------------------

create or replace function public.pos_order_create(p_token text, p_label text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts; v_id uuid; v_no bigint;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then raise exception 'Buka shift kasir dulu sebelum menerima order'; end if;
  update pos.restaurants set order_seq = order_seq + 1 where id = s.restaurant_id returning order_seq into v_no;
  insert into pos.orders (no, label, shift_id, created_by)
  values (v_no, left(coalesce(trim(p_label), ''), 60), sh.id, s.id)
  returning id into v_id;
  perform pos.add_items(v_id, p_items, s.id);
  perform pos.log(s.id, 'order_buat', 'order', v_id::text, jsonb_build_object(
    'no', v_no, 'label', p_label, 'items', p_items, 'subtotal', pos.order_subtotal(v_id)));
  return pos.order_json(v_id);
end $$;

create or replace function public.pos_order_add_items(p_token text, p_order_id uuid, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  perform pos.add_items(o.id, p_items, s.id);
  perform pos.log(s.id, 'order_tambah_item', 'order', o.id::text, jsonb_build_object('no', o.no, 'items', p_items));
  return pos.order_json(o.id);
end $$;

create or replace function public.pos_order_get(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v jsonb;
begin
  s := pos.auth(p_token);
  v := pos.order_json(p_order_id);
  if v is null then raise exception 'Order tidak ditemukan'; end if;
  return v;
end $$;

-- Order terbuka + order hari ini.
create or replace function public.pos_order_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  return coalesce((select jsonb_agg(pos.order_json(o.id) order by o.status = 'open' desc, o.no desc)
    from pos.orders o
    where o.restaurant_id = s.restaurant_id
      and (o.status = 'open' or o.created_at >= pos.day_start(pos.today()))), '[]'::jsonb);
end $$;

-- Tiket dapur: ambil item yang belum pernah dicetak, beri nomor tiket.
create or replace function public.pos_kitchen_ticket(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; v_ticket int; v_items jsonb;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  select coalesce(max(ticket_no), 0) + 1 into v_ticket from pos.order_items
  where restaurant_id = s.restaurant_id and order_id = o.id;
  with upd as (
    update pos.order_items set ticket_no = v_ticket
    where restaurant_id = s.restaurant_id and order_id = o.id and ticket_no is null and status = 'active'
    returning name, qty, note, created_at
  )
  select jsonb_agg(jsonb_build_object('name', name, 'qty', qty, 'note', note) order by created_at, name)
  into v_items from upd;
  if v_items is null then
    return jsonb_build_object('ticket_no', null, 'items', '[]'::jsonb);
  end if;
  perform pos.log(s.id, 'tiket_dapur', 'order', o.id::text, jsonb_build_object('no', o.no, 'tiket', v_ticket, 'items', v_items));
  return jsonb_build_object('order_no', o.no, 'label', o.label, 'ticket_no', v_ticket, 'items', v_items,
    'printed_at', now(), 'by', s.name);
end $$;

-- Cetak ulang tiket dapur (tercatat di log, bertanda CETAK ULANG).
create or replace function public.pos_kitchen_reprint(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; v_items jsonb;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  select jsonb_agg(jsonb_build_object('name', name, 'qty', qty, 'note', note) order by created_at, name)
  into v_items from pos.order_items
  where restaurant_id = s.restaurant_id and order_id = o.id and status = 'active' and ticket_no is not null;
  perform pos.log(s.id, 'tiket_dapur_ulang', 'order', o.id::text, jsonb_build_object('no', o.no));
  return jsonb_build_object('order_no', o.no, 'label', o.label, 'ticket_no', null, 'reprint', true,
    'items', coalesce(v_items, '[]'::jsonb), 'printed_at', now(), 'by', s.name);
end $$;

create or replace function public.pos_item_served(p_token text, p_item_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  update pos.order_items set served_at = coalesce(served_at, now())
  where id = p_item_id and restaurant_id = s.restaurant_id and status = 'active';
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_order_void_item(p_token text, p_item_id uuid, p_reason text, p_owner_pin text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; i pos.order_items; o pos.orders; v_owner uuid;
begin
  s := pos.auth(p_token);
  select * into i from pos.order_items where id = p_item_id and restaurant_id = s.restaurant_id for update;
  if not found then raise exception 'Item tidak ditemukan'; end if;
  o := pos.get_order(i.order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar/dibatalkan. Gunakan batal order.'; end if;
  if i.status <> 'active' then raise exception 'Item sudah dibatalkan'; end if;
  if i.ticket_no is null then raise exception 'Item ini belum dikirim ke dapur. Hapus saja dari draf.'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan pembatalan wajib diisi'; end if;
  if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
  v_owner := pos.approve(p_owner_pin, s.id, 'batal item order #' || o.no);
  if v_owner is null then return pos.fail('PIN owner salah'); end if;
  update pos.order_items set status = 'void', void_reason = left(trim(p_reason), 200), voided_by = s.id,
    void_approved_by = v_owner, voided_at = now() where id = i.id and restaurant_id = s.restaurant_id;
  perform pos.log(s.id, 'item_batal', 'order', o.id::text, jsonb_build_object(
    'no', o.no, 'item', i.name, 'qty', i.qty, 'nilai', i.price * i.qty, 'alasan', p_reason,
    'sudah_ke_dapur', i.ticket_no is not null, 'disetujui', v_owner));
  return pos.order_json(o.id);
end $$;

create or replace function public.pos_order_discount(p_token text, p_order_id uuid, p_amount bigint, p_reason text,
  p_owner_pin text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; v_owner uuid;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'Diskon tidak valid'; end if;
  if p_amount > pos.order_subtotal(o.id) then raise exception 'Diskon melebihi total order'; end if;
  if p_amount > 0 and coalesce(trim(p_reason), '') = '' then raise exception 'Alasan diskon wajib diisi'; end if;
  if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
  v_owner := pos.approve(p_owner_pin, s.id, 'diskon order #' || o.no);
  if v_owner is null then return pos.fail('PIN owner salah'); end if;
  update pos.orders set discount = p_amount, discount_reason = nullif(left(trim(coalesce(p_reason, '')), 200), ''),
    discount_by = s.id, discount_approved_by = v_owner where id = o.id and restaurant_id = s.restaurant_id;
  perform pos.log(s.id, 'diskon', 'order', o.id::text, jsonb_build_object(
    'no', o.no, 'diskon_lama', o.discount, 'diskon', p_amount, 'alasan', p_reason, 'disetujui', v_owner));
  return pos.order_json(o.id);
end $$;

create or replace function public.pos_order_pay(p_token text, p_order_id uuid, p_method text,
  p_amount_received bigint, p_ref text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; sh pos.shifts; v_total bigint; v_received bigint; r record;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then raise exception 'Buka shift kasir dulu'; end if;
  o := pos.get_order(p_order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  if p_method not in ('tunai', 'qris', 'transfer', 'debit') then raise exception 'Metode bayar tidak valid'; end if;
  v_total := pos.order_subtotal(o.id) - o.discount;
  if v_total < 0 then raise exception 'Total tidak valid'; end if;
  if not exists (select 1 from pos.order_items where restaurant_id = s.restaurant_id and order_id = o.id and status = 'active') then
    raise exception 'Order tidak punya item aktif';
  end if;
  -- Semua yang dibayar harus sudah dikirim ke dapur (tercatat di tiket).
  if exists (select 1 from pos.order_items where restaurant_id = s.restaurant_id and order_id = o.id
             and status = 'active' and ticket_no is null) then
    raise exception 'Masih ada item yang belum dikonfirmasi dan dikirim ke dapur. Konfirmasi dulu sebelum bayar.';
  end if;
  if p_method = 'tunai' then
    v_received := coalesce(p_amount_received, 0);
    if v_received < v_total then raise exception 'Uang yang diterima kurang dari total'; end if;
  else
    v_received := v_total;
  end if;
  update pos.orders set status = 'paid', total = v_total, payment_method = p_method, amount_received = v_received,
    payment_ref = nullif(left(trim(coalesce(p_ref, '')), 100), ''), paid_at = now(), paid_by = s.id,
    paid_shift_id = sh.id
  where id = o.id and restaurant_id = s.restaurant_id;
  -- Kurangi stok bahan sesuai resep.
  for r in
    select rc.ingredient_id, sum(rc.qty * i.qty) as used
    from pos.order_items i join pos.recipes rc on rc.menu_item_id = i.menu_item_id and rc.restaurant_id = i.restaurant_id
    where i.restaurant_id = s.restaurant_id and i.order_id = o.id and i.status = 'active'
    group by rc.ingredient_id
  loop
    update pos.ingredients set stock = stock - r.used where id = r.ingredient_id and restaurant_id = s.restaurant_id;
    insert into pos.stock_movements (ingredient_id, qty, kind, ref_id, created_by)
    values (r.ingredient_id, -r.used, 'penjualan', o.id, s.id);
  end loop;
  perform pos.log(s.id, 'bayar', 'order', o.id::text, jsonb_build_object(
    'no', o.no, 'total', v_total, 'metode', p_method, 'diterima', v_received, 'ref', p_ref));
  return pos.order_json(o.id) || jsonb_build_object('change', v_received - v_total);
end $$;

-- Batalkan seluruh order (belum atau sudah dibayar). Wajib PIN owner.
-- Order tunai yang sudah dibayar lalu dibatalkan dianggap uang dikembalikan,
-- jadi kas seharusnya di shift itu berkurang. Stok yang sudah terpakai tidak
-- dikembalikan (makanan dianggap sudah dibuat).
create or replace function public.pos_order_void(p_token text, p_order_id uuid, p_reason text, p_owner_pin text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; v_owner uuid; v_shift pos.shifts;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  if o.status = 'void' then raise exception 'Order sudah dibatalkan'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan pembatalan wajib diisi'; end if;
  if o.status = 'paid' then
    select * into v_shift from pos.shifts where id = o.paid_shift_id and restaurant_id = s.restaurant_id;
    if v_shift.closed_at is not null then
      raise exception 'Shift order ini sudah ditutup. Order yang sudah dibayar di shift lama tidak bisa dibatalkan.';
    end if;
  end if;
  -- Order yang belum ada satu pun item dikirim ke dapur (masih draf) boleh dibatalkan tanpa PIN owner.
  if o.status = 'paid' or exists (select 1 from pos.order_items where restaurant_id = s.restaurant_id
                                  and order_id = o.id and ticket_no is not null) then
    if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
    v_owner := pos.approve(p_owner_pin, s.id, 'batal order #' || o.no);
    if v_owner is null then return pos.fail('PIN owner salah'); end if;
  end if;
  update pos.orders set status = 'void', void_reason = left(trim(p_reason), 200), voided_by = s.id,
    void_approved_by = v_owner, voided_at = now()
  where id = o.id and restaurant_id = s.restaurant_id;
  perform pos.log(s.id, 'order_batal', 'order', o.id::text, jsonb_build_object(
    'no', o.no, 'status_sebelum', o.status, 'nilai', coalesce(o.total, pos.order_subtotal(o.id) - o.discount),
    'metode', o.payment_method, 'alasan', p_reason, 'disetujui', v_owner, 'masih_draf', v_owner is null));
  return pos.order_json(o.id);
end $$;

-- Ubah jumlah/catatan item yang masih draf (belum dikirim ke dapur). Jumlah 0 = hapus.
-- Tidak perlu PIN owner karena dapur belum membuatnya, tapi tetap tercatat di log.
create or replace function public.pos_order_item_update(p_token text, p_item_id uuid, p_qty int, p_note text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; i pos.order_items; o pos.orders;
begin
  s := pos.auth(p_token);
  select * into i from pos.order_items where id = p_item_id and restaurant_id = s.restaurant_id for update;
  if not found or i.status <> 'active' then raise exception 'Item tidak ditemukan'; end if;
  o := pos.get_order(i.order_id);
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  if i.ticket_no is not null then
    raise exception 'Item ini sudah dikirim ke dapur. Pembatalan butuh PIN owner.';
  end if;
  if p_qty is null or p_qty < 0 or p_qty > 999 then raise exception 'Jumlah item tidak valid'; end if;
  if p_qty = 0 then
    update pos.order_items set status = 'removed' where id = i.id and restaurant_id = s.restaurant_id;
    perform pos.log(s.id, 'item_hapus_draf', 'order', o.id::text, jsonb_build_object(
      'no', o.no, 'item', i.name, 'qty', i.qty, 'nilai', i.price * i.qty));
  else
    update pos.order_items set qty = p_qty, note = left(coalesce(p_note, i.note), 200)
    where id = i.id and restaurant_id = s.restaurant_id;
    perform pos.log(s.id, 'item_ubah_draf', 'order', o.id::text, jsonb_build_object(
      'no', o.no, 'item', i.name, 'qty_lama', i.qty, 'qty', p_qty, 'catatan', p_note));
  end if;
  return pos.order_json(o.id);
end $$;

-- Data struk. Cetakan kedua dan seterusnya bertanda CETAK ULANG.
create or replace function public.pos_receipt(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders;
begin
  s := pos.auth(p_token);
  o := pos.get_order(p_order_id);
  update pos.orders set receipt_prints = receipt_prints + 1 where id = o.id and restaurant_id = s.restaurant_id;
  perform pos.log(s.id, case when o.receipt_prints = 0 then 'struk_cetak' else 'struk_cetak_ulang' end,
    'order', o.id::text, jsonb_build_object('no', o.no, 'ke', o.receipt_prints + 1, 'status', o.status));
  return pos.order_json(o.id) || jsonb_build_object(
    'print_no', o.receipt_prints + 1, 'printed_by', s.name, 'printed_at', now(),
    'settings', pos.restaurant_json(s.restaurant_id));
end $$;

-- ---------------------------------------------------------------------
-- API: belanja dan stok
-- ---------------------------------------------------------------------

create or replace function public.pos_purchase_create(p_token text, p_supplier text, p_source text, p_note text,
  p_photo text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; sh pos.shifts; v_id uuid; it jsonb; v_qty numeric; v_price numeric; v_sub bigint;
  v_total bigint := 0; g pos.ingredients;
begin
  s := pos.auth(p_token);
  if p_source not in ('laci', 'owner') then raise exception 'Sumber uang tidak valid'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Belanjaan belum ada itemnya';
  end if;
  if p_photo is not null and length(p_photo) > 1500000 then raise exception 'Foto nota terlalu besar'; end if;
  sh := pos.open_shift();
  if p_source = 'laci' and sh.id is null then raise exception 'Belanja pakai uang laci butuh shift yang terbuka'; end if;
  insert into pos.purchases (supplier, source, shift_id, note, photo, total, created_by)
  values (left(coalesce(trim(p_supplier), ''), 100), p_source, sh.id, left(coalesce(p_note, ''), 500), p_photo, 0, s.id)
  returning id into v_id;
  for it in select * from jsonb_array_elements(p_items) loop
    select * into g from pos.ingredients
    where id = (it->>'ingredient_id')::uuid and restaurant_id = s.restaurant_id and active;
    if not found then raise exception 'Bahan tidak ditemukan'; end if;
    v_qty := (it->>'qty')::numeric;
    v_price := (it->>'unit_price')::numeric;
    if v_qty is null or v_qty <= 0 then raise exception 'Jumlah % tidak valid', g.name; end if;
    if v_price is null or v_price < 0 then raise exception 'Harga % tidak valid', g.name; end if;
    v_sub := round(v_qty * v_price);
    v_total := v_total + v_sub;
    insert into pos.purchase_items (purchase_id, ingredient_id, qty, unit_price, subtotal)
    values (v_id, g.id, v_qty, v_price, v_sub);
    update pos.ingredients set stock = stock + v_qty, last_price = v_price where id = g.id and restaurant_id = s.restaurant_id;
    insert into pos.stock_movements (ingredient_id, qty, kind, ref_id, created_by)
    values (g.id, v_qty, 'belanja', v_id, s.id);
  end loop;
  update pos.purchases set total = v_total where id = v_id and restaurant_id = s.restaurant_id;
  if p_source = 'laci' and v_total > 0 then
    insert into pos.cash_movements (shift_id, kind, amount, reason, ref_type, ref_id, created_by)
    values (sh.id, 'keluar', v_total, 'Belanja ' || coalesce(nullif(trim(p_supplier), ''), 'bahan'), 'belanja', v_id, s.id);
  end if;
  perform pos.log(s.id, 'belanja', 'purchase', v_id::text, jsonb_build_object(
    'total', v_total, 'sumber', p_source, 'supplier', p_supplier, 'items', p_items, 'ada_foto', p_photo is not null));
  return jsonb_build_object('id', v_id, 'total', v_total);
end $$;

create or replace function public.pos_purchase_list(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'supplier', p.supplier, 'source', p.source, 'note', p.note, 'total', p.total,
      'has_photo', p.photo is not null, 'created_at', p.created_at, 'by', st.name,
      'items', (select jsonb_agg(jsonb_build_object('name', g.name, 'unit', g.unit, 'qty', pi.qty,
                  'unit_price', pi.unit_price, 'subtotal', pi.subtotal))
                from pos.purchase_items pi join pos.ingredients g on g.id = pi.ingredient_id
                where pi.restaurant_id = s.restaurant_id and pi.purchase_id = p.id)
    ) order by p.created_at desc)
    from pos.purchases p join pos.staff st on st.id = p.created_by
    where p.restaurant_id = s.restaurant_id
      and p.created_at >= pos.day_start(p_from) and p.created_at < pos.day_end(p_to)
      and (s.role = 'owner' or p.created_by = s.id)), '[]'::jsonb);
end $$;

create or replace function public.pos_purchase_photo(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return jsonb_build_object('photo', (select photo from pos.purchases where id = p_id and restaurant_id = s.restaurant_id));
end $$;

-- Bahan rusak/basi/terbuang (dicatat, mengurangi stok).
create or replace function public.pos_stock_waste(p_token text, p_ingredient_id uuid, p_qty numeric, p_reason text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; g pos.ingredients;
begin
  s := pos.auth(p_token);
  select * into g from pos.ingredients where id = p_ingredient_id and restaurant_id = s.restaurant_id;
  if not found then raise exception 'Bahan tidak ditemukan'; end if;
  if p_qty is null or p_qty <= 0 then raise exception 'Jumlah tidak valid'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan wajib diisi'; end if;
  update pos.ingredients set stock = stock - p_qty where id = g.id and restaurant_id = s.restaurant_id;
  insert into pos.stock_movements (ingredient_id, qty, kind, note, created_by)
  values (g.id, -p_qty, 'rusak', left(trim(p_reason), 200), s.id);
  perform pos.log(s.id, 'stok_rusak', 'bahan', g.id::text, jsonb_build_object(
    'bahan', g.name, 'jumlah', p_qty, 'alasan', p_reason, 'nilai', round(p_qty * g.last_price)));
  return jsonb_build_object('ok', true);
end $$;

-- Stok opname: hitung fisik. Selisih dengan stok sistem dicatat.
create or replace function public.pos_stock_opname(p_token text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; it jsonb; g pos.ingredients; v_counted numeric; v_diff numeric; v_result jsonb := '[]'::jsonb;
begin
  s := pos.auth(p_token);
  if p_items is null or jsonb_typeof(p_items) <> 'array' then raise exception 'Data opname tidak valid'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    select * into g from pos.ingredients
    where id = (it->>'ingredient_id')::uuid and restaurant_id = s.restaurant_id for update;
    if not found then raise exception 'Bahan tidak ditemukan'; end if;
    v_counted := (it->>'counted')::numeric;
    if v_counted is null or v_counted < 0 then raise exception 'Hitungan % tidak valid', g.name; end if;
    v_diff := v_counted - g.stock;
    if v_diff <> 0 then
      update pos.ingredients set stock = v_counted where id = g.id and restaurant_id = s.restaurant_id;
      insert into pos.stock_movements (ingredient_id, qty, kind, note, created_by)
      values (g.id, v_diff, 'opname', 'sistem ' || g.stock || ', fisik ' || v_counted, s.id);
    end if;
    v_result := v_result || jsonb_build_object('bahan', g.name, 'sistem', g.stock, 'fisik', v_counted, 'selisih', v_diff,
      'nilai_selisih', round(v_diff * g.last_price));
  end loop;
  perform pos.log(s.id, 'stok_opname', null, null, jsonb_build_object('hasil', v_result));
  if s.role = 'owner' then return jsonb_build_object('result', v_result); end if;
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- API: laporan owner
-- ---------------------------------------------------------------------

create or replace function public.pos_report_summary(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; a timestamptz; b timestamptz; v_open pos.shifts; v_rid uuid;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  v_rid := s.restaurant_id;
  a := pos.day_start(p_from); b := pos.day_end(p_to);
  v_open := pos.open_shift();
  return jsonb_build_object(
    'sales', (select jsonb_build_object('count', count(*), 'total', coalesce(sum(total), 0),
                'discount', coalesce(sum(discount), 0))
              from pos.orders where restaurant_id = v_rid and status = 'paid' and paid_at >= a and paid_at < b),
    'by_method', coalesce((select jsonb_object_agg(payment_method, t) from (
                 select payment_method, sum(total) t from pos.orders
                 where restaurant_id = v_rid and status = 'paid' and paid_at >= a and paid_at < b
                 group by payment_method) x), '{}'::jsonb),
    'voids', (select jsonb_build_object('orders', count(*), 'value', coalesce(sum(coalesce(total, 0)), 0))
              from pos.orders where restaurant_id = v_rid and status = 'void' and voided_at >= a and voided_at < b),
    'void_items', (select jsonb_build_object('count', count(*), 'value', coalesce(sum(price * qty), 0))
                   from pos.order_items where restaurant_id = v_rid and status = 'void' and voided_at >= a and voided_at < b),
    'purchases', (select jsonb_build_object('total', coalesce(sum(total), 0),
                    'laci', coalesce(sum(total) filter (where source = 'laci'), 0),
                    'owner', coalesce(sum(total) filter (where source = 'owner'), 0))
                  from pos.purchases where restaurant_id = v_rid and created_at >= a and created_at < b),
    'cash_diff', (select jsonb_build_object('shifts', count(*), 'total', coalesce(sum(counted_cash - expected_cash), 0),
                    'short', coalesce(sum(counted_cash - expected_cash) filter (where counted_cash < expected_cash), 0))
                  from pos.shifts where restaurant_id = v_rid and closed_at >= a and closed_at < b),
    'waste_value', (select coalesce(round(sum(-m.qty * g.last_price)), 0)
                    from pos.stock_movements m join pos.ingredients g on g.id = m.ingredient_id
                    where m.restaurant_id = v_rid and m.kind = 'rusak' and m.created_at >= a and m.created_at < b),
    'opname_value', (select coalesce(round(sum(m.qty * g.last_price)), 0)
                     from pos.stock_movements m join pos.ingredients g on g.id = m.ingredient_id
                     where m.restaurant_id = v_rid and m.kind = 'opname' and m.created_at >= a and m.created_at < b),
    'reprints', (select count(*) from pos.audit_log where restaurant_id = v_rid
                 and action in ('struk_cetak_ulang', 'tiket_dapur_ulang') and at >= a and at < b),
    'failed_logins', (select count(*) from pos.audit_log where restaurant_id = v_rid
                      and action in ('login_gagal', 'persetujuan_gagal') and at >= a and at < b),
    'top_items', coalesce((select jsonb_agg(x order by x.qty desc) from (
                   select i.name, sum(i.qty) qty, sum(i.qty * i.price) value
                   from pos.order_items i join pos.orders o on o.id = i.order_id
                   where o.restaurant_id = v_rid and i.restaurant_id = v_rid
                     and o.status = 'paid' and i.status = 'active' and o.paid_at >= a and o.paid_at < b
                   group by i.name order by sum(i.qty) desc limit 10) x), '[]'::jsonb),
    'open_shift', case when v_open.id is null then null else jsonb_build_object(
                    'opened_at', v_open.opened_at, 'opened_by', (select name from pos.staff where id = v_open.opened_by),
                    'opening_cash', v_open.opening_cash, 'expected_now', pos.shift_expected(v_open.id),
                    'open_orders', (select count(*) from pos.orders where restaurant_id = v_rid and status = 'open')) end,
    'low_stock', coalesce((select jsonb_agg(jsonb_build_object('name', name, 'unit', unit, 'stock', stock,
                   'min_stock', min_stock) order by name)
                 from pos.ingredients where restaurant_id = v_rid and active and stock <= min_stock), '[]'::jsonb)
  );
end $$;

create or replace function public.pos_report_shifts(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', sh.id, 'opened_at', sh.opened_at, 'closed_at', sh.closed_at,
      'opened_by', ob.name, 'closed_by', cb.name, 'opening_cash', sh.opening_cash,
      'expected', coalesce(sh.expected_cash, pos.shift_expected(sh.id)), 'counted', sh.counted_cash,
      'diff', sh.counted_cash - sh.expected_cash, 'note', sh.note,
      'cash_sales', (select coalesce(sum(total), 0) from pos.orders where restaurant_id = sh.restaurant_id
                     and paid_shift_id = sh.id and status = 'paid' and payment_method = 'tunai'),
      'noncash_sales', (select coalesce(sum(total), 0) from pos.orders where restaurant_id = sh.restaurant_id
                        and paid_shift_id = sh.id and status = 'paid' and payment_method <> 'tunai'),
      'cash_in', (select coalesce(sum(amount), 0) from pos.cash_movements where restaurant_id = sh.restaurant_id
                  and shift_id = sh.id and kind = 'masuk'),
      'cash_out', (select coalesce(sum(amount), 0) from pos.cash_movements where restaurant_id = sh.restaurant_id
                   and shift_id = sh.id and kind = 'keluar')
    ) order by sh.opened_at desc)
    from pos.shifts sh join pos.staff ob on ob.id = sh.opened_by left join pos.staff cb on cb.id = sh.closed_by
    where sh.restaurant_id = s.restaurant_id
      and sh.opened_at < pos.day_end(p_to) and coalesce(sh.closed_at, now()) >= pos.day_start(p_from)), '[]'::jsonb);
end $$;

-- Daftar kejadian yang perlu diperhatikan: batal, diskon, cetak ulang.
create or replace function public.pos_report_exceptions(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(jsonb_build_object('at', l.at, 'action', l.action, 'by', st.name,
      'details', l.details) order by l.at desc)
    from pos.audit_log l left join pos.staff st on st.id = l.staff_id
    where l.restaurant_id = s.restaurant_id
      and l.at >= pos.day_start(p_from) and l.at < pos.day_end(p_to)
      and l.action in ('item_batal', 'order_batal', 'diskon', 'struk_cetak_ulang', 'tiket_dapur_ulang',
                       'persetujuan_gagal', 'login_gagal', 'login_email_gagal', 'item_hapus_draf', 'stok_rusak', 'kas_keluar', 'kas_masuk',
                       'perangkat_aktif', 'perangkat_cabut')), '[]'::jsonb);
end $$;

-- Rekonsiliasi stok per bahan: belanja masuk vs terpakai penjualan vs rusak vs selisih opname.
create or replace function public.pos_report_stock(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; a timestamptz; b timestamptz;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  a := pos.day_start(p_from); b := pos.day_end(p_to);
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', g.id, 'name', g.name, 'unit', g.unit, 'stock', g.stock, 'last_price', g.last_price,
      'belanja', coalesce(x.belanja, 0), 'penjualan', coalesce(-x.penjualan, 0),
      'rusak', coalesce(-x.rusak, 0), 'opname', coalesce(x.opname, 0),
      'opname_value', round(coalesce(x.opname, 0) * g.last_price)
    ) order by coalesce(x.opname, 0) * g.last_price, g.name)
    from pos.ingredients g
    left join (
      select ingredient_id,
        sum(qty) filter (where kind = 'belanja') belanja,
        sum(qty) filter (where kind = 'penjualan') penjualan,
        sum(qty) filter (where kind = 'rusak') rusak,
        sum(qty) filter (where kind = 'opname') opname
      from pos.stock_movements
      where restaurant_id = s.restaurant_id and created_at >= a and created_at < b
      group by ingredient_id
    ) x on x.ingredient_id = g.id
    where g.restaurant_id = s.restaurant_id and (g.active or x.ingredient_id is not null)), '[]'::jsonb);
end $$;

create or replace function public.pos_audit_list(p_token text, p_from date, p_to date, p_staff_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('id', l.id, 'at', l.at, 'action', l.action, 'by', st.name,
      'entity', l.entity, 'details', l.details) x
    from pos.audit_log l left join pos.staff st on st.id = l.staff_id
    where l.restaurant_id = s.restaurant_id
      and l.at >= pos.day_start(p_from) and l.at < pos.day_end(p_to)
      and (p_staff_id is null or l.staff_id = p_staff_id)
    order by l.at desc limit 1000) y), '[]'::jsonb);
end $$;

create or replace function public.pos_orders_report(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(pos.order_json(o.id) order by o.no desc)
    from pos.orders o where o.restaurant_id = s.restaurant_id
      and o.created_at >= pos.day_start(p_from) and o.created_at < pos.day_end(p_to)), '[]'::jsonb);
end $$;

-- Dashboard owner: daftar pembatalan, diskon, hapus draf, cetak ulang, PIN salah.
-- Tiap baris membawa id order supaya owner bisa membuka rincian transaksinya.
create or replace function public.pos_report_events(p_token text, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('id', l.id, 'at', l.at, 'action', l.action, 'by', st.name,
      'approved_by', ap.name, 'order_id', o.id, 'order_no', coalesce(o.no, (l.details->>'no')::bigint),
      'order_label', o.label, 'order_status', o.status, 'details', l.details) x
    from pos.audit_log l
    left join pos.staff st on st.id = l.staff_id
    left join pos.staff ap on ap.restaurant_id = l.restaurant_id
      and ap.id::text = l.details->>'disetujui'
    left join pos.orders o on o.restaurant_id = l.restaurant_id and l.entity = 'order' and o.id::text = l.entity_id
    where l.restaurant_id = s.restaurant_id
      and l.at >= pos.day_start(p_from) and l.at < pos.day_end(p_to)
      and l.action in ('order_batal', 'item_batal', 'diskon', 'item_hapus_draf', 'struk_cetak_ulang',
                       'tiket_dapur_ulang', 'persetujuan_gagal', 'login_gagal')
    order by l.at desc limit 1000) y), '[]'::jsonb);
end $$;

-- Rincian lengkap satu transaksi untuk owner: semua item (termasuk yang dihapus/dibatalkan),
-- siapa membuat/membatalkan/menyetujui, shift, dan riwayat kejadian dari log audit.
create or replace function public.pos_order_detail(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  select * into o from pos.orders where id = p_order_id and restaurant_id = s.restaurant_id;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  return pos.order_json(o.id) || jsonb_build_object(
    'voided_by', (select name from pos.staff where id = o.voided_by),
    'void_approved_by', (select name from pos.staff where id = o.void_approved_by),
    'discount_by', (select name from pos.staff where id = o.discount_by),
    'discount_approved_by', (select name from pos.staff where id = o.discount_approved_by),
    'shift', (select jsonb_build_object('opened_at', sh.opened_at, 'closed_at', sh.closed_at, 'opened_by', st.name)
              from pos.shifts sh join pos.staff st on st.id = sh.opened_by where sh.id = o.shift_id),
    'all_items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', i.id, 'name', i.name, 'price', i.price, 'qty', i.qty, 'note', i.note, 'status', i.status,
        'ticket_no', i.ticket_no, 'served_at', i.served_at, 'created_at', i.created_at, 'created_by', cb.name,
        'void_reason', i.void_reason, 'voided_at', i.voided_at, 'voided_by', vb.name, 'void_approved_by', va.name
      ) order by i.created_at, i.name)
      from pos.order_items i
      join pos.staff cb on cb.id = i.created_by
      left join pos.staff vb on vb.id = i.voided_by
      left join pos.staff va on va.id = i.void_approved_by
      where i.restaurant_id = o.restaurant_id and i.order_id = o.id), '[]'::jsonb),
    'timeline', coalesce((
      select jsonb_agg(jsonb_build_object('at', l.at, 'action', l.action, 'by', st.name,
        'approved_by', ap.name, 'details', l.details - 'items') order by l.at, l.id)
      from pos.audit_log l
      left join pos.staff st on st.id = l.staff_id
      left join pos.staff ap on ap.restaurant_id = l.restaurant_id and ap.id::text = l.details->>'disetujui'
      where l.restaurant_id = o.restaurant_id and l.at >= o.created_at - interval '1 minute'
        and ((l.entity = 'order' and l.entity_id = o.id::text)
          or (l.action = 'persetujuan_gagal' and l.details->>'untuk' in
              ('batal order #' || o.no, 'batal item order #' || o.no, 'diskon order #' || o.no)))), '[]'::jsonb)
  );
end $$;

-- ---------------------------------------------------------------------
-- API: panel admin aplikasi (pemilik aplikasi, bukan owner resto)
-- Admin hanya melihat ringkasan tiap resto, bukan isi transaksinya.
-- ---------------------------------------------------------------------

create or replace function public.pos_admin_login(p_email text, p_password text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v record; v_token text;
begin
  select * into v from pos.account_verify(p_email, p_password);
  if v.err is not null then return pos.fail(v.err); end if;
  if not (v.a).is_admin then return pos.fail('Akun ini bukan akun admin aplikasi'); end if;
  v_token := pos.new_token();
  insert into pos.admin_sessions (token_hash, account_id, expires_at)
  values (pos.hash_token(v_token), (v.a).id, now() + interval '12 hours');
  return jsonb_build_object('token', v_token, 'name', (v.a).name, 'email', (v.a).email);
end $$;

create or replace function public.pos_admin_logout(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts;
begin
  a := pos.admin_auth(p_token);
  update pos.admin_sessions set revoked_at = now() where token_hash = pos.hash_token(p_token);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_admin_overview(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts;
begin
  a := pos.admin_auth(p_token);
  return jsonb_build_object(
    'admin', jsonb_build_object('name', a.name, 'email', a.email),
    'platform', (select jsonb_build_object('signup_mode', signup_mode, 'trial_days', trial_days) from pos.platform where id = 1),
    'restaurants', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'name', r.name, 'phone', r.phone, 'address', r.address, 'status', r.status,
        'active_until', r.active_until, 'admin_note', r.admin_note, 'created_at', r.created_at,
        'blocked', pos.restaurant_block(r.id),
        'owner_email', (select email from pos.accounts where restaurant_id = r.id order by created_at limit 1),
        'owner_name', (select name from pos.staff where restaurant_id = r.id and role = 'owner' and active order by created_at limit 1),
        'staff_count', (select count(*) from pos.staff where restaurant_id = r.id and active),
        'device_count', (select count(*) from pos.devices where restaurant_id = r.id and revoked_at is null),
        'menu_count', (select count(*) from pos.menu_items where restaurant_id = r.id and active),
        'orders_30d', (select count(*) from pos.orders where restaurant_id = r.id and status = 'paid'
                       and paid_at > now() - interval '30 days'),
        'last_activity', (select max(at) from pos.audit_log where restaurant_id = r.id)
      ) order by r.status = 'menunggu' desc, r.created_at desc) from pos.restaurants r), '[]'::jsonb),
    'db_size_mb', round(pg_database_size(current_database()) / 1048576.0, 1)
  );
end $$;

create or replace function public.pos_admin_restaurant_save(p_token text, p_id uuid, p_status text,
  p_active_until date, p_note text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts; old pos.restaurants;
begin
  a := pos.admin_auth(p_token);
  if p_status not in ('menunggu', 'aktif', 'nonaktif') then raise exception 'Status tidak valid'; end if;
  select * into old from pos.restaurants where id = p_id for update;
  if not found then raise exception 'Restoran tidak ditemukan'; end if;
  update pos.restaurants set status = p_status, active_until = p_active_until,
    admin_note = left(coalesce(p_note, ''), 500) where id = p_id;
  perform pos.log(null, 'admin_ubah_langganan', 'restaurant', p_id::text, jsonb_build_object(
    'admin', a.email, 'status_lama', old.status, 'status', p_status,
    'berlaku_sampai_lama', old.active_until, 'berlaku_sampai', p_active_until), p_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_admin_reset_password(p_token text, p_restaurant_id uuid, p_new_password text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts; v_id uuid;
begin
  a := pos.admin_auth(p_token);
  perform pos.check_password_format(p_new_password);
  select id into v_id from pos.accounts where restaurant_id = p_restaurant_id order by created_at limit 1;
  if v_id is null then raise exception 'Restoran ini belum punya akun email'; end if;
  update pos.accounts set password_hash = crypt(p_new_password, gen_salt('bf')), failed_attempts = 0, locked_until = null
  where id = v_id;
  perform pos.log(null, 'admin_reset_password', 'account', v_id::text, jsonb_build_object('admin', a.email), p_restaurant_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_admin_platform_save(p_token text, p_signup_mode text, p_trial_days int)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare a pos.accounts;
begin
  a := pos.admin_auth(p_token);
  if p_signup_mode not in ('persetujuan', 'trial') then raise exception 'Mode pendaftaran tidak valid'; end if;
  if p_trial_days is null or p_trial_days < 1 or p_trial_days > 365 then raise exception 'Lama trial 1 sampai 365 hari'; end if;
  update pos.platform set signup_mode = p_signup_mode, trial_days = p_trial_days where id = 1;
  return jsonb_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Hak akses: hanya fungsi public.pos_* yang bisa dipanggil aplikasi.
-- ---------------------------------------------------------------------

revoke all on all functions in schema pos from public;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'pos\_%' loop
    execute format('revoke all on function %s from public', f.sig);
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;
