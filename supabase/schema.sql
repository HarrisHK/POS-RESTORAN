-- =====================================================================
-- POS Restoran - skema database Supabase
--
-- Cara pakai: buka Supabase > SQL Editor, tempel seluruh file ini, Run.
-- Lalu buat akun owner pertama (ganti nama dan PIN):
--   select pos.create_owner('Nama Owner', '123456');
--
-- Desain keamanan:
--   * Semua tabel ada di schema "pos" yang TIDAK dibuka ke API publik.
--   * Aplikasi hanya bisa memanggil fungsi public.pos_* (RPC). Setiap
--     fungsi memeriksa sesi login pegawai (PIN) dan menulis log audit.
--   * Tidak ada fungsi untuk menghapus order, item, belanja, atau log.
--     Pembatalan (void) dan diskon wajib PIN owner.
--   * Log audit dan mutasi stok dikunci trigger: tidak bisa diubah/dihapus.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists pos;
revoke all on schema pos from public;

-- ---------------------------------------------------------------------
-- Tabel
-- ---------------------------------------------------------------------

create table if not exists pos.settings (
  id int primary key default 1 check (id = 1),
  name text not null default 'Restoran Saya',
  address text not null default '',
  phone text not null default '',
  receipt_footer text not null default 'Terima kasih atas kunjungan Anda',
  timezone text not null default 'Asia/Jakarta'
);
insert into pos.settings (id) values (1) on conflict do nothing;

create table if not exists pos.staff (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  role text not null check (role in ('owner', 'kasir')),
  pin_hash text not null,
  active boolean not null default true,
  failed_attempts int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists staff_name_active on pos.staff (lower(name)) where active;

create table if not exists pos.sessions (
  token_hash text primary key,
  staff_id uuid not null references pos.staff(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz
);

create table if not exists pos.menu_items (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text not null default 'Lainnya',
  price bigint not null check (price >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists pos.ingredients (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  unit text not null,
  stock numeric(14, 3) not null default 0,
  min_stock numeric(14, 3) not null default 0,
  last_price numeric(14, 2) not null default 0,  -- harga beli terakhir per satuan
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists pos.recipes (
  menu_item_id uuid not null references pos.menu_items(id),
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null check (qty > 0),
  primary key (menu_item_id, ingredient_id)
);

create table if not exists pos.shifts (
  id uuid primary key default gen_random_uuid(),
  opened_by uuid not null references pos.staff(id),
  opened_at timestamptz not null default now(),
  opening_cash bigint not null check (opening_cash >= 0),
  closed_by uuid references pos.staff(id),
  closed_at timestamptz,
  counted_cash bigint,
  expected_cash bigint,
  note text
);
-- Hanya satu laci kas: hanya boleh satu shift terbuka.
create unique index if not exists one_open_shift on pos.shifts ((true)) where closed_at is null;

create table if not exists pos.orders (
  id uuid primary key default gen_random_uuid(),
  no bigserial unique,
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
  order_id uuid not null references pos.orders(id),
  menu_item_id uuid not null references pos.menu_items(id),
  name text not null,
  price bigint not null,
  qty int not null check (qty > 0),
  note text not null default '',
  status text not null default 'active' check (status in ('active', 'void')),
  ticket_no int,               -- nomor tiket dapur saat item dicetak ke dapur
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
  purchase_id uuid not null references pos.purchases(id),
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null check (qty > 0),
  unit_price numeric(14, 2) not null check (unit_price >= 0),
  subtotal bigint not null
);

create table if not exists pos.stock_movements (
  id bigserial primary key,
  ingredient_id uuid not null references pos.ingredients(id),
  qty numeric(14, 3) not null,  -- positif = masuk, negatif = keluar
  kind text not null check (kind in ('belanja', 'penjualan', 'rusak', 'opname')),
  ref_id uuid,
  note text not null default '',
  created_by uuid not null references pos.staff(id),
  created_at timestamptz not null default now()
);
create index if not exists stock_movements_at on pos.stock_movements (created_at);

create table if not exists pos.audit_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  staff_id uuid references pos.staff(id),
  action text not null,
  entity text,
  entity_id text,
  details jsonb not null default '{}'
);
create index if not exists audit_log_at on pos.audit_log (at);

alter table pos.settings enable row level security;
alter table pos.staff enable row level security;
alter table pos.sessions enable row level security;
alter table pos.menu_items enable row level security;
alter table pos.ingredients enable row level security;
alter table pos.recipes enable row level security;
alter table pos.shifts enable row level security;
alter table pos.orders enable row level security;
alter table pos.order_items enable row level security;
alter table pos.cash_movements enable row level security;
alter table pos.purchases enable row level security;
alter table pos.purchase_items enable row level security;
alter table pos.stock_movements enable row level security;
alter table pos.audit_log enable row level security;

-- Log audit dan mutasi stok tidak boleh diubah atau dihapus.
create or replace function pos.forbid_change() returns trigger language plpgsql as $$
begin
  raise exception 'Data ini tidak boleh diubah atau dihapus';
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

create or replace function pos.tz() returns text language sql stable as $$
  select timezone from pos.settings where id = 1
$$;

create or replace function pos.day_start(d date) returns timestamptz language sql stable as $$
  select (d::timestamp) at time zone pos.tz()
$$;

create or replace function pos.day_end(d date) returns timestamptz language sql stable as $$
  select ((d + 1)::timestamp) at time zone pos.tz()
$$;

create or replace function pos.log(p_staff uuid, p_action text, p_entity text, p_entity_id text, p_details jsonb default '{}')
returns void language sql as $$
  insert into pos.audit_log (staff_id, action, entity, entity_id, details)
  values (p_staff, p_action, p_entity, p_entity_id, coalesce(p_details, '{}'));
$$;

create or replace function pos.check_pin_format(p_pin text) returns void language plpgsql as $$
begin
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then
    raise exception 'PIN harus 4 sampai 6 angka';
  end if;
end $$;

create or replace function pos.create_owner(p_name text, p_pin text) returns uuid
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_id uuid;
begin
  perform pos.check_pin_format(p_pin);
  insert into pos.staff (name, role, pin_hash)
  values (trim(p_name), 'owner', crypt(p_pin, gen_salt('bf')))
  returning id into v_id;
  perform pos.log(null, 'owner_dibuat', 'staff', v_id::text, jsonb_build_object('name', p_name));
  return v_id;
end $$;

-- Validasi token sesi. Mengembalikan data pegawai yang login.
create or replace function pos.auth(p_token text) returns pos.staff
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  select st.* into s
  from pos.sessions se join pos.staff st on st.id = se.staff_id
  where se.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex')
    and se.revoked_at is null and se.expires_at > now() and st.active;
  if not found then
    raise exception 'SESI_HABIS: Sesi login habis, silakan login ulang';
  end if;
  return s;
end $$;

create or replace function pos.require_owner(s pos.staff) returns void language plpgsql as $$
begin
  if s.role <> 'owner' then
    raise exception 'Hanya owner yang boleh melakukan ini';
  end if;
end $$;

create or replace function pos.open_shift() returns pos.shifts language sql stable as $$
  select * from pos.shifts where closed_at is null limit 1
$$;

-- Persetujuan owner dengan PIN. Mengembalikan id owner, atau null jika salah.
-- Kegagalan dicatat; 5 kali gagal dalam 15 menit mengunci persetujuan.
create or replace function pos.approval_locked() returns boolean language sql stable as $$
  select count(*) >= 5 from pos.audit_log
  where action = 'persetujuan_gagal' and at > now() - interval '15 minutes'
$$;

create or replace function pos.approve(p_pin text, p_requester uuid, p_what text) returns uuid
language plpgsql security definer set search_path = pos, extensions, public as $$
declare v_owner uuid;
begin
  select id into v_owner from pos.staff
  where role = 'owner' and active and p_pin is not null and pin_hash = crypt(p_pin, pin_hash)
  limit 1;
  if v_owner is null then
    perform pos.log(p_requester, 'persetujuan_gagal', null, null, jsonb_build_object('untuk', p_what));
  end if;
  return v_owner;
end $$;

create or replace function pos.fail(p_msg text) returns jsonb language sql immutable as $$
  select jsonb_build_object('ok', false, 'error', p_msg)
$$;

create or replace function pos.order_subtotal(p_order uuid) returns bigint language sql stable as $$
  select coalesce(sum(price * qty), 0)::bigint from pos.order_items where order_id = p_order and status = 'active'
$$;

create or replace function pos.shift_expected(p_shift uuid) returns bigint language sql stable as $$
  select sh.opening_cash
    + coalesce((select sum(o.total) from pos.orders o
                where o.paid_shift_id = sh.id and o.payment_method = 'tunai' and o.status = 'paid'), 0)
    + coalesce((select sum(case when m.kind = 'masuk' then m.amount else -m.amount end)
                from pos.cash_movements m where m.shift_id = sh.id), 0)
  from pos.shifts sh where sh.id = p_shift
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
      from pos.order_items i where i.order_id = o.id), '[]'::jsonb)
  )
  from pos.orders o
  join pos.staff cb on cb.id = o.created_by
  left join pos.staff pb on pb.id = o.paid_by
  where o.id = p_order
$$;

-- Tambah item ke order (dipakai saat buat order dan tambah item).
create or replace function pos.add_items(p_order uuid, p_items jsonb, p_staff uuid) returns int
language plpgsql security definer set search_path = pos, extensions, public as $$
declare it jsonb; m pos.menu_items; v_qty int; v_count int := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Order belum ada itemnya';
  end if;
  for it in select * from jsonb_array_elements(p_items) loop
    select * into m from pos.menu_items where id = (it->>'menu_item_id')::uuid and active;
    if not found then raise exception 'Menu tidak ditemukan atau tidak aktif'; end if;
    v_qty := (it->>'qty')::int;
    if v_qty is null or v_qty <= 0 or v_qty > 999 then raise exception 'Jumlah item tidak valid'; end if;
    insert into pos.order_items (order_id, menu_item_id, name, price, qty, note, created_by)
    values (p_order, m.id, m.name, m.price, v_qty, left(coalesce(it->>'note', ''), 200), p_staff);
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

revoke all on all functions in schema pos from public;

-- ---------------------------------------------------------------------
-- API: login dan sesi
-- ---------------------------------------------------------------------

create or replace function public.pos_staff_list() returns jsonb
language sql security definer set search_path = pos, public as $$
  select jsonb_build_object(
    'restaurant', (select name from pos.settings where id = 1),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role) order by role desc, name)
                       from pos.staff where active), '[]'::jsonb))
$$;

create or replace function public.pos_login(p_staff_id uuid, p_pin text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_token text;
begin
  select * into s from pos.staff where id = p_staff_id and active for update;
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
    perform pos.log(s.id, 'login_gagal', 'staff', s.id::text);
    return pos.fail('PIN salah');
  end if;
  update pos.staff set failed_attempts = 0, locked_until = null where id = s.id;
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into pos.sessions (token_hash, staff_id, expires_at)
  values (encode(digest(v_token, 'sha256'), 'hex'), s.id, now() + interval '16 hours');
  perform pos.log(s.id, 'login', 'staff', s.id::text);
  return jsonb_build_object('token', v_token,
    'staff', jsonb_build_object('id', s.id, 'name', s.name, 'role', s.role));
end $$;

create or replace function public.pos_logout(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  update pos.sessions set revoked_at = now()
  where token_hash = encode(digest(p_token, 'sha256'), 'hex');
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
    'settings', (select to_jsonb(st) from pos.settings st where id = 1),
    'shift', case when sh.id is null then null else jsonb_build_object(
      'id', sh.id, 'opened_at', sh.opened_at, 'opened_by', (select name from pos.staff where id = sh.opened_by),
      'opening_cash', sh.opening_cash) end);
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
  select count(*) into v_open from pos.orders where status = 'open';
  if v_open > 0 then
    raise exception 'Masih ada % order belum dibayar. Selesaikan atau batalkan dulu sebelum tutup shift.', v_open;
  end if;
  v_expected := pos.shift_expected(sh.id);
  update pos.shifts set closed_at = now(), closed_by = s.id, counted_cash = p_counted_cash,
    expected_cash = v_expected, note = left(coalesce(p_note, ''), 500)
  where id = sh.id;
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
    where m.shift_id = sh.id), '[]'::jsonb);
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
                where r.menu_item_id = m.id), '[]'::jsonb)
    ) order by m.category, m.name)
    from pos.menu_items m where m.active or s.role = 'owner'), '[]'::jsonb);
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
    select * into old from pos.menu_items where id = p_id;
    if not found then raise exception 'Menu tidak ditemukan'; end if;
    update pos.menu_items set name = trim(p_name), category = coalesce(nullif(trim(p_category), ''), 'Lainnya'),
      price = p_price, active = coalesce(p_active, true) where id = p_id;
    v_id := p_id;
    perform pos.log(s.id, 'menu_ubah', 'menu', v_id::text, jsonb_build_object(
      'nama', p_name, 'harga_lama', old.price, 'harga_baru', p_price, 'aktif', p_active));
  end if;
  if p_recipe is not null then
    delete from pos.recipes where menu_item_id = v_id;
    for r in select * from jsonb_array_elements(p_recipe) loop
      if (r->>'qty')::numeric > 0 then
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
    from pos.ingredients where active or s.role = 'owner'), '[]'::jsonb);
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
      active = coalesce(p_active, true) where id = p_id returning id into v_id;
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
    from pos.staff), '[]'::jsonb);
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
    where id = p_id returning id into v_id;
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
  p_footer text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  update pos.settings set name = coalesce(nullif(trim(p_name), ''), name), address = coalesce(p_address, ''),
    phone = coalesce(p_phone, ''), receipt_footer = coalesce(p_footer, '') where id = 1;
  perform pos.log(s.id, 'pengaturan_ubah', 'settings', '1', jsonb_build_object('nama', p_name));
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
    select id into v_id from pos.ingredients where lower(name) = lower(trim(it->>'name')) order by active desc limit 1;
    if v_id is null then
      insert into pos.ingredients (name, unit, min_stock) values (trim(it->>'name'), trim(it->>'unit'), coalesce((it->>'min_stock')::numeric, 0));
      n_ing_new := n_ing_new + 1;
    else
      update pos.ingredients set unit = trim(it->>'unit'), active = true,
        min_stock = coalesce((it->>'min_stock')::numeric, min_stock) where id = v_id;
      n_ing_upd := n_ing_upd + 1;
    end if;
  end loop;
  for it in select * from jsonb_array_elements(coalesce(p_menu, '[]'::jsonb)) loop
    if coalesce(trim(it->>'name'), '') = '' then raise exception 'Ada menu tanpa nama'; end if;
    if (it->>'price') is null or (it->>'price')::bigint < 0 then raise exception 'Harga menu "%" tidak valid', it->>'name'; end if;
    select id, price into v_id, v_old from pos.menu_items where lower(name) = lower(trim(it->>'name')) order by active desc limit 1;
    if v_id is null then
      insert into pos.menu_items (name, category, price)
      values (trim(it->>'name'), coalesce(nullif(trim(it->>'category'), ''), 'Lainnya'), (it->>'price')::bigint)
      returning id into v_id;
      n_menu_new := n_menu_new + 1;
    else
      update pos.menu_items set price = (it->>'price')::bigint, active = true,
        category = coalesce(nullif(trim(it->>'category'), ''), category) where id = v_id;
      n_menu_upd := n_menu_upd + 1;
      if v_old <> (it->>'price')::bigint then
        n_price := n_price + 1;
        perform pos.log(s.id, 'menu_ubah', 'menu', v_id::text, jsonb_build_object(
          'nama', it->>'name', 'harga_lama', v_old, 'harga_baru', (it->>'price')::bigint, 'lewat', 'impor'));
      end if;
    end if;
    if jsonb_typeof(it->'recipe') = 'array' then
      delete from pos.recipes where menu_item_id = v_id;
      for r in select * from jsonb_array_elements(it->'recipe') loop
        select id into v_ing from pos.ingredients where lower(name) = lower(trim(r->>'ingredient')) and active limit 1;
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
declare s pos.staff; sh pos.shifts; v_id uuid;
begin
  s := pos.auth(p_token);
  sh := pos.open_shift();
  if sh.id is null then raise exception 'Buka shift kasir dulu sebelum menerima order'; end if;
  insert into pos.orders (label, shift_id, created_by) values (left(coalesce(trim(p_label), ''), 60), sh.id, s.id)
  returning id into v_id;
  perform pos.add_items(v_id, p_items, s.id);
  perform pos.log(s.id, 'order_buat', 'order', v_id::text, jsonb_build_object(
    'label', p_label, 'items', p_items, 'subtotal', pos.order_subtotal(v_id)));
  return pos.order_json(v_id);
end $$;

create or replace function public.pos_order_add_items(p_token text, p_order_id uuid, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders;
begin
  s := pos.auth(p_token);
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  perform pos.add_items(o.id, p_items, s.id);
  perform pos.log(s.id, 'order_tambah_item', 'order', o.id::text, jsonb_build_object('no', o.no, 'items', p_items));
  return pos.order_json(o.id);
end $$;

create or replace function public.pos_order_get(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  return pos.order_json(p_order_id);
end $$;

-- Order terbuka + order hari ini.
create or replace function public.pos_order_list(p_token text) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; v_today date := (now() at time zone pos.tz())::date;
begin
  s := pos.auth(p_token);
  return coalesce((select jsonb_agg(pos.order_json(o.id) order by o.status = 'open' desc, o.no desc)
    from pos.orders o
    where o.status = 'open' or o.created_at >= pos.day_start(v_today)), '[]'::jsonb);
end $$;

-- Tiket dapur: ambil item yang belum pernah dicetak, beri nomor tiket.
create or replace function public.pos_kitchen_ticket(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders; v_ticket int; v_items jsonb;
begin
  s := pos.auth(p_token);
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  select coalesce(max(ticket_no), 0) + 1 into v_ticket from pos.order_items where order_id = o.id;
  with upd as (
    update pos.order_items set ticket_no = v_ticket
    where order_id = o.id and ticket_no is null and status = 'active'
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
  select * into o from pos.orders where id = p_order_id;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  select jsonb_agg(jsonb_build_object('name', name, 'qty', qty, 'note', note) order by created_at, name)
  into v_items from pos.order_items where order_id = o.id and status = 'active';
  perform pos.log(s.id, 'tiket_dapur_ulang', 'order', o.id::text, jsonb_build_object('no', o.no));
  return jsonb_build_object('order_no', o.no, 'label', o.label, 'ticket_no', null, 'reprint', true,
    'items', coalesce(v_items, '[]'::jsonb), 'printed_at', now(), 'by', s.name);
end $$;

create or replace function public.pos_item_served(p_token text, p_item_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  update pos.order_items set served_at = coalesce(served_at, now()) where id = p_item_id and status = 'active';
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.pos_order_void_item(p_token text, p_item_id uuid, p_reason text, p_owner_pin text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; i pos.order_items; o pos.orders; v_owner uuid;
begin
  s := pos.auth(p_token);
  select * into i from pos.order_items where id = p_item_id for update;
  if not found then raise exception 'Item tidak ditemukan'; end if;
  select * into o from pos.orders where id = i.order_id for update;
  if o.status <> 'open' then raise exception 'Order sudah dibayar/dibatalkan. Gunakan batal order.'; end if;
  if i.status = 'void' then raise exception 'Item sudah dibatalkan'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan pembatalan wajib diisi'; end if;
  if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
  v_owner := pos.approve(p_owner_pin, s.id, 'batal item order #' || o.no);
  if v_owner is null then return pos.fail('PIN owner salah'); end if;
  update pos.order_items set status = 'void', void_reason = left(trim(p_reason), 200), voided_by = s.id,
    void_approved_by = v_owner, voided_at = now() where id = i.id;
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
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'Diskon tidak valid'; end if;
  if p_amount > pos.order_subtotal(o.id) then raise exception 'Diskon melebihi total order'; end if;
  if p_amount > 0 and coalesce(trim(p_reason), '') = '' then raise exception 'Alasan diskon wajib diisi'; end if;
  if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
  v_owner := pos.approve(p_owner_pin, s.id, 'diskon order #' || o.no);
  if v_owner is null then return pos.fail('PIN owner salah'); end if;
  update pos.orders set discount = p_amount, discount_reason = nullif(left(trim(coalesce(p_reason, '')), 200), ''),
    discount_by = s.id, discount_approved_by = v_owner where id = o.id;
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
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  if o.status <> 'open' then raise exception 'Order sudah dibayar atau dibatalkan'; end if;
  if p_method not in ('tunai', 'qris', 'transfer', 'debit') then raise exception 'Metode bayar tidak valid'; end if;
  v_total := pos.order_subtotal(o.id) - o.discount;
  if v_total < 0 then raise exception 'Total tidak valid'; end if;
  if not exists (select 1 from pos.order_items where order_id = o.id and status = 'active') then
    raise exception 'Order tidak punya item aktif';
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
  where id = o.id;
  -- Kurangi stok bahan sesuai resep.
  for r in
    select rc.ingredient_id, sum(rc.qty * i.qty) as used
    from pos.order_items i join pos.recipes rc on rc.menu_item_id = i.menu_item_id
    where i.order_id = o.id and i.status = 'active'
    group by rc.ingredient_id
  loop
    update pos.ingredients set stock = stock - r.used where id = r.ingredient_id;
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
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  if o.status = 'void' then raise exception 'Order sudah dibatalkan'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan pembatalan wajib diisi'; end if;
  if o.status = 'paid' then
    select * into v_shift from pos.shifts where id = o.paid_shift_id;
    if v_shift.closed_at is not null then
      raise exception 'Shift order ini sudah ditutup. Order yang sudah dibayar di shift lama tidak bisa dibatalkan.';
    end if;
  end if;
  if pos.approval_locked() then return pos.fail('Persetujuan owner dikunci 15 menit karena PIN salah berkali-kali'); end if;
  v_owner := pos.approve(p_owner_pin, s.id, 'batal order #' || o.no);
  if v_owner is null then return pos.fail('PIN owner salah'); end if;
  update pos.orders set status = 'void', void_reason = left(trim(p_reason), 200), voided_by = s.id,
    void_approved_by = v_owner, voided_at = now()
  where id = o.id;
  perform pos.log(s.id, 'order_batal', 'order', o.id::text, jsonb_build_object(
    'no', o.no, 'status_sebelum', o.status, 'nilai', coalesce(o.total, pos.order_subtotal(o.id) - o.discount),
    'metode', o.payment_method, 'alasan', p_reason, 'disetujui', v_owner));
  return pos.order_json(o.id);
end $$;

-- Data struk. Cetakan kedua dan seterusnya bertanda CETAK ULANG.
create or replace function public.pos_receipt(p_token text, p_order_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; o pos.orders;
begin
  s := pos.auth(p_token);
  select * into o from pos.orders where id = p_order_id for update;
  if not found then raise exception 'Order tidak ditemukan'; end if;
  update pos.orders set receipt_prints = receipt_prints + 1 where id = o.id;
  perform pos.log(s.id, case when o.receipt_prints = 0 then 'struk_cetak' else 'struk_cetak_ulang' end,
    'order', o.id::text, jsonb_build_object('no', o.no, 'ke', o.receipt_prints + 1, 'status', o.status));
  return pos.order_json(o.id) || jsonb_build_object(
    'print_no', o.receipt_prints + 1, 'printed_by', s.name, 'printed_at', now(),
    'settings', (select to_jsonb(st) from pos.settings st where id = 1));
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
    select * into g from pos.ingredients where id = (it->>'ingredient_id')::uuid and active;
    if not found then raise exception 'Bahan tidak ditemukan'; end if;
    v_qty := (it->>'qty')::numeric;
    v_price := (it->>'unit_price')::numeric;
    if v_qty is null or v_qty <= 0 then raise exception 'Jumlah % tidak valid', g.name; end if;
    if v_price is null or v_price < 0 then raise exception 'Harga % tidak valid', g.name; end if;
    v_sub := round(v_qty * v_price);
    v_total := v_total + v_sub;
    insert into pos.purchase_items (purchase_id, ingredient_id, qty, unit_price, subtotal)
    values (v_id, g.id, v_qty, v_price, v_sub);
    update pos.ingredients set stock = stock + v_qty, last_price = v_price where id = g.id;
    insert into pos.stock_movements (ingredient_id, qty, kind, ref_id, created_by)
    values (g.id, v_qty, 'belanja', v_id, s.id);
  end loop;
  update pos.purchases set total = v_total where id = v_id;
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
                where pi.purchase_id = p.id)
    ) order by p.created_at desc)
    from pos.purchases p join pos.staff st on st.id = p.created_by
    where p.created_at >= pos.day_start(p_from) and p.created_at < pos.day_end(p_to)
      and (s.role = 'owner' or p.created_by = s.id)), '[]'::jsonb);
end $$;

create or replace function public.pos_purchase_photo(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  return jsonb_build_object('photo', (select photo from pos.purchases where id = p_id));
end $$;

-- Bahan rusak/basi/terbuang (dicatat, mengurangi stok).
create or replace function public.pos_stock_waste(p_token text, p_ingredient_id uuid, p_qty numeric, p_reason text)
returns jsonb
language plpgsql security definer set search_path = pos, extensions, public as $$
declare s pos.staff; g pos.ingredients;
begin
  s := pos.auth(p_token);
  select * into g from pos.ingredients where id = p_ingredient_id;
  if not found then raise exception 'Bahan tidak ditemukan'; end if;
  if p_qty is null or p_qty <= 0 then raise exception 'Jumlah tidak valid'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Alasan wajib diisi'; end if;
  update pos.ingredients set stock = stock - p_qty where id = g.id;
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
    select * into g from pos.ingredients where id = (it->>'ingredient_id')::uuid for update;
    if not found then raise exception 'Bahan tidak ditemukan'; end if;
    v_counted := (it->>'counted')::numeric;
    if v_counted is null or v_counted < 0 then raise exception 'Hitungan % tidak valid', g.name; end if;
    v_diff := v_counted - g.stock;
    if v_diff <> 0 then
      update pos.ingredients set stock = v_counted where id = g.id;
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
declare s pos.staff; a timestamptz; b timestamptz; v_open pos.shifts;
begin
  s := pos.auth(p_token);
  perform pos.require_owner(s);
  a := pos.day_start(p_from); b := pos.day_end(p_to);
  v_open := pos.open_shift();
  return jsonb_build_object(
    'sales', (select jsonb_build_object('count', count(*), 'total', coalesce(sum(total), 0),
                'discount', coalesce(sum(discount), 0))
              from pos.orders where status = 'paid' and paid_at >= a and paid_at < b),
    'by_method', coalesce((select jsonb_object_agg(payment_method, t) from (
                 select payment_method, sum(total) t from pos.orders
                 where status = 'paid' and paid_at >= a and paid_at < b group by payment_method) x), '{}'::jsonb),
    'voids', (select jsonb_build_object('orders', count(*), 'value', coalesce(sum(coalesce(total, 0)), 0))
              from pos.orders where status = 'void' and voided_at >= a and voided_at < b),
    'void_items', (select jsonb_build_object('count', count(*), 'value', coalesce(sum(price * qty), 0))
                   from pos.order_items where status = 'void' and voided_at >= a and voided_at < b),
    'purchases', (select jsonb_build_object('total', coalesce(sum(total), 0),
                    'laci', coalesce(sum(total) filter (where source = 'laci'), 0),
                    'owner', coalesce(sum(total) filter (where source = 'owner'), 0))
                  from pos.purchases where created_at >= a and created_at < b),
    'cash_diff', (select jsonb_build_object('shifts', count(*), 'total', coalesce(sum(counted_cash - expected_cash), 0),
                    'short', coalesce(sum(counted_cash - expected_cash) filter (where counted_cash < expected_cash), 0))
                  from pos.shifts where closed_at >= a and closed_at < b),
    'waste_value', (select coalesce(round(sum(-m.qty * g.last_price)), 0)
                    from pos.stock_movements m join pos.ingredients g on g.id = m.ingredient_id
                    where m.kind = 'rusak' and m.created_at >= a and m.created_at < b),
    'opname_value', (select coalesce(round(sum(m.qty * g.last_price)), 0)
                     from pos.stock_movements m join pos.ingredients g on g.id = m.ingredient_id
                     where m.kind = 'opname' and m.created_at >= a and m.created_at < b),
    'reprints', (select count(*) from pos.audit_log where action in ('struk_cetak_ulang', 'tiket_dapur_ulang')
                 and at >= a and at < b),
    'failed_logins', (select count(*) from pos.audit_log where action in ('login_gagal', 'persetujuan_gagal')
                      and at >= a and at < b),
    'top_items', coalesce((select jsonb_agg(x order by x.qty desc) from (
                   select i.name, sum(i.qty) qty, sum(i.qty * i.price) value
                   from pos.order_items i join pos.orders o on o.id = i.order_id
                   where o.status = 'paid' and i.status = 'active' and o.paid_at >= a and o.paid_at < b
                   group by i.name order by sum(i.qty) desc limit 10) x), '[]'::jsonb),
    'open_shift', case when v_open.id is null then null else jsonb_build_object(
                    'opened_at', v_open.opened_at, 'opened_by', (select name from pos.staff where id = v_open.opened_by),
                    'opening_cash', v_open.opening_cash, 'expected_now', pos.shift_expected(v_open.id),
                    'open_orders', (select count(*) from pos.orders where status = 'open')) end,
    'low_stock', coalesce((select jsonb_agg(jsonb_build_object('name', name, 'unit', unit, 'stock', stock,
                   'min_stock', min_stock) order by name)
                 from pos.ingredients where active and stock <= min_stock), '[]'::jsonb)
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
      'cash_sales', (select coalesce(sum(total), 0) from pos.orders where paid_shift_id = sh.id
                     and status = 'paid' and payment_method = 'tunai'),
      'noncash_sales', (select coalesce(sum(total), 0) from pos.orders where paid_shift_id = sh.id
                        and status = 'paid' and payment_method <> 'tunai'),
      'cash_in', (select coalesce(sum(amount), 0) from pos.cash_movements where shift_id = sh.id and kind = 'masuk'),
      'cash_out', (select coalesce(sum(amount), 0) from pos.cash_movements where shift_id = sh.id and kind = 'keluar')
    ) order by sh.opened_at desc)
    from pos.shifts sh join pos.staff ob on ob.id = sh.opened_by left join pos.staff cb on cb.id = sh.closed_by
    where sh.opened_at < pos.day_end(p_to) and coalesce(sh.closed_at, now()) >= pos.day_start(p_from)), '[]'::jsonb);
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
    where l.at >= pos.day_start(p_from) and l.at < pos.day_end(p_to)
      and l.action in ('item_batal', 'order_batal', 'diskon', 'struk_cetak_ulang', 'tiket_dapur_ulang',
                       'persetujuan_gagal', 'login_gagal', 'stok_rusak', 'kas_keluar', 'kas_masuk')), '[]'::jsonb);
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
      from pos.stock_movements where created_at >= a and created_at < b group by ingredient_id
    ) x on x.ingredient_id = g.id
    where g.active or x.ingredient_id is not null), '[]'::jsonb);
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
    where l.at >= pos.day_start(p_from) and l.at < pos.day_end(p_to)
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
    from pos.orders o where o.created_at >= pos.day_start(p_from) and o.created_at < pos.day_end(p_to)), '[]'::jsonb);
end $$;

-- Hanya fungsi public.pos_* yang bisa dipanggil aplikasi.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'pos\_%' loop
    execute format('revoke all on function %s from public', f.sig);
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;
