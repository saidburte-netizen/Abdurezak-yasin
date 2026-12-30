-- ---------------------------------------------------------------------------
-- PART 28: Soft delete columns, History table, stock record tables, outdoor shop tables and RLS
-- New migration only. Run after PART27. Safe to run again.
-- ---------------------------------------------------------------------------
-- Outdoor shops (admin only) and admin edit / soft delete / restore with
-- History.
--
-- 1. Outdoor shops are a separate section. They never touch branch shops,
--    sales, cash, stock or branch reports. Balance owed =
--    opening balance + deliveries - payments. A negative balance is an
--    advance payment.
-- 2. Every record gets a soft delete: deleted_at, deleted_by, delete_reason.
--    Deleted rows leave lists and totals but stay for the History screen and
--    can be restored. Edits save old and new values in record_history.
-- 3. Editing or deleting a sale, stock delivery or stock entry corrects stock
--    and totals in one transaction. Stock ledger rows are still append-only;
--    corrections add new ledger rows.
-- 4. An edited receipt keeps original_receipt_snapshot and is marked EDITED.

-- ---------------------------------------------------------------------------
-- Soft delete columns and receipt edit columns
-- ---------------------------------------------------------------------------
alter table public.shops add column if not exists deleted_at timestamptz;
alter table public.shops add column if not exists deleted_by uuid references public.profiles (id);
alter table public.shops add column if not exists delete_reason text;

alter table public.categories add column if not exists deleted_at timestamptz;
alter table public.categories add column if not exists deleted_by uuid references public.profiles (id);
alter table public.categories add column if not exists delete_reason text;

alter table public.products add column if not exists deleted_at timestamptz;
alter table public.products add column if not exists deleted_by uuid references public.profiles (id);
alter table public.products add column if not exists delete_reason text;

alter table public.profiles add column if not exists deleted_at timestamptz;
alter table public.profiles add column if not exists deleted_by uuid references public.profiles (id);
alter table public.profiles add column if not exists delete_reason text;

alter table public.sales add column if not exists deleted_at timestamptz;
alter table public.sales add column if not exists deleted_by uuid references public.profiles (id);
alter table public.sales add column if not exists delete_reason text;
alter table public.sales add column if not exists receipt_edited boolean not null default false;
alter table public.sales add column if not exists edited_at timestamptz;
alter table public.sales add column if not exists edited_by uuid references public.profiles (id);
alter table public.sales add column if not exists original_receipt_snapshot jsonb;

alter table public.money_entries add column if not exists deleted_at timestamptz;
alter table public.money_entries add column if not exists deleted_by uuid references public.profiles (id);
alter table public.money_entries add column if not exists delete_reason text;

-- ---------------------------------------------------------------------------
-- History
-- ---------------------------------------------------------------------------
create table if not exists public.record_history (
  id bigserial primary key,
  entity_type text not null,
  entity_id uuid not null,
  action text not null check (action in ('edit', 'delete', 'restore')),
  old_values jsonb,
  new_values jsonb,
  reason text,
  actor_id uuid references public.profiles (id),
  actor_name text,
  created_at timestamptz not null default now()
);
create index if not exists record_history_entity_idx
  on public.record_history (entity_type, entity_id, created_at desc);
create index if not exists record_history_created_idx
  on public.record_history (created_at desc);

alter table public.record_history enable row level security;
revoke all on public.record_history from public, anon, authenticated;
grant select on public.record_history to authenticated;
grant select, insert, update, delete on public.record_history to service_role;

drop policy if exists record_history_select on public.record_history;
create policy record_history_select on public.record_history
  for select to authenticated
  using (public.is_admin());

-- ---------------------------------------------------------------------------
-- Stock deliveries and manual stock entries as editable records
-- ---------------------------------------------------------------------------
create table if not exists public.stock_deliveries (
  id uuid primary key,
  shop_id uuid not null references public.shops (id),
  business_date date not null,
  note text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references public.profiles (id),
  delete_reason text
);
create index if not exists stock_deliveries_shop_idx
  on public.stock_deliveries (shop_id, business_date desc);

create table if not exists public.stock_delivery_items (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references public.stock_deliveries (id) on delete cascade,
  product_id uuid not null references public.products (id),
  product_name text not null,
  unit text not null default 'piece',
  quantity numeric(14, 3) not null check (quantity > 0)
);
create index if not exists stock_delivery_items_delivery_idx
  on public.stock_delivery_items (delivery_id);

create table if not exists public.stock_entries (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops (id),
  product_id uuid not null references public.products (id),
  movement_type public.movement_type not null
    check (movement_type in ('return', 'damage', 'adjustment')),
  quantity_change numeric(14, 3) not null,
  note text,
  business_date date not null,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references public.profiles (id),
  delete_reason text
);
create index if not exists stock_entries_shop_idx
  on public.stock_entries (shop_id, business_date desc);

alter table public.stock_deliveries enable row level security;
alter table public.stock_delivery_items enable row level security;
alter table public.stock_entries enable row level security;
revoke all on public.stock_deliveries, public.stock_delivery_items, public.stock_entries
  from public, anon, authenticated;
grant select on public.stock_deliveries, public.stock_delivery_items, public.stock_entries
  to authenticated;
grant select, insert, update, delete on public.stock_deliveries, public.stock_delivery_items,
  public.stock_entries to service_role;

drop policy if exists stock_deliveries_select on public.stock_deliveries;
create policy stock_deliveries_select on public.stock_deliveries
  for select to authenticated
  using (public.is_admin() or shop_id = public.current_shop_id());

drop policy if exists stock_delivery_items_select on public.stock_delivery_items;
create policy stock_delivery_items_select on public.stock_delivery_items
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.stock_deliveries d
      where d.id = stock_delivery_items.delivery_id
        and d.shop_id = public.current_shop_id()
    )
  );

drop policy if exists stock_entries_select on public.stock_entries;
create policy stock_entries_select on public.stock_entries
  for select to authenticated
  using (public.is_admin());

-- Backfill old deliveries and manual stock entries from the ledger.
insert into public.stock_deliveries (id, shop_id, business_date, note, created_by, created_at)
select
  gen_random_uuid(),
  m.shop_id,
  (m.created_at at time zone 'Africa/Addis_Ababa')::date,
  m.note,
  m.created_by,
  m.created_at
from public.stock_movements m
where m.movement_type = 'delivery'
  and m.reference_type = 'delivery'
  and m.reference_id is null
group by m.shop_id, m.created_by, m.created_at, m.note;

insert into public.stock_delivery_items (delivery_id, product_id, product_name, unit, quantity)
select
  d.id,
  m.product_id,
  coalesce(p.name, 'Price tag'),
  coalesce(p.unit, 'piece'),
  sum(m.quantity_change)
from public.stock_deliveries d
join public.stock_movements m
  on m.shop_id = d.shop_id
 and m.created_by is not distinct from d.created_by
 and m.created_at = d.created_at
 and m.movement_type = 'delivery'
 and m.reference_type = 'delivery'
 and m.reference_id is null
left join public.products p on p.id = m.product_id
group by d.id, m.product_id, p.name, p.unit
having sum(m.quantity_change) <> 0;

insert into public.stock_entries (
  id, shop_id, product_id, movement_type, quantity_change, note,
  business_date, created_by, created_at
)
select
  gen_random_uuid(), m.shop_id, m.product_id, m.movement_type,
  m.quantity_change, m.note,
  (m.created_at at time zone 'Africa/Addis_Ababa')::date,
  m.created_by, m.created_at
from public.stock_movements m
where m.reference_type = 'manual'
  and m.movement_type in ('return', 'damage', 'adjustment');

-- ---------------------------------------------------------------------------
-- Outdoor shops tables (admin only, never touch branch data)
-- ---------------------------------------------------------------------------
create table if not exists public.outdoor_shops (
  id uuid primary key,
  name text not null check (length(trim(name)) between 1 and 120),
  owner_contact text,
  phone text,
  address text,
  opening_balance numeric(14, 2) not null default 0,
  notes text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references public.profiles (id),
  delete_reason text
);
create unique index if not exists outdoor_shops_name_unique
  on public.outdoor_shops (lower(name)) where deleted_at is null;

create table if not exists public.outdoor_deliveries (
  id uuid primary key,
  shop_id uuid not null references public.outdoor_shops (id),
  business_date date not null,
  total numeric(14, 2) not null default 0 check (total >= 0),
  note text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references public.profiles (id),
  delete_reason text
);
create index if not exists outdoor_deliveries_shop_idx
  on public.outdoor_deliveries (shop_id, business_date desc);

create table if not exists public.outdoor_delivery_items (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references public.outdoor_deliveries (id) on delete cascade,
  category_name text not null default '',
  product_id uuid references public.products (id),
  price_tag text not null,
  unit text not null default 'piece',
  quantity numeric(14, 3) not null check (quantity > 0),
  unit_price numeric(14, 2) not null check (unit_price >= 0),
  line_total numeric(14, 2) not null check (line_total >= 0),
  sort_order integer not null default 0
);
create index if not exists outdoor_delivery_items_delivery_idx
  on public.outdoor_delivery_items (delivery_id);

create table if not exists public.outdoor_payments (
  id uuid primary key,
  shop_id uuid not null references public.outdoor_shops (id),
  business_date date not null,
  amount numeric(14, 2) not null check (amount > 0),
  method text not null check (method in ('cash', 'bank', 'telebirr')),
  reference text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  deleted_by uuid references public.profiles (id),
  delete_reason text
);
create index if not exists outdoor_payments_shop_idx
  on public.outdoor_payments (shop_id, business_date desc);

alter table public.outdoor_shops enable row level security;
alter table public.outdoor_deliveries enable row level security;
alter table public.outdoor_delivery_items enable row level security;
alter table public.outdoor_payments enable row level security;

revoke all on public.outdoor_shops, public.outdoor_deliveries,
  public.outdoor_delivery_items, public.outdoor_payments
  from public, anon, authenticated;
grant select on public.outdoor_shops, public.outdoor_deliveries,
  public.outdoor_delivery_items, public.outdoor_payments to authenticated;
grant select, insert, update, delete on public.outdoor_shops, public.outdoor_deliveries,
  public.outdoor_delivery_items, public.outdoor_payments to service_role;

drop policy if exists outdoor_shops_select on public.outdoor_shops;
create policy outdoor_shops_select on public.outdoor_shops
  for select to authenticated using (public.is_admin());
drop policy if exists outdoor_deliveries_select on public.outdoor_deliveries;
create policy outdoor_deliveries_select on public.outdoor_deliveries
  for select to authenticated using (public.is_admin());
drop policy if exists outdoor_delivery_items_select on public.outdoor_delivery_items;
create policy outdoor_delivery_items_select on public.outdoor_delivery_items
  for select to authenticated using (public.is_admin());
drop policy if exists outdoor_payments_select on public.outdoor_payments;
create policy outdoor_payments_select on public.outdoor_payments
  for select to authenticated using (public.is_admin());
