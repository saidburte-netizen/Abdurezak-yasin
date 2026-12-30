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

-- ---------------------------------------------------------------------------
-- RLS updates: deleted rows leave cashier selection and lists
-- ---------------------------------------------------------------------------
drop policy if exists shops_select on public.shops;
create policy shops_select on public.shops
  for select to authenticated
  using (
    public.is_admin()
    or (id = public.current_shop_id() and deleted_at is null)
  );

drop policy if exists categories_select on public.categories;
create policy categories_select on public.categories
  for select to authenticated
  using (
    public.is_admin()
    or (is_active and deleted_at is null and public.current_shop_id() is not null)
  );

drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (
      is_active
      and deleted_at is null
      and public.current_shop_id() is not null
      and exists (
        select 1 from public.categories c
        where c.id = products.category_id and c.deleted_at is null
      )
    )
  );

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select to authenticated
  using (
    public.is_admin()
    or (id = auth.uid() and public.is_active_user() and deleted_at is null)
  );

drop policy if exists sales_select on public.sales;
create policy sales_select on public.sales
  for select to authenticated
  using (
    public.is_admin()
    or (
      cashier_id = auth.uid()
      and shop_id = public.current_shop_id()
      and deleted_at is null
    )
  );

drop policy if exists money_entries_select on public.money_entries;
create policy money_entries_select on public.money_entries
  for select to authenticated
  using (
    public.is_admin()
    or (
      recorded_by = auth.uid()
      and shop_id = public.current_shop_id()
      and public.is_active_user()
      and deleted_at is null
    )
  );

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function public.addis_noon(p_date date)
returns timestamptz
language sql
immutable
as $$
  select ((p_date + time '12:00') at time zone 'Africa/Addis_Ababa');
$$;

-- The admin may edit a money entry from the admin RPCs (which set the flag
-- inside the function only). Other roles still cannot change entries.
create or replace function public.guard_money_entries()
returns trigger
language plpgsql
as $$
begin
  if coalesce(current_setting('alfiya.money_void', true), '') <> 'on' then
    if tg_op = 'DELETE' then
      raise exception 'Money entries cannot be deleted.' using errcode = '42501';
    end if;
    raise exception 'Money entries cannot be changed. Void a wrong entry instead.'
      using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create or replace function public.require_admin()
returns uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Sign in again.' using errcode = '42501';
  end if;
  if not public.is_admin() then
    raise exception 'Only an admin can do this.' using errcode = '42501';
  end if;
  return v_uid;
end;
$$;

create or replace function public.write_history(
  p_entity text,
  p_entity_id uuid,
  p_action text,
  p_old jsonb,
  p_new jsonb,
  p_reason text default null
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
  v_name text;
begin
  select full_name into v_name from public.profiles where id = auth.uid();
  insert into public.record_history (
    entity_type, entity_id, action, old_values, new_values, reason,
    actor_id, actor_name
  ) values (
    p_entity, p_entity_id, p_action, p_old, p_new,
    nullif(trim(coalesce(p_reason, '')), ''), auth.uid(), coalesce(v_name, 'Admin')
  ) returning id into v_id;
  return v_id;
end;
$$;

-- Add a ledger row and change stock in one step. Internal helper.
create or replace function public.apply_stock_delta(
  p_shop_id uuid,
  p_product_id uuid,
  p_delta numeric,
  p_movement_type public.movement_type,
  p_ref_type text,
  p_ref_id uuid,
  p_note text,
  p_at timestamptz,
  p_actor uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_name text;
begin
  if p_delta is null or p_delta = 0 then
    return;
  end if;
  insert into public.shop_stock (shop_id, product_id, quantity)
  values (p_shop_id, p_product_id, 0)
  on conflict (shop_id, product_id) do nothing;

  select quantity into v_before from public.shop_stock
    where shop_id = p_shop_id and product_id = p_product_id for update;
  v_after := v_before + p_delta;
  if v_after < 0 then
    select name into v_name from public.products where id = p_product_id;
    raise exception 'Not enough stock for %. This change needs % more.',
      coalesce(v_name, 'this price tag'),
      trim(to_char(-v_after, 'FM999999990.999'))
      using errcode = 'P0001';
  end if;

  update public.shop_stock
    set quantity = v_after, updated_at = now()
    where shop_id = p_shop_id and product_id = p_product_id;

  insert into public.stock_movements (
    shop_id, product_id, movement_type, quantity_change,
    quantity_before, quantity_after, reference_type, reference_id,
    note, created_by, created_at
  ) values (
    p_shop_id, p_product_id, p_movement_type, p_delta,
    v_before, v_after, p_ref_type, p_ref_id,
    p_note, p_actor, coalesce(p_at, now())
  );
end;
$$;

-- Validate outdoor delivery lines and return total + clean items array.
create or replace function public.outdoor_clean_items(p_items jsonb)
returns jsonb
language plpgsql
immutable
as $$
declare
  v_item jsonb;
  v_qty numeric(14, 3);
  v_price numeric(14, 2);
  v_tag text;
  v_cat text;
  v_unit text;
  v_product uuid;
  v_total numeric(14, 2) := 0;
  v_out jsonb := '[]'::jsonb;
  v_i integer := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one delivery line.' using errcode = 'P0001';
  end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    begin
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
      v_price := round(coalesce(nullif(v_item ->> 'unit_price', '')::numeric, 0), 2);
      v_product := nullif(v_item ->> 'product_id', '')::uuid;
    exception when others then
      raise exception 'Some delivery lines are not valid.' using errcode = 'P0001';
    end;
    v_tag := trim(coalesce(v_item ->> 'price_tag', v_item ->> 'name', ''));
    v_cat := trim(coalesce(v_item ->> 'category_name', v_item ->> 'category', ''));
    v_unit := trim(coalesce(v_item ->> 'unit', 'piece'));
    if v_tag = '' then
      raise exception 'Choose or write the price tag for each line.' using errcode = 'P0001';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_price is null or v_price < 0 then
      raise exception 'Each unit price must be zero or more.' using errcode = 'P0001';
    end if;
    if length(v_tag) > 120 then
      raise exception 'The price tag name is too long.' using errcode = 'P0001';
    end if;
    v_i := v_i + 1;
    v_total := v_total + round(v_qty * v_price, 2);
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'category_name', left(v_cat, 80),
      'product_id', v_product,
      'price_tag', v_tag,
      'unit', left(v_unit, 30),
      'quantity', v_qty,
      'unit_price', v_price,
      'line_total', round(v_qty * v_price, 2),
      'sort_order', v_i
    ));
  end loop;
  return jsonb_build_object('items', v_out, 'total', round(v_total, 2));
end;
$$;

-- ---------------------------------------------------------------------------
-- Outdoor shop RPCs (create, idempotent by client UUID)
-- ---------------------------------------------------------------------------
create or replace function public.save_outdoor_shop(p_shop jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_existing public.outdoor_shops%rowtype;
  v_name text;
  v_row public.outdoor_shops%rowtype;
  v_opening numeric(14, 2);
begin
  if p_shop is null or jsonb_typeof(p_shop) <> 'object' then
    raise exception 'Shop data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_shop ->> 'id')::uuid;
  exception when others then
    raise exception 'Shop id is not valid.' using errcode = 'P0001';
  end;
  if v_id is null then
    raise exception 'Shop id is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_shops where id = v_id;
  if found then
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  v_name := trim(coalesce(p_shop ->> 'name', ''));
  if v_name = '' or length(v_name) > 120 then
    raise exception 'Write the shop name.' using errcode = 'P0001';
  end if;
  begin
    v_opening := round(coalesce(nullif(p_shop ->> 'opening_balance', '')::numeric, 0), 2);
  exception when others then
    raise exception 'The opening balance is not valid.' using errcode = 'P0001';
  end;
  if v_opening < 0 then
    raise exception 'The opening balance cannot be negative.' using errcode = 'P0001';
  end if;

  insert into public.outdoor_shops (
    id, name, owner_contact, phone, address, opening_balance, notes, created_by
  ) values (
    v_id, v_name,
    nullif(trim(coalesce(p_shop ->> 'owner_contact', '')), ''),
    nullif(trim(coalesce(p_shop ->> 'phone', '')), ''),
    nullif(trim(coalesce(p_shop ->> 'address', '')), ''),
    v_opening,
    nullif(trim(coalesce(p_shop ->> 'notes', '')), ''),
    v_uid
  ) returning * into v_row;

  perform public.log_audit(
    'outdoor.shop_created', 'outdoor_shop', v_row.id::text,
    jsonb_build_object('name', v_row.name, 'opening_balance', v_row.opening_balance)
  );
  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

create or replace function public.save_outdoor_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
  v_clean jsonb;
  v_total numeric(14, 2);
  v_row public.outdoor_deliveries%rowtype;
  v_item jsonb;
begin
  if p_delivery is null or jsonb_typeof(p_delivery) <> 'object' then
    raise exception 'Delivery data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_delivery ->> 'id')::uuid;
    v_shop_id := (p_delivery ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Delivery id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Delivery id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_deliveries where id = v_id;
  if found then
    return jsonb_build_object(
      'delivery', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
        from public.outdoor_delivery_items i where i.delivery_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_delivery ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
  exception when others then
    raise exception 'The delivery date is not valid.' using errcode = 'P0001';
  end;

  v_clean := public.outdoor_clean_items(p_delivery -> 'items');
  v_total := round((v_clean ->> 'total')::numeric, 2);

  insert into public.outdoor_deliveries (
    id, shop_id, business_date, total, note, created_by
  ) values (
    v_id, v_shop_id, v_date, v_total,
    nullif(trim(coalesce(p_delivery ->> 'note', '')), ''), v_uid
  ) returning * into v_row;

  for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
    insert into public.outdoor_delivery_items (
      delivery_id, category_name, product_id, price_tag, unit,
      quantity, unit_price, line_total, sort_order
    ) values (
      v_row.id,
      v_item ->> 'category_name',
      (v_item ->> 'product_id')::uuid,
      v_item ->> 'price_tag',
      v_item ->> 'unit',
      (v_item ->> 'quantity')::numeric(14, 3),
      (v_item ->> 'unit_price')::numeric(14, 2),
      (v_item ->> 'line_total')::numeric(14, 5),
      (v_item ->> 'sort_order')::int
    );
  end loop;

  perform public.log_audit(
    'outdoor.delivery_created', 'outdoor_delivery', v_row.id::text,
    jsonb_build_object('shop_id', v_shop_id, 'total', v_total, 'business_date', v_date)
  );
  return jsonb_build_object(
    'delivery', to_jsonb(v_row),
    'items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_row.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

create or replace function public.save_outdoor_payment(p_payment jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_payments%rowtype;
  v_date date;
  v_amount numeric(14, 2);
  v_method text;
  v_ref text;
  v_row public.outdoor_payments%rowtype;
begin
  if p_payment is null or jsonb_typeof(p_payment) <> 'object' then
    raise exception 'Payment data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payment ->> 'id')::uuid;
    v_shop_id := (p_payment ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Payment id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Payment id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_payments where id = v_id;
  if found then
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_payment ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
    v_amount := round((p_payment ->> 'amount')::numeric, 2);
  exception when others then
    raise exception 'The payment date or amount is not valid.' using errcode = 'P0001';
  end;
  if v_amount is null or v_amount <= 0 then
    raise exception 'The amount must be more than zero.' using errcode = 'P0001';
  end if;
  v_method := trim(coalesce(p_payment ->> 'method', ''));
  if v_method not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;
  v_ref := nullif(trim(coalesce(p_payment ->> 'reference', '')), '');
  if v_ref is not null and length(v_ref) > 200 then
    raise exception 'The reference or note is too long.' using errcode = 'P0001';
  end if;

  insert into public.outdoor_payments (
    id, shop_id, business_date, amount, method, reference, created_by
  ) values (
    v_id, v_shop_id, v_date, v_amount, v_method, v_ref, v_uid
  ) returning * into v_row;

  perform public.log_audit(
    'outdoor.payment_created', 'outdoor_payment', v_row.id::text,
    jsonb_build_object('shop_id', v_shop_id, 'amount', v_amount, 'method', v_method)
  );
  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- Outdoor reads: list with balances, statement, period report
-- ---------------------------------------------------------------------------
create or replace function public.outdoor_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_out jsonb;
begin
  perform public.require_admin();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', s.id,
    'name', s.name,
    'owner_contact', s.owner_contact,
    'phone', s.phone,
    'address', s.address,
    'opening_balance', s.opening_balance,
    'notes', s.notes,
    'delivered', coalesce(d.delivered, 0),
    'paid', coalesce(p.paid, 0),
    'balance', s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0),
    'balance_owed', greatest(s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0), 0),
    'advance', greatest(-(s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0)), 0),
    'created_at', s.created_at
  ) order by s.name), '[]'::jsonb)
  into v_out
  from public.outdoor_shops s
  left join (
    select shop_id, sum(total) as delivered from public.outdoor_deliveries
    where deleted_at is null group by shop_id
  ) d on d.shop_id = s.id
  left join (
    select shop_id, sum(amount) as paid from public.outdoor_payments
    where deleted_at is null group by shop_id
  ) p on p.shop_id = s.id
  where s.deleted_at is null;
  return v_out;
end;
$$;

create or replace function public.outdoor_statement(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_shop public.outdoor_shops%rowtype;
  v_balance numeric(14, 2);
  v_delivered numeric(14, 2) := 0;
  v_paid numeric(14, 2) := 0;
  v_entries jsonb := '[]'::jsonb;
  v_row record;
begin
  perform public.require_admin();
  select * into v_shop from public.outdoor_shops
    where id = p_shop_id and deleted_at is null;
  if not found then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;
  v_balance := v_shop.opening_balance;

  for v_row in
    select * from (
      select
        d.id, 'delivery'::text as kind, d.business_date, d.created_at,
        coalesce((
          select string_agg(
            i.price_tag || ' ' || trim(to_char(i.quantity, 'FM999999990.999'))
            || ' x ' || trim(to_char(i.unit_price, 'FM999999990.00')),
            ', ' order by i.sort_order, i.id
          ) from public.outdoor_delivery_items i where i.delivery_id = d.id
        ), 'Delivery') as description,
        d.total as amount, null::text as method, d.note as reference
      from public.outdoor_deliveries d
      where d.shop_id = p_shop_id and d.deleted_at is null
      union all
      select
        p.id, 'payment'::text, p.business_date, p.created_at,
        'Payment'::text as description,
        p.amount, p.method, p.reference
      from public.outdoor_payments p
      where p.shop_id = p_shop_id and p.deleted_at is null
    ) x
    order by x.business_date, x.created_at, x.kind
  loop
    if v_row.kind = 'delivery' then
      v_balance := v_balance + v_row.amount;
      v_delivered := v_delivered + v_row.amount;
    else
      v_balance := v_balance - v_row.amount;
      v_paid := v_paid + v_row.amount;
    end if;
    v_entries := v_entries || jsonb_build_array(jsonb_build_object(
      'id', v_row.id,
      'kind', v_row.kind,
      'business_date', v_row.business_date,
      'description', v_row.description,
      'amount', v_row.amount,
      'method', v_row.method,
      'reference', v_row.reference,
      'running_balance', v_balance
    ));
  end loop;

  return jsonb_build_object(
    'shop', to_jsonb(v_shop),
    'opening_balance', v_shop.opening_balance,
    'delivered', v_delivered,
    'paid', v_paid,
    'balance', v_balance,
    'balance_owed', greatest(v_balance, 0),
    'advance', greatest(-v_balance, 0),
    'entries', v_entries
  );
end;
$$;

create or replace function public.outdoor_report(
  p_from date default null,
  p_to date default null,
  p_shop_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_from date := coalesce(p_from, (now() at time zone 'Africa/Addis_Ababa')::date);
  v_to date := coalesce(p_to, coalesce(p_from, (now() at time zone 'Africa/Addis_Ababa')::date));
  v_summary jsonb;
  v_by_shop jsonb;
  v_by_day jsonb;
  v_entries jsonb;
begin
  perform public.require_admin();
  if v_from > v_to then
    raise exception 'The start date must be before the end date.' using errcode = 'P0001';
  end if;
  if v_to - v_from > 731 then
    raise exception 'Choose a period of two years or less.' using errcode = 'P0001';
  end if;

  select jsonb_build_object(
    'opening_balance', coalesce(sum(ob), 0),
    'delivered', coalesce(sum(del), 0),
    'paid', coalesce(sum(pd), 0),
    'balance', coalesce(sum(ob + all_del - all_pd), 0),
    'balance_owed', coalesce(sum(greatest(ob + all_del - all_pd, 0)), 0),
    'advance', coalesce(sum(greatest(-(ob + all_del - all_pd), 0)), 0)
  ) into v_summary
  from (
    select
      s.opening_balance as ob,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date between v_from and v_to), 0) as del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date between v_from and v_to), 0) as pd,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date <= v_to), 0) as all_del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date <= v_to), 0) as all_pd
    from public.outdoor_shops s
    where s.deleted_at is null
      and (p_shop_id is null or s.id = p_shop_id)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', x.id,
    'name', x.name,
    'opening_balance', x.ob,
    'delivered', x.del,
    'paid', x.pd,
    'balance', x.ob + x.all_del - x.all_pd,
    'balance_owed', greatest(x.ob + x.all_del - x.all_pd, 0),
    'advance', greatest(-(x.ob + x.all_del - x.all_pd), 0)
  ) order by x.name), '[]'::jsonb)
  into v_by_shop
  from (
    select
      s.id, s.name, s.opening_balance as ob,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date between v_from and v_to), 0) as del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date between v_from and v_to), 0) as pd,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date <= v_to), 0) as all_del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date <= v_to), 0) as all_pd
    from public.outdoor_shops s
    where s.deleted_at is null
      and (p_shop_id is null or s.id = p_shop_id)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', d.day,
    'delivered', coalesce(del.total, 0),
    'paid', coalesce(pd.total, 0)
  ) order by d.day), '[]'::jsonb)
  into v_by_day
  from (
    select generate_series(v_from, v_to, interval '1 day')::date as day
  ) d
  left join (
    select business_date, sum(total) as total from public.outdoor_deliveries
    where deleted_at is null and business_date between v_from and v_to
      and (p_shop_id is null or shop_id = p_shop_id)
    group by business_date
  ) del on del.business_date = d.day
  left join (
    select business_date, sum(amount) as total from public.outdoor_payments
    where deleted_at is null and business_date between v_from and v_to
      and (p_shop_id is null or shop_id = p_shop_id)
    group by business_date
  ) pd on pd.business_date = d.day;

  select coalesce(jsonb_agg(e order by e.business_date, e.created_at), '[]'::jsonb)
  into v_entries
  from (
    select
      d.id, 'delivery'::text as kind, d.shop_id, s.name as shop_name,
      d.business_date, d.created_at, d.total as amount,
      coalesce((
        select string_agg(i.price_tag || ' x ' || trim(to_char(i.quantity, 'FM999999990.999')), ', ')
        from public.outdoor_delivery_items i where i.delivery_id = d.id
      ), 'Delivery') as description,
      null::text as method, d.note as reference
    from public.outdoor_deliveries d
    join public.outdoor_shops s on s.id = d.shop_id
    where d.deleted_at is null and s.deleted_at is null
      and d.business_date between v_from and v_to
      and (p_shop_id is null or d.shop_id = p_shop_id)
    union all
    select
      p.id, 'payment'::text, p.shop_id, s.name,
      p.business_date, p.created_at, p.amount,
      'Payment'::text, p.method, p.reference
    from public.outdoor_payments p
    join public.outdoor_shops s on s.id = p.shop_id
    where p.deleted_at is null and s.deleted_at is null
      and p.business_date between v_from and v_to
      and (p_shop_id is null or p.shop_id = p_shop_id)
  ) e;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'shop_id', p_shop_id,
    'summary', v_summary,
    'by_shop', v_by_shop,
    'by_day', v_by_day,
    'entries', v_entries
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- record_delivery: also saves the delivery as an editable record.
-- ---------------------------------------------------------------------------
drop function if exists public.record_delivery(uuid, jsonb, text);

create or replace function public.record_delivery(
  p_shop_id uuid,
  p_items jsonb,
  p_note text default null,
  p_delivery_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_qty numeric(14, 3);
  v_ids uuid[] := '{}';
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_count integer := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_delivery_id uuid := coalesce(p_delivery_id, gen_random_uuid());
  v_date date := (now() at time zone 'Africa/Addis_Ababa')::date;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  select * into v_profile from public.profiles where id = v_uid;
  if v_profile.deleted_at is not null then
    raise exception 'Your account is not active. Sign in again.' using errcode = '42501';
  end if;

  if exists (select 1 from public.stock_deliveries where id = v_delivery_id) then
    return jsonb_build_object(
      'shop_id', p_shop_id, 'delivery_id', v_delivery_id,
      'already_exists', true, 'recorded_at', now()
    );
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and is_active and deleted_at is null) then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' then
    if v_profile.shop_id is distinct from p_shop_id then
      raise exception 'You can add stock only for your own shop.' using errcode = '42501';
    end if;
    if not v_profile.can_fill_stock then
      raise exception 'You do not have permission to fill stock.' using errcode = '42501';
    end if;
  end if;

  if v_note is not null and length(v_note) > 300 then
    raise exception 'The note must be 300 characters or less.' using errcode = 'P0001';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one price tag.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_items) loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some stock lines are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    if not exists (
      select 1 from public.products where id = v_product_id and is_active and deleted_at is null
    ) then
      raise exception 'A price tag in this delivery is not active.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
  end loop;

  insert into public.shop_stock (shop_id, product_id, quantity)
  select p_shop_id, x, 0 from unnest(v_ids) as x
  on conflict (shop_id, product_id) do nothing;

  perform 1 from public.shop_stock
    where shop_id = p_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  insert into public.stock_deliveries (id, shop_id, business_date, note, created_by)
  values (v_delivery_id, p_shop_id, v_date, v_note, v_uid);

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    select p.* into v_product from public.products p where p.id = v_product_id;

    select quantity into v_before from public.shop_stock
      where shop_id = p_shop_id and product_id = v_product_id
      for update;
    v_after := v_before + v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = p_shop_id and product_id = v_product_id;

    insert into public.stock_delivery_items (
      delivery_id, product_id, product_name, unit, quantity
    ) values (
      v_delivery_id, v_product_id, v_product.name, v_product.unit, v_qty
    );

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      p_shop_id, v_product_id, 'delivery', v_qty,
      v_before, v_after, 'delivery', v_delivery_id,
      v_note, v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform public.log_audit(
    'stock.delivery', 'shop', p_shop_id::text,
    jsonb_build_object('items', p_items, 'note', v_note, 'lines', v_count,
      'delivery_id', v_delivery_id)
  );

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'delivery_id', v_delivery_id,
    'lines', v_count,
    'recorded_at', now(),
    'already_exists', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- adjust_stock: also saves the manual stock entry as an editable record.
-- ---------------------------------------------------------------------------
create or replace function public.adjust_stock(
  p_shop_id uuid,
  p_product_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_type public.movement_type;
  v_change numeric(14, 3);
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_movement public.stock_movements%rowtype;
  v_entry_id uuid := gen_random_uuid();
  v_date date := (now() at time zone 'Africa/Addis_Ababa')::date;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can change stock by hand.' using errcode = '42501';
  end if;

  if p_movement_type not in ('return', 'damage', 'adjustment') then
    raise exception 'Use return, damage or adjustment.' using errcode = 'P0001';
  end if;
  v_type := p_movement_type::public.movement_type;

  if p_quantity is null then
    raise exception 'Enter a quantity.' using errcode = 'P0001';
  end if;

  if v_type = 'adjustment' then
    if p_quantity = 0 then
      raise exception 'The adjustment cannot be zero.' using errcode = 'P0001';
    end if;
    if v_note is null or length(v_note) < 3 then
      raise exception 'Write a note for the adjustment.' using errcode = 'P0001';
    end if;
    v_change := round(p_quantity, 3);
  else
    if p_quantity <= 0 then
      raise exception 'The quantity must be more than zero.' using errcode = 'P0001';
    end if;
    v_change := -round(p_quantity, 3);
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and deleted_at is null) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.products where id = p_product_id) then
    raise exception 'This price tag was not found.' using errcode = 'P0001';
  end if;

  insert into public.shop_stock (shop_id, product_id, quantity)
  values (p_shop_id, p_product_id, 0)
  on conflict (shop_id, product_id) do nothing;

  select quantity into v_before from public.shop_stock
    where shop_id = p_shop_id and product_id = p_product_id
    for update;
  v_after := v_before + v_change;
  if v_after < 0 then
    raise exception 'This change would make the stock negative. Only % is left.', trim(to_char(v_before, 'FM999999990.999')) using errcode = 'P0001';
  end if;

  update public.shop_stock
    set quantity = v_after, updated_at = now()
    where shop_id = p_shop_id and product_id = p_product_id;

  insert into public.stock_movements (
    shop_id, product_id, movement_type, quantity_change,
    quantity_before, quantity_after, reference_type, reference_id,
    note, created_by
  ) values (
    p_shop_id, p_product_id, v_type, v_change,
    v_before, v_after, 'manual', v_entry_id,
    v_note, v_uid
  )
  returning * into v_movement;

  insert into public.stock_entries (
    id, shop_id, product_id, movement_type, quantity_change, note,
    business_date, created_by
  ) values (
    v_entry_id, p_shop_id, p_product_id, v_type, v_change, v_note,
    v_date, v_uid
  );

  perform public.log_audit(
    'stock.' || p_movement_type, 'product', p_product_id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'change', v_change,
      'before', v_before, 'after', v_after, 'note', v_note,
      'entry_id', v_entry_id
    )
  );

  return to_jsonb(v_movement) || jsonb_build_object('entry_id', v_entry_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_edit_sale: one transaction for items, stock, totals and snapshot.
-- The original receipt snapshot is kept. The receipt is marked EDITED.
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.sales%rowtype;
  v_shop public.shops%rowtype;
  v_profile public.profiles%rowtype;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_product public.products%rowtype;
  v_category_name text;
  v_product_id uuid;
  v_qty numeric(14, 3);
  v_price numeric(14, 2);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_old_qty jsonb := '{}'::jsonb;
  v_new_qty jsonb := '{}'::jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_subtotal numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_cash_received numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_method public.payment_method;
  v_reference text;
  v_photo text;
  v_date date;
  v_tax_enabled boolean;
  v_tax_rate numeric(5, 2);
  v_snapshot jsonb;
  v_original jsonb;
  v_row public.sales%rowtype;
  v_old_items jsonb;
  v_new_items jsonb;
  v_i integer;
  v_delta numeric(14, 3);
  v_key text;
begin
  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_sale ->> 'id')::uuid;
  exception when others then
    raise exception 'Sale id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.sales
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  if v_old.status <> 'completed' then
    raise exception 'A voided receipt cannot be edited.' using errcode = 'P0001';
  end if;

  v_old_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id, 'product_name', si.product_name,
      'quantity', si.quantity, 'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si where si.sale_id = v_id
  ), '[]'::jsonb);
  for v_item in select * from jsonb_array_elements(v_old_items) loop
    v_key := v_item ->> 'product_id';
    v_old_qty := jsonb_set(v_old_qty, array[v_key],
      to_jsonb(coalesce((v_old_qty ->> v_key)::numeric, 0) + (v_item ->> 'quantity')::numeric), true);
  end loop;

  if p_sale -> 'items' is null or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one price tag to the receipt.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
    exception when others then
      raise exception 'Some items in the receipt are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a receipt.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);

    select p.* into v_product from public.products p where p.id = v_product_id;
    if not found then
      raise exception 'A price tag in this receipt was not found.' using errcode = 'P0001';
    end if;
    begin
      v_price := round(coalesce(nullif(v_item ->> 'unit_price', '')::numeric, v_product.price), 2);
    exception when others then
      raise exception 'The unit price is not valid.' using errcode = 'P0001';
    end;
    if v_price < 0 then
      raise exception 'The unit price cannot be negative.' using errcode = 'P0001';
    end if;
    select c.name into v_category_name from public.categories c where c.id = v_product.category_id;
    v_line := round(v_qty * v_price, 2);
    v_subtotal := v_subtotal + v_line;
    v_new_qty := jsonb_set(v_new_qty, array[v_product_id::text], to_jsonb(v_qty), true);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', coalesce(v_category_name, ''),
      'unit', v_product.unit,
      'unit_price', v_price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  -- Stock correction for every product in the old or new receipt.
  for v_key in select distinct jsonb_object_keys(v_old_qty || v_new_qty) loop
    v_delta := coalesce((v_new_qty ->> v_key)::numeric, 0)
             - coalesce((v_old_qty ->> v_key)::numeric, 0);
    perform public.apply_stock_delta(
      v_old.shop_id, v_key::uuid, -v_delta, 'sale', 'sale_edit', v_id,
      'Receipt ' || v_old.receipt_number || ' edited', public.addis_noon(v_old.business_date), v_uid
    );
  end loop;

  begin
    v_discount := round(coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric,
      v_old.discount_amount), 2);
    v_cash_received := round(coalesce(nullif(p_sale ->> 'cash_received', '')::numeric,
      v_old.cash_received), 2);
  exception when others then
    raise exception 'An amount in the receipt is not valid.' using errcode = 'P0001';
  end;
  if v_discount < 0 or v_discount > v_subtotal then
    raise exception 'The discount must be between zero and the subtotal.' using errcode = 'P0001';
  end if;

  begin
    v_method := coalesce(
      nullif(p_sale ->> 'payment_method', '')::public.payment_method, v_old.payment_method
    );
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  v_reference := nullif(trim(coalesce(
    p_sale ->> 'payment_reference', v_old.payment_reference, ''
  )), '');
  v_photo := nullif(trim(coalesce(
    p_sale ->> 'payment_photo_path', v_old.payment_photo_path, ''
  )), '');
  if v_method = 'cash' then
    v_reference := null;
    v_photo := null;
  else
    if v_reference is null and v_photo is null then
      raise exception 'Enter the payment reference number or keep the payment photo.' using errcode = 'P0001';
    end if;
  end if;

  v_snapshot := coalesce(v_old.receipt_snapshot, '{}'::jsonb);
  if v_old.original_receipt_snapshot is null then
    if v_old.receipt_snapshot is not null then
      v_original := v_old.receipt_snapshot;
    else
      select * into v_settings from public.settings where id = 1;
      select * into v_shop from public.shops where id = v_old.shop_id;
      select * into v_profile from public.profiles where id = v_old.cashier_id;
      v_original := jsonb_build_object(
        'brand_name', coalesce(nullif(trim(v_settings.brand_name), ''), 'Alfiya'),
        'logo_url', v_settings.logo_url,
        'address', v_settings.address,
        'phone', v_settings.phone,
        'tin', v_settings.tin,
        'receipt_footer', v_settings.receipt_footer,
        'currency', v_settings.currency,
        'tax_enabled', v_settings.tax_enabled,
        'tax_rate', v_settings.tax_rate,
        'shop_name', v_shop.name,
        'shop_address', v_shop.address,
        'shop_phone', v_shop.phone,
        'cashier_name', coalesce(v_profile.full_name, ''),
        'receipt_number', v_old.receipt_number,
        'created_at', v_old.created_at,
        'business_date', v_old.business_date,
        'payment_method', v_old.payment_method,
        'payment_reference', v_old.payment_reference,
        'payment_photo_path', v_old.payment_photo_path,
        'subtotal', v_old.subtotal,
        'discount_amount', v_old.discount_amount,
        'tax_amount', v_old.tax_amount,
        'total', v_old.total,
        'cash_received', v_old.cash_received,
        'change_amount', v_old.change_amount,
        'lines', v_old_items
      );
    end if;
  else
    v_original := v_old.original_receipt_snapshot;
  end if;

  v_tax_enabled := coalesce((v_snapshot ->> 'tax_enabled')::boolean, false);
  v_tax_rate := coalesce((v_snapshot ->> 'tax_rate')::numeric, 0);
  if v_tax_enabled and v_tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  if v_method = 'cash' then
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the new total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  v_date := v_old.business_date;
  if nullif(p_sale ->> 'business_date', '') is not null then
    begin
      v_date := (p_sale ->> 'business_date')::date;
    exception when others then
      raise exception 'The date is not valid.' using errcode = 'P0001';
    end;
  end if;

  v_snapshot := v_snapshot || jsonb_build_object(
    'receipt_number', v_old.receipt_number,
    'created_at', v_old.created_at,
    'business_date', v_date,
    'payment_method', v_method,
    'payment_reference', v_reference,
    'payment_photo_path', v_photo,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'tax_amount', v_tax,
    'total', v_total,
    'cash_received', v_cash_received,
    'change_amount', v_change,
    'lines', v_lines,
    'edited', true,
    'edited_at', now(),
    'edited_by', coalesce((select full_name from public.profiles where id = v_uid), 'Admin')
  );

  delete from public.sale_items where sale_id = v_id;
  for v_item in select * from jsonb_array_elements(v_lines) loop
    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_id, (v_item ->> 'product_id')::uuid, v_item ->> 'name',
      v_item ->> 'category_name', v_item ->> 'unit',
      (v_item ->> 'quantity')::numeric(14, 3),
      (v_item ->> 'unit_price')::numeric(14, 2),
      (v_item ->> 'line_total')::numeric(14, 2)
    );
  end loop;

  update public.sales set
    subtotal = v_subtotal,
    discount_amount = v_discount,
    tax_amount = v_tax,
    total = v_total,
    payment_method = v_method,
    payment_reference = v_reference,
    payment_photo_path = v_photo,
    cash_received = v_cash_received,
    change_amount = v_change,
    business_date = v_date,
    receipt_snapshot = v_snapshot,
    original_receipt_snapshot = v_original,
    receipt_edited = true,
    edited_at = now(),
    edited_by = v_uid
  where id = v_id
  returning * into v_row;

  v_new_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id, 'product_name', si.product_name,
      'quantity', si.quantity, 'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si where si.sale_id = v_id
  ), '[]'::jsonb);

  perform public.write_history(
    'sale', v_id, 'edit',
    to_jsonb(v_old) || jsonb_build_object('items', v_old_items),
    to_jsonb(v_row) || jsonb_build_object('items', v_new_items),
    coalesce(nullif(trim(coalesce(p_sale ->> 'reason', '')), ''), 'Receipt edited')
  );
  perform public.log_audit(
    'sale.edited', 'sale', v_id::text,
    jsonb_build_object('receipt_number', v_old.receipt_number, 'old_total', v_old.total, 'new_total', v_total)
  );

  return jsonb_build_object(
    'sale', to_jsonb(v_row),
    'items', (select coalesce(jsonb_agg(to_jsonb(si) order by si.created_at, si.id), '[]'::jsonb)
      from public.sale_items si where si.sale_id = v_id)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_edit_stock_delivery
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_stock_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.stock_deliveries%rowtype;
  v_date date;
  v_note text;
  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(14, 3);
  v_product public.products%rowtype;
  v_ids uuid[] := '{}';
  v_old_qty jsonb := '{}'::jsonb;
  v_new_qty jsonb := '{}'::jsonb;
  v_key text;
  v_delta numeric(14, 3);
  v_row public.stock_deliveries%rowtype;
  v_old_items jsonb;
begin
  if p_delivery is null or jsonb_typeof(p_delivery) <> 'object' then
    raise exception 'Delivery data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_delivery ->> 'id')::uuid;
  exception when others then
    raise exception 'Delivery id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.stock_deliveries
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This delivery was not found.' using errcode = 'P0001';
  end if;

  v_old_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', i.product_id, 'product_name', i.product_name,
      'quantity', i.quantity
    )) from public.stock_delivery_items i where i.delivery_id = v_id
  ), '[]'::jsonb);
  for v_item in select * from jsonb_array_elements(v_old_items) loop
    v_old_qty := jsonb_set(v_old_qty, array[v_item ->> 'product_id'], to_jsonb((v_item ->> 'quantity')::numeric), true);
  end loop;

  if p_delivery -> 'items' is null or jsonb_typeof(p_delivery -> 'items') <> 'array'
      or jsonb_array_length(p_delivery -> 'items') = 0 then
    raise exception 'Add at least one price tag.' using errcode = 'P0001';
  end if;
  for v_item in select * from jsonb_array_elements(p_delivery -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
    exception when others then
      raise exception 'Some stock lines are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_new_qty := jsonb_set(v_new_qty, array[v_product_id::text], to_jsonb(v_qty), true);
  end loop;

  v_date := v_old.business_date;
  if nullif(p_delivery ->> 'business_date', '') is not null then
    begin
      v_date := (p_delivery ->> 'business_date')::date;
    exception when others then
      raise exception 'The delivery date is not valid.' using errcode = 'P0001';
    end;
  end if;
  v_note := nullif(trim(coalesce(p_delivery ->> 'note', v_old.note, '')), '');

  for v_key in select distinct jsonb_object_keys(v_old_qty || v_new_qty) loop
    v_delta := coalesce((v_new_qty ->> v_key)::numeric, 0)
             - coalesce((v_old_qty ->> v_key)::numeric, 0);
    perform public.apply_stock_delta(
      v_old.shop_id, v_key::uuid, v_delta, 'delivery', 'delivery_edit', v_id,
      'Delivery edited' || coalesce(' • ' || v_note, ''), public.addis_noon(v_date), v_uid
    );
  end loop;

  delete from public.stock_delivery_items where delivery_id = v_id;
  for v_item in select * from jsonb_array_elements(p_delivery -> 'items') loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := round((v_item ->> 'quantity')::numeric, 3);
    select * into v_product from public.products where id = v_product_id;
    insert into public.stock_delivery_items (
      delivery_id, product_id, product_name, unit, quantity
    ) values (v_id, v_product_id, v_product.name, v_product.unit, v_qty);
  end loop;

  update public.stock_deliveries
    set business_date = v_date, note = v_note, updated_at = now()
    where id = v_id returning * into v_row;

  perform public.write_history(
    'stock_delivery', v_id, 'edit',
    to_jsonb(v_old) || jsonb_build_object('items', v_old_items),
    to_jsonb(v_row) || jsonb_build_object('items', p_delivery -> 'items'),
    coalesce(nullif(trim(coalesce(p_delivery ->> 'reason', '')), ''), 'Delivery edited')
  );
  perform public.log_audit('stock.delivery_edited', 'stock_delivery', v_id::text, '{}'::jsonb);

  return jsonb_build_object(
    'delivery', to_jsonb(v_row),
    'items', coalesce((select jsonb_agg(to_jsonb(i)) from public.stock_delivery_items i where i.delivery_id = v_id), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_edit_stock_entry
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_stock_entry(p_entry jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.stock_entries%rowtype;
  v_type public.movement_type;
  v_qty numeric(14, 3);
  v_change numeric(14, 3);
  v_note text;
  v_row public.stock_entries%rowtype;
begin
  if p_entry is null or jsonb_typeof(p_entry) <> 'object' then
    raise exception 'Stock entry data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_entry ->> 'id')::uuid;
  exception when others then
    raise exception 'Stock entry id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.stock_entries
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This stock entry was not found.' using errcode = 'P0001';
  end if;

  begin
    v_type := coalesce(nullif(p_entry ->> 'movement_type', '')::public.movement_type, v_old.movement_type);
    v_qty := round(coalesce(nullif(p_entry ->> 'quantity', '')::numeric,
      abs(v_old.quantity_change)), 3);
  exception when others then
    raise exception 'The stock change is not valid.' using errcode = 'P0001';
  end;
  if v_type not in ('return', 'damage', 'adjustment') then
    raise exception 'Use return, damage or adjustment.' using errcode = 'P0001';
  end if;
  if v_type = 'adjustment' then
    if v_qty = 0 then
      raise exception 'The adjustment cannot be zero.' using errcode = 'P0001';
    end if;
    v_change := v_qty;
  else
    if v_qty <= 0 then
      raise exception 'The quantity must be more than zero.' using errcode = 'P0001';
    end if;
    v_change := -abs(v_qty);
  end if;
  v_note := nullif(trim(coalesce(p_entry ->> 'note', v_old.note, '')), '');
  if v_type = 'adjustment' and (v_note is null or length(v_note) < 3) then
    raise exception 'Write a note for the adjustment.' using errcode = 'P0001';
  end if;

  if v_type is distinct from v_old.movement_type then
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, -v_old.quantity_change, v_old.movement_type,
      'stock_entry_edit', v_id, 'Stock entry edited (old effect reversed)',
      public.addis_noon(v_old.business_date), v_uid
    );
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, v_change, v_type,
      'stock_entry_edit', v_id, 'Stock entry edited' || coalesce(' • ' || v_note, ''),
      public.addis_noon(v_old.business_date), v_uid
    );
  else
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, v_change - v_old.quantity_change, v_old.movement_type,
      'stock_entry_edit', v_id, 'Stock entry edited' || coalesce(' • ' || v_note, ''),
      public.addis_noon(v_old.business_date), v_uid
    );
  end if;

  update public.stock_entries set
    movement_type = v_type, quantity_change = v_change, note = v_note, updated_at = now()
  where id = v_id returning * into v_row;

  perform public.write_history(
    'stock_entry', v_id, 'edit', to_jsonb(v_old), to_jsonb(v_row),
    coalesce(nullif(trim(coalesce(p_entry ->> 'reason', '')), ''), 'Stock entry edited')
  );
  perform public.log_audit('stock.entry_edited', 'stock_entry', v_id::text, '{}'::jsonb);
  return to_jsonb(v_row);
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_save_record: edit simple records and outdoor deliveries/payments.
-- ---------------------------------------------------------------------------
create or replace function public.admin_save_record(p_entity text, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old jsonb;
  v_row jsonb;
  v_name text;
  v_reason text := nullif(trim(coalesce(p_payload ->> 'reason', '')), '');
  v_clean jsonb;
  v_total numeric(14, 2);
  v_item jsonb;
  v_amount numeric(14, 2);
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Record data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payload ->> 'id')::uuid;
  exception when others then
    raise exception 'Record id is not valid.' using errcode = 'P0001';
  end;
  if v_id is null then
    raise exception 'Record id is missing.' using errcode = 'P0001';
  end if;

  if p_entity = 'category' then
    select to_jsonb(c) into v_old from public.categories c where c.id = v_id and c.deleted_at is null for update;
    if v_old is null then raise exception 'This category was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 80 then raise exception 'Write the category name.' using errcode = 'P0001'; end if;
    update public.categories set
      name = v_name,
      sort_order = coalesce((p_payload ->> 'sort_order')::int, (v_old ->> 'sort_order')::int),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(c) into v_row from public.categories c where c.id = v_id;

  elsif p_entity = 'price_tag' then
    select to_jsonb(p) into v_old from public.products p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This price tag was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'price', '')::numeric, (v_old ->> 'price')::numeric), 2);
    exception when others then raise exception 'The price is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The price cannot be negative.' using errcode = 'P0001'; end if;
    update public.products set
      name = v_name,
      category_id = coalesce(nullif(p_payload ->> 'category_id', '')::uuid, (v_old ->> 'category_id')::uuid),
      price = v_amount,
      unit = coalesce(nullif(trim(coalesce(p_payload ->> 'unit', v_old ->> 'unit')), ''), 'piece'),
      low_stock_level = coalesce(nullif(p_payload ->> 'low_stock_level', '')::numeric, (v_old ->> 'low_stock_level')::numeric),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.products p where p.id = v_id;

  elsif p_entity = 'shop' then
    select to_jsonb(s) into v_old from public.shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    update public.shops set
      name = v_name,
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), '')
    where id = v_id;
    select to_jsonb(s) into v_row from public.shops s where s.id = v_id;

  elsif p_entity = 'cashier' then
    select to_jsonb(p) into v_old from public.profiles p
      where p.id = v_id and p.role = 'cashier' and p.deleted_at is null for update;
    if v_old is null then raise exception 'This cashier was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'full_name', v_old ->> 'full_name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the cashier name.' using errcode = 'P0001'; end if;
    update public.profiles set
      full_name = v_name,
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      can_discount = coalesce((p_payload ->> 'can_discount')::boolean, (v_old ->> 'can_discount')::boolean),
      can_reprint = coalesce((p_payload ->> 'can_reprint')::boolean, (v_old ->> 'can_reprint')::boolean),
      can_fill_stock = coalesce((p_payload ->> 'can_fill_stock')::boolean, (v_old ->> 'can_fill_stock')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.profiles p where p.id = v_id;

  elsif p_entity = 'money_entry' then
    select to_jsonb(m) into v_old from public.money_entries m
      where m.id = v_id and m.deleted_at is null for update;
    if v_old is null then raise exception 'This entry was not found.' using errcode = 'P0001'; end if;
    if v_old ->> 'status' <> 'active' then
      raise exception 'A voided entry cannot be edited.' using errcode = 'P0001';
    end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'reason', v_old ->> 'reason'));
    if v_name = '' or length(v_name) > 300 then raise exception 'Write a reason with 300 characters or less.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    if coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type') not in ('expense', 'income') then
      raise exception 'Choose expense or income.' using errcode = 'P0001';
    end if;
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set
      amount = v_amount,
      reason = v_name,
      paid_by = coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by'),
      entry_type = coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type'),
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date)
    where id = v_id;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = v_id;

  elsif p_entity = 'outdoor_shop' then
    select to_jsonb(s) into v_old from public.outdoor_shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This outdoor shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'opening_balance', '')::numeric, (v_old ->> 'opening_balance')::numeric), 2);
    exception when others then raise exception 'The opening balance is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The opening balance cannot be negative.' using errcode = 'P0001'; end if;
    update public.outdoor_shops set
      name = v_name,
      owner_contact = nullif(trim(coalesce(p_payload ->> 'owner_contact', v_old ->> 'owner_contact', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), ''),
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      opening_balance = v_amount,
      notes = nullif(trim(coalesce(p_payload ->> 'notes', v_old ->> 'notes', '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(s) into v_row from public.outdoor_shops s where s.id = v_id;

  elsif p_entity = 'outdoor_delivery' then
    select * into v_existing from public.outdoor_deliveries
      where id = v_id and deleted_at is null for update;
    if not found then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_existing) || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));
    v_clean := public.outdoor_clean_items(p_payload -> 'items');
    v_total := round((v_clean ->> 'total')::numeric, 2);
    begin
      v_date := coalesce(nullif(p_payload ->> 'business_date', '')::date, v_existing.business_date);
    exception when others then raise exception 'The delivery date is not valid.' using errcode = 'P0001'; end;
    delete from public.outdoor_delivery_items where delivery_id = v_id;
    for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
      insert into public.outdoor_delivery_items (
        delivery_id, category_name, product_id, price_tag, unit,
        quantity, unit_price, line_total, sort_order
      ) values (
        v_id, v_item ->> 'category_name', (v_item ->> 'product_id')::uuid,
        v_item ->> 'price_tag', v_item ->> 'unit',
        (v_item ->> 'quantity')::numeric(14, 3),
        (v_item ->> 'unit_price')::numeric(14, 2),
        (v_item ->> 'line_total')::numeric(14, 5),
        (v_item ->> 'sort_order')::int
      );
    end loop;
    update public.outdoor_deliveries set
      business_date = v_date, total = v_total,
      note = nullif(trim(coalesce(p_payload ->> 'note', v_existing.note, '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(d) into v_row from public.outdoor_deliveries d where d.id = v_id;
    v_row := v_row || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));

  elsif p_entity = 'outdoor_payment' then
    select to_jsonb(p) into v_old from public.outdoor_payments p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This payment was not found.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'method', v_old ->> 'method') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    update public.outdoor_payments set
      amount = v_amount,
      method = coalesce(p_payload ->> 'method', v_old ->> 'method'),
      reference = nullif(trim(coalesce(p_payload ->> 'reference', v_old ->> 'reference', '')), ''),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date),
      updated_at = now()
    where id = v_id;
    select to_jsonb(p) into v_row from public.outdoor_payments p where p.id = v_id;

  else
    raise exception 'This record type cannot be edited here.' using errcode = 'P0001';
  end if;

  perform public.write_history(p_entity, v_id, 'edit', v_old, v_row,
    coalesce(v_reason, 'Edited by admin'));
  perform public.log_audit(p_entity || '.edited', p_entity, v_id::text, '{}'::jsonb);
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_delete_record: soft delete for every record type, with stock repair.
-- ---------------------------------------------------------------------------
create or replace function public.admin_delete_record(
  p_entity text,
  p_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_reason text := trim(coalesce(p_reason, ''));
  v_old jsonb;
  v_row jsonb;
  v_item jsonb;
  v_delivery public.stock_deliveries%rowtype;
  v_entry public.stock_entries%rowtype;
  v_sale public.sales%rowtype;
begin
  if p_id is null then
    raise exception 'The record is missing.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then
    raise exception 'Write a delete reason with 3 to 300 characters.' using errcode = 'P0001';
  end if;

  if p_entity = 'sale' then
    select * into v_sale from public.sales
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This receipt was not found.' using errcode = 'P0001'; end if;
    if v_sale.status <> 'completed' then
      raise exception 'A voided receipt cannot be deleted.' using errcode = 'P0001';
    end if;
    v_old := to_jsonb(v_sale) || jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('product_id', si.product_id, 'quantity', si.quantity))
      from public.sale_items si where si.sale_id = p_id
    ), '[]'::jsonb));
    for v_item in select * from jsonb_array_elements(v_old -> 'items') loop
      perform public.apply_stock_delta(
        v_sale.shop_id, (v_item ->> 'product_id')::uuid,
        (v_item ->> 'quantity')::numeric, 'sale', 'sale_delete', p_id,
        'Receipt ' || v_sale.receipt_number || ' deleted',
        public.addis_noon(v_sale.business_date), v_uid
      );
    end loop;
    update public.sales set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason
      where id = p_id returning to_jsonb(sales.*) into v_row;

  elsif p_entity = 'stock_delivery' then
    select * into v_delivery from public.stock_deliveries
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_delivery) || jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('product_id', i.product_id, 'quantity', i.quantity))
      from public.stock_delivery_items i where i.delivery_id = p_id
    ), '[]'::jsonb));
    if jsonb_array_length(v_old -> 'items') = 0 then
      select * into v_delivery from public.stock_deliveries where id = p_id;
    end if;
    -- Use the stored items; an empty old list has nothing to reverse.
    for v_item in select * from jsonb_array_elements(coalesce(v_old -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_delivery.shop_id, (v_item ->> 'product_id')::uuid,
        -((v_item ->> 'quantity')::numeric), 'delivery', 'delivery_delete', p_id,
        'Delivery deleted • ' || v_reason,
        public.addis_noon(v_delivery.business_date), v_uid
      );
    end loop;
    update public.stock_deliveries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(stock_deliveries.*) into v_row;

  elsif p_entity = 'stock_entry' then
    select * into v_entry from public.stock_entries
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This stock entry was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_entry);
    perform public.apply_stock_delta(
      v_entry.shop_id, v_entry.product_id, -v_entry.quantity_change, v_entry.movement_type,
      'stock_entry_delete', p_id, 'Stock entry deleted • ' || v_reason,
      public.addis_noon(v_entry.business_date), v_uid
    );
    update public.stock_entries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(stock_entries.*) into v_row;

  elsif p_entity = 'category' then
    select to_jsonb(c) into v_old from public.categories c where c.id = p_id and c.deleted_at is null for update;
    if v_old is null then raise exception 'This category was not found.' using errcode = 'P0001'; end if;
    update public.categories set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(categories.*) into v_row;

  elsif p_entity = 'price_tag' then
    select to_jsonb(p) into v_old from public.products p where p.id = p_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This price tag was not found.' using errcode = 'P0001'; end if;
    update public.products set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(products.*) into v_row;

  elsif p_entity = 'shop' then
    select to_jsonb(s) into v_old from public.shops s where s.id = p_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This shop was not found.' using errcode = 'P0001'; end if;
    update public.shops set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(shops.*) into v_row;

  elsif p_entity = 'cashier' then
    if p_id = v_uid then
      raise exception 'You cannot delete your own account.' using errcode = '42501';
    end if;
    select to_jsonb(p) into v_old from public.profiles p
      where p.id = p_id and p.role = 'cashier' and p.deleted_at is null for update;
    if v_old is null then raise exception 'This cashier was not found.' using errcode = 'P0001'; end if;
    update public.profiles set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(profiles.*) into v_row;
    begin
      update auth.users set banned_until = now() + interval '100 years' where id = p_id;
    exception when others then
      null;
    end;

  elsif p_entity = 'money_entry' then
    select to_jsonb(m) into v_old from public.money_entries m
      where m.id = p_id and m.deleted_at is null for update;
    if v_old is null then raise exception 'This entry was not found.' using errcode = 'P0001'; end if;
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason
    where id = p_id;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = p_id;

  elsif p_entity = 'outdoor_shop' then
    select to_jsonb(s) into v_old from public.outdoor_shops s where s.id = p_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This outdoor shop was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_shops set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_shops.*) into v_row;

  elsif p_entity = 'outdoor_delivery' then
    select to_jsonb(d) into v_old from public.outdoor_deliveries d
      where d.id = p_id and d.deleted_at is null for update;
    if v_old is null then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_deliveries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_deliveries.*) into v_row;

  elsif p_entity = 'outdoor_payment' then
    select to_jsonb(p) into v_old from public.outdoor_payments p
      where p.id = p_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This payment was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_payments set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_payments.*) into v_row;

  else
    raise exception 'This record type cannot be deleted.' using errcode = 'P0001';
  end if;

  perform public.write_history(p_entity, p_id, 'delete', v_old, v_row, v_reason);
  perform public.log_audit(p_entity || '.deleted', p_entity, p_id::text,
    jsonb_build_object('reason', v_reason));
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_restore_record: restore a soft-deleted record using its delete
-- history row. Stock is corrected in the same transaction.
-- ---------------------------------------------------------------------------
create or replace function public.admin_restore_record(p_history_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_hist public.record_history%rowtype;
  v_entity text;
  v_id uuid;
  v_row jsonb;
  v_reason text := 'Restored from History';
  v_item jsonb;
  v_sale public.sales%rowtype;
  v_delivery public.stock_deliveries%rowtype;
  v_entry public.stock_entries%rowtype;
begin
  select * into v_hist from public.record_history where id = p_history_id;
  if not found then
    raise exception 'This history row was not found.' using errcode = 'P0001';
  end if;
  if v_hist.action <> 'delete' then
    raise exception 'Only a deleted record can be restored.' using errcode = 'P0001';
  end if;
  v_entity := v_hist.entity_type;
  v_id := v_hist.entity_id;

  if v_entity = 'sale' then
    select * into v_sale from public.sales where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This receipt is not deleted.' using errcode = 'P0001'; end if;
    for v_item in select * from jsonb_array_elements(coalesce(v_hist.old_values -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_sale.shop_id, (v_item ->> 'product_id')::uuid,
        -((v_item ->> 'quantity')::numeric), 'sale', 'sale_restore', v_id,
        'Receipt ' || v_sale.receipt_number || ' restored',
        public.addis_noon(v_sale.business_date), v_uid
      );
    end loop;
    update public.sales set deleted_at = null, deleted_by = null, delete_reason = null
      where id = v_id returning to_jsonb(sales.*) into v_row;

  elsif v_entity = 'stock_delivery' then
    select * into v_delivery from public.stock_deliveries where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This delivery is not deleted.' using errcode = 'P0001'; end if;
    for v_item in select * from jsonb_array_elements(coalesce(v_hist.old_values -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_delivery.shop_id, (v_item ->> 'product_id')::uuid,
        (v_item ->> 'quantity')::numeric, 'delivery', 'delivery_restore', v_id,
        'Delivery restored', public.addis_noon(v_delivery.business_date), v_uid
      );
    end loop;
    update public.stock_deliveries set
      deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id returning to_jsonb(stock_deliveries.*) into v_row;

  elsif v_entity = 'stock_entry' then
    select * into v_entry from public.stock_entries where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This stock entry is not deleted.' using errcode = 'P0001'; end if;
    perform public.apply_stock_delta(
      v_entry.shop_id, v_entry.product_id, v_entry.quantity_change, v_entry.movement_type,
      'stock_entry_restore', v_id, 'Stock entry restored',
      public.addis_noon(v_entry.business_date), v_uid
    );
    update public.stock_entries set
      deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id returning to_jsonb(stock_entries.*) into v_row;

  elsif v_entity = 'category' then
    update public.categories set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(categories.*) into v_row;
  elsif v_entity = 'price_tag' then
    update public.products set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(products.*) into v_row;
  elsif v_entity = 'shop' then
    update public.shops set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(shops.*) into v_row;
  elsif v_entity = 'cashier' then
    update public.profiles set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(profiles.*) into v_row;
    begin
      update auth.users set banned_until = null where id = v_id;
    exception when others then
      null;
    end;
  elsif v_entity = 'money_entry' then
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set deleted_at = null, deleted_by = null, delete_reason = null
      where id = v_id and deleted_at is not null;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = v_id and v_row is null;
  elsif v_entity = 'outdoor_shop' then
    update public.outdoor_shops set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_shops.*) into v_row;
  elsif v_entity = 'outdoor_delivery' then
    update public.outdoor_deliveries set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_deliveries.*) into v_row;
  elsif v_entity = 'outdoor_payment' then
    update public.outdoor_payments set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_payments.*) into v_row;
  else
    raise exception 'This record type cannot be restored.' using errcode = 'P0001';
  end if;

  if v_row is null then
    raise exception 'This record is not deleted.' using errcode = 'P0001';
  end if;

  perform public.write_history(v_entity, v_id, 'restore', v_hist.new_values, v_row, v_reason);
  perform public.log_audit(v_entity || '.restored', v_entity, v_id::text,
    jsonb_build_object('history_id', p_history_id));
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke all on function public.addis_noon(date) from public, anon;
revoke all on function public.require_admin() from public, anon;
revoke all on function public.write_history(text, uuid, text, jsonb, jsonb, text) from public, anon, authenticated;
revoke all on function public.apply_stock_delta(uuid, uuid, numeric, public.movement_type, text, uuid, text, timestamptz, uuid) from public, anon, authenticated;
revoke all on function public.outdoor_clean_items(jsonb) from public, anon, authenticated;

revoke all on function public.save_outdoor_shop(jsonb) from public, anon;
revoke all on function public.save_outdoor_delivery(jsonb) from public, anon;
revoke all on function public.save_outdoor_payment(jsonb) from public, anon;
revoke all on function public.outdoor_overview() from public, anon;
revoke all on function public.outdoor_statement(uuid) from public, anon;
revoke all on function public.outdoor_report(date, date, uuid) from public, anon;
revoke all on function public.admin_edit_sale(jsonb) from public, anon;
revoke all on function public.admin_edit_stock_delivery(jsonb) from public, anon;
revoke all on function public.admin_edit_stock_entry(jsonb) from public, anon;
revoke all on function public.admin_save_record(text, jsonb) from public, anon;
revoke all on function public.admin_delete_record(text, uuid, text) from public, anon;
revoke all on function public.admin_restore_record(bigint) from public, anon;
revoke all on function public.record_delivery(uuid, jsonb, text, uuid) from public, anon;
revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;

grant execute on function public.save_outdoor_shop(jsonb) to authenticated, service_role;
grant execute on function public.save_outdoor_delivery(jsonb) to authenticated, service_role;
grant execute on function public.save_outdoor_payment(jsonb) to authenticated, service_role;
grant execute on function public.outdoor_overview() to authenticated, service_role;
grant execute on function public.outdoor_statement(uuid) to authenticated, service_role;
grant execute on function public.outdoor_report(date, date, uuid) to authenticated, service_role;
grant execute on function public.admin_edit_sale(jsonb) to authenticated, service_role;
grant execute on function public.admin_edit_stock_delivery(jsonb) to authenticated, service_role;
grant execute on function public.admin_edit_stock_entry(jsonb) to authenticated, service_role;
grant execute on function public.admin_save_record(text, jsonb) to authenticated, service_role;
grant execute on function public.admin_delete_record(text, uuid, text) to authenticated, service_role;
grant execute on function public.admin_restore_record(bigint) to authenticated, service_role;
grant execute on function public.record_delivery(uuid, jsonb, text, uuid) to authenticated, service_role;
grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;
grant execute on function public.addis_noon(date) to authenticated, service_role;
grant execute on function public.require_admin() to authenticated, service_role;
grant execute on function public.write_history(text, uuid, text, jsonb, jsonb, text) to service_role;
grant execute on function public.apply_stock_delta(uuid, uuid, numeric, public.movement_type, text, uuid, text, timestamptz, uuid) to service_role;
grant execute on function public.outdoor_clean_items(jsonb) to service_role;

-- Realtime for the new admin screens.
do $$
begin
  begin
    alter publication supabase_realtime add table public.outdoor_shops;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.outdoor_deliveries;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.outdoor_payments;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.record_history;
  exception when duplicate_object then null;
  end;
end $$;

-- Reports (updated with soft-delete filters)
-- ---------------------------------------------------------------------------
-- day_report: includes extra income, expenses, net result, expected cash
-- and every money entry of the day.
-- ---------------------------------------------------------------------------
create or replace function public.day_report(
  p_shop_id uuid,
  p_date date default null,
  p_cashier_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
  v_shop public.shops%rowtype;
  v_scope uuid;
  v_cashier_name text;
  v_sales_count integer := 0;
  v_voided_count integer := 0;
  v_voided_total numeric(14, 2) := 0;
  v_subtotal numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_cash numeric(14, 2) := 0;
  v_bank numeric(14, 2) := 0;
  v_telebirr numeric(14, 2) := 0;
  v_items_sold numeric(14, 3) := 0;
  v_items jsonb := '[]'::jsonb;
  v_income numeric(14, 2) := 0;
  v_expense numeric(14, 2) := 0;
  v_cash_income numeric(14, 2) := 0;
  v_cash_expense numeric(14, 2) := 0;
  v_entries jsonb := '[]'::jsonb;
  v_closing public.daily_closings%rowtype;
  v_counted numeric(14, 2) := 0;
  v_difference numeric(14, 2) := 0;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_shop_id is null then
    raise exception 'Choose a shop.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' then
    if v_profile.shop_id is distinct from p_shop_id then
      raise exception 'You can see the report only for your own shop.' using errcode = '42501';
    end if;
    v_scope := v_uid;
  else
    v_scope := p_cashier_id;
  end if;

  select * into v_shop from public.shops where id = p_shop_id;
  if not found then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;

  if v_scope is not null then
    select full_name into v_cashier_name from public.profiles where id = v_scope;
    if not found then
      raise exception 'This cashier was not found.' using errcode = 'P0001';
    end if;
  end if;

  select
    count(*),
    coalesce(sum(subtotal), 0),
    coalesce(sum(discount_amount), 0),
    coalesce(sum(tax_amount), 0),
    coalesce(sum(total), 0),
    coalesce(sum(case when payment_method = 'cash' then total end), 0),
    coalesce(sum(case when payment_method in ('bank_transfer', 'cbe_birr') then total end), 0),
    coalesce(sum(case when payment_method = 'telebirr' then total end), 0)
  into
    v_sales_count, v_subtotal, v_discount, v_tax, v_total,
    v_cash, v_bank, v_telebirr
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'completed' and deleted_at is null
    and (v_scope is null or cashier_id = v_scope);

  select count(*), coalesce(sum(total), 0)
  into v_voided_count, v_voided_total
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'voided' and deleted_at is null
    and (v_scope is null or cashier_id = v_scope);

  select coalesce(sum(si.quantity), 0)
  into v_items_sold
  from public.sale_items si
  join public.sales s on s.id = si.sale_id
  where s.shop_id = p_shop_id
    and s.business_date = v_date
    and s.status = 'completed' and s.deleted_at is null
    and (v_scope is null or s.cashier_id = v_scope);

  -- Money entries (voided entries stay in the list but not in the totals).
  select
    coalesce(sum(case when entry_type = 'income' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' then amount end), 0),
    coalesce(sum(case when entry_type = 'income' and paid_by = 'cash' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' and paid_by = 'cash' then amount end), 0)
  into v_income, v_expense, v_cash_income, v_cash_expense
  from public.money_entries
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'active' and deleted_at is null
    and (v_scope is null or recorded_by = v_scope);

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'shop_id', e.shop_id,
    'recorded_by', e.recorded_by,
    'recorded_by_name', coalesce(pr.full_name, 'Unknown'),
    'entry_type', e.entry_type,
    'amount', e.amount,
    'reason', e.reason,
    'paid_by', e.paid_by,
    'status', e.status,
    'business_date', e.business_date,
    'recorded_at', e.recorded_at,
    'voided_at', e.voided_at,
    'void_reason', e.void_reason
  ) order by e.recorded_at desc), '[]'::jsonb)
  into v_entries
  from public.money_entries e
  left join public.profiles pr on pr.id = e.recorded_by
  where e.shop_id = p_shop_id
    and e.business_date = v_date
    and e.deleted_at is null
    and (v_scope is null or e.recorded_by = v_scope);

  with scope as (
    select distinct si.product_id
    from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where s.shop_id = p_shop_id
      and s.business_date = v_date
      and s.status = 'completed' and s.deleted_at is null
      and (v_scope is null or s.cashier_id = v_scope)
    union
    select distinct m.product_id
    from public.stock_movements m
    where m.shop_id = p_shop_id
      and m.movement_type = 'delivery'
      and (m.created_at at time zone 'Africa/Addis_Ababa')::date = v_date
    union
    select ss.product_id
    from public.shop_stock ss
    where ss.shop_id = p_shop_id and ss.quantity > 0
  ),
  sold as (
    select
      si.product_id,
      sum(si.quantity) as quantity,
      sum(si.line_total) as amount
    from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where s.shop_id = p_shop_id
      and s.business_date = v_date
      and s.status = 'completed' and s.deleted_at is null
      and (v_scope is null or s.cashier_id = v_scope)
    group by si.product_id
  ),
  received as (
    select m.product_id, sum(m.quantity_change) as quantity
    from public.stock_movements m
    where m.shop_id = p_shop_id
      and m.movement_type = 'delivery'
      and (m.created_at at time zone 'Africa/Addis_Ababa')::date = v_date
    group by m.product_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id', p.id,
    'name', p.name,
    'category_name', c.name,
    'unit', p.unit,
    'price', p.price,
    'sold', coalesce(sd.quantity, 0),
    'sold_amount', coalesce(sd.amount, 0),
    'received', coalesce(rc.quantity, 0),
    'remaining', coalesce(ss.quantity, 0)
  ) order by c.sort_order, c.name, p.price, p.name), '[]'::jsonb)
  into v_items
  from scope sc
  join public.products p on p.id = sc.product_id
  join public.categories c on c.id = p.category_id
  left join sold sd on sd.product_id = sc.product_id
  left join received rc on rc.product_id = sc.product_id
  left join public.shop_stock ss
    on ss.shop_id = p_shop_id and ss.product_id = sc.product_id;

  if v_profile.role = 'cashier' or v_scope is not null then
    select * into v_closing from public.daily_closings
    where shop_id = p_shop_id
      and business_date = v_date
      and cashier_id = coalesce(v_scope, v_uid);
    if found then
      v_counted := v_closing.counted_cash;
      v_difference := v_closing.difference;
    end if;
  end if;

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'shop_name', v_shop.name,
    'business_date', v_date,
    'cashier_id', v_scope,
    'cashier_name', v_cashier_name,
    'sales_count', v_sales_count,
    'voided_count', v_voided_count,
    'voided_total', v_voided_total,
    'subtotal', v_subtotal,
    'discount', v_discount,
    'tax', v_tax,
    'total', v_total,
    'cash_total', v_cash,
    'bank_total', v_bank,
    'telebirr_total', v_telebirr,
    'transfer_total', v_bank + v_telebirr,
    'income_total', v_income,
    'expense_total', v_expense,
    'net_result', v_total + v_income - v_expense,
    'cash_income', v_cash_income,
    'cash_expense', v_cash_expense,
    'expected_cash', v_cash + v_cash_income - v_cash_expense,
    'entries', v_entries,
    'items_sold', v_items_sold,
    'items', v_items,
    'counted_cash', v_counted,
    'difference', v_difference,
    'closed_at', v_closing.created_at,
    'note', v_closing.note
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- save_day_report: expected cash in the drawer =
-- cash sales + cash income - cash expenses.
-- ---------------------------------------------------------------------------
create or replace function public.save_day_report(
  p_shop_id uuid,
  p_date date,
  p_counted_cash numeric,
  p_note text default null,
  p_cashier_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
  v_scope uuid;
  v_counted numeric(14, 2);
  v_expected numeric(14, 2) := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_row public.daily_closings%rowtype;
  v_items jsonb;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_shop_id is null or p_counted_cash is null then
    raise exception 'Enter the counted cash.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' then
    if v_profile.shop_id is distinct from p_shop_id then
      raise exception 'You can close only your own shop.' using errcode = '42501';
    end if;
    v_scope := v_uid;
  else
    v_scope := p_cashier_id;
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;

  if v_scope is not null and not exists (select 1 from public.profiles where id = v_scope) then
    raise exception 'This cashier was not found.' using errcode = 'P0001';
  end if;

  begin
    v_counted := round(p_counted_cash, 2);
  exception when others then
    raise exception 'The counted cash is not valid.' using errcode = 'P0001';
  end;
  if v_counted < 0 then
    raise exception 'Counted cash cannot be negative.' using errcode = 'P0001';
  end if;
  if length(coalesce(v_note, '')) > 500 then
    raise exception 'The note is too long.' using errcode = 'P0001';
  end if;

  -- Expected cash: cash sales + cash income - cash expenses for this shop,
  -- day and cashier (or the whole shop when an admin saves without a cashier).
  select coalesce(sum(total), 0) into v_expected
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'completed' and deleted_at is null
    and payment_method = 'cash'
    and (v_scope is null or cashier_id = v_scope);

  select v_expected + coalesce(sum(
      case when entry_type = 'income' then amount else -amount end
    ), 0)
  into v_expected
  from public.money_entries
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'active' and deleted_at is null
    and paid_by = 'cash'
    and (v_scope is null or recorded_by = v_scope);

  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id', p.id,
    'name', p.name,
    'sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where si.product_id = p.id
        and s.shop_id = p_shop_id
        and s.business_date = v_date
        and s.status = 'completed' and s.deleted_at is null
        and (v_scope is null or s.cashier_id = v_scope)
    ), 0),
    'remaining', coalesce(ss.quantity, 0)
  ) order by c.sort_order, c.name, p.price, p.name), '[]'::jsonb)
  into v_items
  from public.products p
  join public.categories c on c.id = p.category_id
  left join public.shop_stock ss
    on ss.shop_id = p_shop_id and ss.product_id = p.id
  where ss.quantity > 0 or exists (
    select 1 from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where si.product_id = p.id
      and s.shop_id = p_shop_id
      and s.business_date = v_date
      and s.status = 'completed' and s.deleted_at is null
      and (v_scope is null or s.cashier_id = v_scope)
  );

  insert into public.daily_closings (
    shop_id, cashier_id, business_date, expected_cash, counted_cash, items, note
  ) values (
    p_shop_id, coalesce(v_scope, v_uid), v_date, v_expected, v_counted, v_items, v_note
  )
  on conflict (shop_id, business_date, cashier_id) do update
    set expected_cash = excluded.expected_cash,
        counted_cash = excluded.counted_cash,
        items = excluded.items,
        note = excluded.note,
        created_at = now()
  returning * into v_row;

  perform public.log_audit(
    'day_report.saved',
    'daily_closing',
    v_row.id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'business_date', v_date,
      'cashier_id', v_row.cashier_id, 'expected_cash', v_expected,
      'counted_cash', v_counted, 'difference', v_row.difference
    )
  );

  return to_jsonb(v_row);
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_report: overall, per shop, per cashier, per day and per price tag,
-- plus extra income, expenses, the net result and every money entry.
-- ---------------------------------------------------------------------------
create or replace function public.admin_report(
  p_from date,
  p_to date,
  p_shop_id uuid default null,
  p_cashier_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_from date := coalesce(p_from, (now() at time zone 'Africa/Addis_Ababa')::date);
  v_to date := coalesce(p_to, v_from);
  v_summary jsonb;
  v_by_cashier jsonb;
  v_by_shop jsonb;
  v_by_day jsonb;
  v_by_price_tag jsonb;
  v_entries jsonb;
  v_income numeric(14, 2) := 0;
  v_expense numeric(14, 2) := 0;
  v_cash_income numeric(14, 2) := 0;
  v_cash_expense numeric(14, 2) := 0;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can see all reports.' using errcode = '42501';
  end if;
  if v_from > v_to then
    raise exception 'The start date must be before the end date.' using errcode = 'P0001';
  end if;
  if v_to - v_from > 731 then
    raise exception 'Choose a period of two years or less.' using errcode = 'P0001';
  end if;

  -- Overall (all filters) -------------------------------------------------
  select jsonb_build_object(
    'sales_count', count(*),
    'subtotal', coalesce(sum(subtotal), 0),
    'discount', coalesce(sum(discount_amount), 0),
    'tax', coalesce(sum(tax_amount), 0),
    'total', coalesce(sum(total), 0),
    'cash_total', coalesce(sum(case when payment_method = 'cash' then total end), 0),
    'bank_total', coalesce(sum(case when payment_method in ('bank_transfer', 'cbe_birr') then total end), 0),
    'telebirr_total', coalesce(sum(case when payment_method = 'telebirr' then total end), 0),
    'transfer_total', coalesce(sum(case when payment_method <> 'cash' then total end), 0),
    'items_sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where s.business_date between v_from and v_to
        and s.status = 'completed' and s.deleted_at is null
        and (p_shop_id is null or s.shop_id = p_shop_id)
        and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    ), 0),
    'voided_count', (
      select count(*) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided' and v.deleted_at is null
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    ),
    'voided_total', (
      select coalesce(sum(v.total), 0) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided' and v.deleted_at is null
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    )
  )
  into v_summary
  from public.sales
  where business_date between v_from and v_to
    and status = 'completed' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id)
    and (p_cashier_id is null or cashier_id = p_cashier_id);

  -- Money entries (all filters) -------------------------------------------
  select
    coalesce(sum(case when entry_type = 'income' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' then amount end), 0),
    coalesce(sum(case when entry_type = 'income' and paid_by = 'cash' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' and paid_by = 'cash' then amount end), 0)
  into v_income, v_expense, v_cash_income, v_cash_expense
  from public.money_entries
  where business_date between v_from and v_to
    and status = 'active' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id)
    and (p_cashier_id is null or recorded_by = p_cashier_id);

  v_summary := v_summary || jsonb_build_object(
    'income_total', v_income,
    'expense_total', v_expense,
    'net_result', coalesce((v_summary ->> 'total')::numeric, 0) + v_income - v_expense,
    'cash_income', v_cash_income,
    'cash_expense', v_cash_expense,
    'expected_cash',
      coalesce((v_summary ->> 'cash_total')::numeric, 0) + v_cash_income - v_cash_expense
  );

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'shop_id', e.shop_id,
    'shop_name', coalesce(sh.name, ''),
    'recorded_by', e.recorded_by,
    'recorded_by_name', coalesce(pr.full_name, 'Unknown'),
    'entry_type', e.entry_type,
    'amount', e.amount,
    'reason', e.reason,
    'paid_by', e.paid_by,
    'status', e.status,
    'business_date', e.business_date,
    'recorded_at', e.recorded_at,
    'voided_at', e.voided_at,
    'void_reason', e.void_reason
  ) order by e.recorded_at desc), '[]'::jsonb)
  into v_entries
  from public.money_entries e
  left join public.profiles pr on pr.id = e.recorded_by
  left join public.shops sh on sh.id = e.shop_id
  where e.business_date between v_from and v_to
    and e.deleted_at is null
    and (p_shop_id is null or e.shop_id = p_shop_id)
    and (p_cashier_id is null or e.recorded_by = p_cashier_id);

  -- Per cashier (filtered by shop only) -----------------------------------
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.cashier_id,
    'name', g.cashier_name,
    'sales_count', g.sales_count,
    'total', g.total,
    'cash_total', g.cash_total,
    'bank_total', g.bank_total,
    'telebirr_total', g.telebirr_total,
    'transfer_total', g.bank_total + g.telebirr_total,
    'items_sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where s.cashier_id = g.cashier_id
        and s.business_date between v_from and v_to
        and s.status = 'completed' and s.deleted_at is null
        and (p_shop_id is null or s.shop_id = p_shop_id)
    ), 0)
  ) order by g.total desc, g.cashier_name), '[]'::jsonb)
  into v_by_cashier
  from (
    select
      s.cashier_id,
      coalesce(pr.full_name, 'Unknown') as cashier_name,
      count(*) as sales_count,
      coalesce(sum(s.total), 0) as total,
      coalesce(sum(case when s.payment_method = 'cash' then s.total end), 0) as cash_total,
      coalesce(sum(case when s.payment_method in ('bank_transfer', 'cbe_birr') then s.total end), 0) as bank_total,
      coalesce(sum(case when s.payment_method = 'telebirr' then s.total end), 0) as telebirr_total
    from public.sales s
    left join public.profiles pr on pr.id = s.cashier_id
    where s.business_date between v_from and v_to
      and s.status = 'completed' and s.deleted_at is null
      and (p_shop_id is null or s.shop_id = p_shop_id)
    group by s.cashier_id, pr.full_name
  ) g;

  -- Per shop (filtered by cashier only) -----------------------------------
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.shop_id,
    'name', g.shop_name,
    'sales_count', g.sales_count,
    'total', g.total,
    'cash_total', g.cash_total,
    'bank_total', g.bank_total,
    'telebirr_total', g.telebirr_total,
    'transfer_total', g.bank_total + g.telebirr_total,
    'items_sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where s.shop_id = g.shop_id
        and s.business_date between v_from and v_to
        and s.status = 'completed' and s.deleted_at is null
        and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    ), 0)
  ) order by g.total desc, g.shop_name), '[]'::jsonb)
  into v_by_shop
  from (
    select
      s.shop_id,
      coalesce(sh.name, 'Unknown') as shop_name,
      count(*) as sales_count,
      coalesce(sum(s.total), 0) as total,
      coalesce(sum(case when s.payment_method = 'cash' then s.total end), 0) as cash_total,
      coalesce(sum(case when s.payment_method in ('bank_transfer', 'cbe_birr') then s.total end), 0) as bank_total,
      coalesce(sum(case when s.payment_method = 'telebirr' then s.total end), 0) as telebirr_total
    from public.sales s
    left join public.shops sh on sh.id = s.shop_id
    where s.business_date between v_from and v_to
      and s.status = 'completed' and s.deleted_at is null
      and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    group by s.shop_id, sh.name
  ) g;

  -- Per day (all filters) --------------------------------------------------
  select coalesce(jsonb_agg(jsonb_build_object(
    'date', d.business_date,
    'sales_count', d.sales_count,
    'total', d.total,
    'cash_total', d.cash_total,
    'bank_total', d.bank_total,
    'telebirr_total', d.telebirr_total,
    'transfer_total', d.bank_total + d.telebirr_total,
    'income_total', d.income_total,
    'expense_total', d.expense_total,
    'net_result', d.total + d.income_total - d.expense_total
  ) order by d.business_date), '[]'::jsonb)
  into v_by_day
  from (
    select
      coalesce(s.business_date, m.business_date) as business_date,
      coalesce(s.sales_count, 0) as sales_count,
      coalesce(s.total, 0) as total,
      coalesce(s.cash_total, 0) as cash_total,
      coalesce(s.bank_total, 0) as bank_total,
      coalesce(s.telebirr_total, 0) as telebirr_total,
      coalesce(m.income_total, 0) as income_total,
      coalesce(m.expense_total, 0) as expense_total
    from (
      select
        s.business_date,
        count(*) as sales_count,
        coalesce(sum(s.total), 0) as total,
        coalesce(sum(case when s.payment_method = 'cash' then s.total end), 0) as cash_total,
        coalesce(sum(case when s.payment_method in ('bank_transfer', 'cbe_birr') then s.total end), 0) as bank_total,
        coalesce(sum(case when s.payment_method = 'telebirr' then s.total end), 0) as telebirr_total
      from public.sales s
      where s.business_date between v_from and v_to
        and s.status = 'completed' and s.deleted_at is null
        and (p_shop_id is null or s.shop_id = p_shop_id)
        and (p_cashier_id is null or s.cashier_id = p_cashier_id)
      group by s.business_date
    ) s
    full join (
      select
        e.business_date,
        coalesce(sum(case when e.entry_type = 'income' then e.amount end), 0) as income_total,
        coalesce(sum(case when e.entry_type = 'expense' then e.amount end), 0) as expense_total
      from public.money_entries e
      where e.business_date between v_from and v_to
        and e.status = 'active' and e.deleted_at is null
        and (p_shop_id is null or e.shop_id = p_shop_id)
        and (p_cashier_id is null or e.recorded_by = p_cashier_id)
      group by e.business_date
    ) m on m.business_date = s.business_date
  ) d;

  -- Per price tag (all filters) -------------------------------------------
  select coalesce(jsonb_agg(jsonb_build_object(
    'name', g.product_name,
    'category_name', g.category_name,
    'unit', g.unit,
    'quantity', g.quantity,
    'amount', g.amount
  ) order by g.amount desc, g.product_name), '[]'::jsonb)
  into v_by_price_tag
  from (
    select
      si.product_name,
      si.category_name,
      si.unit,
      sum(si.quantity) as quantity,
      sum(si.line_total) as amount
    from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where s.business_date between v_from and v_to
      and s.status = 'completed' and s.deleted_at is null
      and (p_shop_id is null or s.shop_id = p_shop_id)
      and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    group by si.product_name, si.category_name, si.unit
  ) g;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'summary', v_summary,
    'by_cashier', v_by_cashier,
    'by_shop', v_by_shop,
    'by_day', v_by_day,
    'by_price_tag', v_by_price_tag,
    'entries', v_entries
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- dashboard_snapshot: live admin dashboard, plus money entries and the
-- expected cash in the drawer for today.
-- ---------------------------------------------------------------------------
create or replace function public.dashboard_snapshot(
  p_shop_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_today date := (now() at time zone 'Africa/Addis_Ababa')::date;
  v_month_start date;
  v_today_json jsonb;
  v_low_count integer := 0;
  v_low_items jsonb := '[]'::jsonb;
  v_remaining numeric(14, 3) := 0;
  v_per_cashier jsonb := '[]'::jsonb;
  v_trend jsonb := '[]'::jsonb;
  v_recent jsonb := '[]'::jsonb;
  v_month_total numeric(14, 2) := 0;
  v_income numeric(14, 2) := 0;
  v_expense numeric(14, 2) := 0;
  v_cash_income numeric(14, 2) := 0;
  v_cash_expense numeric(14, 2) := 0;
  v_entries jsonb := '[]'::jsonb;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can see the dashboard.' using errcode = '42501';
  end if;
  v_month_start := date_trunc('month', v_today)::date;

  select jsonb_build_object(
    'sales_count', count(*),
    'total', coalesce(sum(total), 0),
    'cash_total', coalesce(sum(case when payment_method = 'cash' then total end), 0),
    'bank_total', coalesce(sum(case when payment_method in ('bank_transfer', 'cbe_birr') then total end), 0),
    'telebirr_total', coalesce(sum(case when payment_method = 'telebirr' then total end), 0),
    'transfer_total', coalesce(sum(case when payment_method <> 'cash' then total end), 0),
    'discount', coalesce(sum(discount_amount), 0),
    'tax', coalesce(sum(tax_amount), 0),
    'items_sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where s.business_date = v_today
        and s.status = 'completed' and s.deleted_at is null
        and (p_shop_id is null or s.shop_id = p_shop_id)
    ), 0)
  )
  into v_today_json
  from public.sales
  where business_date = v_today
    and status = 'completed' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(sum(total), 0) into v_month_total
  from public.sales
  where business_date between v_month_start and v_today
    and status = 'completed' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id);

  select
    coalesce(sum(case when entry_type = 'income' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' then amount end), 0),
    coalesce(sum(case when entry_type = 'income' and paid_by = 'cash' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' and paid_by = 'cash' then amount end), 0)
  into v_income, v_expense, v_cash_income, v_cash_expense
  from public.money_entries
  where business_date = v_today
    and status = 'active' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'shop_id', e.shop_id,
    'shop_name', coalesce(sh.name, ''),
    'recorded_by', e.recorded_by,
    'recorded_by_name', coalesce(pr.full_name, 'Unknown'),
    'entry_type', e.entry_type,
    'amount', e.amount,
    'reason', e.reason,
    'paid_by', e.paid_by,
    'status', e.status,
    'business_date', e.business_date,
    'recorded_at', e.recorded_at,
    'voided_at', e.voided_at,
    'void_reason', e.void_reason
  ) order by e.recorded_at desc), '[]'::jsonb)
  into v_entries
  from (
    select e.* from public.money_entries e
    where e.business_date = v_today
      and e.deleted_at is null
      and (p_shop_id is null or e.shop_id = p_shop_id)
    order by e.recorded_at desc
    limit 20
  ) e
  left join public.profiles pr on pr.id = e.recorded_by
  left join public.shops sh on sh.id = e.shop_id;

  v_today_json := v_today_json || jsonb_build_object(
    'income_total', v_income,
    'expense_total', v_expense,
    'net_result',
      coalesce((v_today_json ->> 'total')::numeric, 0) + v_income - v_expense,
    'cash_income', v_cash_income,
    'cash_expense', v_cash_expense,
    'expected_cash',
      coalesce((v_today_json ->> 'cash_total')::numeric, 0)
      + v_cash_income - v_cash_expense,
    'money_entries', v_entries
  );

  select coalesce(sum(ss.quantity), 0) into v_remaining
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  where p.is_active and p.deleted_at is null
    and (p_shop_id is null or ss.shop_id = p_shop_id);

  select count(*) into v_low_count
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  join public.shops sh on sh.id = ss.shop_id
  where p.is_active and p.deleted_at is null
    and (p_shop_id is null or ss.shop_id = p_shop_id)
    and ss.quantity <= p.low_stock_level;

  select coalesce(jsonb_agg(jsonb_build_object(
    'name', l.name,
    'shop_name', l.shop_name,
    'remaining', l.remaining,
    'unit', l.unit,
    'low_stock_level', l.low_stock_level
  )), '[]'::jsonb)
  into v_low_items
  from (
    select
      p.name, sh.name as shop_name, ss.quantity as remaining,
      p.unit, p.low_stock_level
    from public.shop_stock ss
    join public.products p on p.id = ss.product_id
    join public.shops sh on sh.id = ss.shop_id
    where p.is_active and p.deleted_at is null
      and (p_shop_id is null or ss.shop_id = p_shop_id)
      and ss.quantity <= p.low_stock_level
    order by ss.quantity asc, p.name
    limit 20
  ) l;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', g.cashier_id,
    'name', g.cashier_name,
    'sales_count', g.sales_count,
    'total', g.total,
    'cash_total', g.cash_total,
    'bank_total', g.bank_total,
    'telebirr_total', g.telebirr_total,
    'transfer_total', g.bank_total + g.telebirr_total
  ) order by g.total desc, g.cashier_name), '[]'::jsonb)
  into v_per_cashier
  from (
    select
      s.cashier_id,
      coalesce(pr.full_name, 'Unknown') as cashier_name,
      count(*) as sales_count,
      coalesce(sum(s.total), 0) as total,
      coalesce(sum(case when s.payment_method = 'cash' then s.total end), 0) as cash_total,
      coalesce(sum(case when s.payment_method in ('bank_transfer', 'cbe_birr') then s.total end), 0) as bank_total,
      coalesce(sum(case when s.payment_method = 'telebirr' then s.total end), 0) as telebirr_total
    from public.sales s
    left join public.profiles pr on pr.id = s.cashier_id
    where s.business_date = v_today
      and s.status = 'completed' and s.deleted_at is null
      and (p_shop_id is null or s.shop_id = p_shop_id)
    group by s.cashier_id, pr.full_name
  ) g;

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', d.day,
    'sales_count', coalesce(t.sales_count, 0),
    'total', coalesce(t.total, 0),
    'cash_total', coalesce(t.cash_total, 0),
    'bank_total', coalesce(t.bank_total, 0),
    'telebirr_total', coalesce(t.telebirr_total, 0),
    'transfer_total', coalesce(t.bank_total, 0) + coalesce(t.telebirr_total, 0)
  ) order by d.day), '[]'::jsonb)
  into v_trend
  from (
    select generate_series(v_today - 13, v_today, interval '1 day')::date as day
  ) d
  left join (
    select
      s.business_date as day,
      count(*) as sales_count,
      coalesce(sum(s.total), 0) as total,
      coalesce(sum(case when s.payment_method = 'cash' then s.total end), 0) as cash_total,
      coalesce(sum(case when s.payment_method in ('bank_transfer', 'cbe_birr') then s.total end), 0) as bank_total,
      coalesce(sum(case when s.payment_method = 'telebirr' then s.total end), 0) as telebirr_total
    from public.sales s
    where s.business_date between v_today - 13 and v_today
      and s.status = 'completed' and s.deleted_at is null
      and (p_shop_id is null or s.shop_id = p_shop_id)
    group by s.business_date
  ) t on t.day = d.day;

  select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc), '[]'::jsonb)
  into v_recent
  from (
    select
      s.id,
      s.receipt_number,
      s.total,
      s.payment_method,
      s.status,
      s.created_at,
      coalesce(pr.full_name, 'Unknown') as cashier_name,
      coalesce(sh.name, 'Unknown') as shop_name,
      (select count(*) from public.sale_items si where si.sale_id = s.id) as items_count
    from public.sales s
    left join public.profiles pr on pr.id = s.cashier_id
    left join public.shops sh on sh.id = s.shop_id
    where (p_shop_id is null or s.shop_id = p_shop_id)
      and s.business_date = v_today
    order by s.created_at desc
    limit 10
  ) r;

  return v_today_json || jsonb_build_object(
    'business_date', v_today,
    'month_total', v_month_total,
    'stock_remaining', v_remaining,
    'low_stock_count', v_low_count,
    'low_stock_items', v_low_items,
    'per_cashier', v_per_cashier,
    'trend', v_trend,
    'recent_receipts', v_recent
  );
end;
$$;

revoke all on function public.day_report(uuid, date, uuid) from public, anon;
revoke all on function public.save_day_report(uuid, date, numeric, text, uuid) from public, anon;
revoke all on function public.admin_report(date, date, uuid, uuid) from public, anon;
revoke all on function public.dashboard_snapshot(uuid) from public, anon;

grant execute on function public.day_report(uuid, date, uuid) to authenticated, service_role;
grant execute on function public.save_day_report(uuid, date, numeric, text, uuid) to authenticated, service_role;
grant execute on function public.admin_report(date, date, uuid, uuid) to authenticated, service_role;
grant execute on function public.dashboard_snapshot(uuid) to authenticated, service_role;

