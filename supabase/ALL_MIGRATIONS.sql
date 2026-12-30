-- Alfiya Bread and Cake House
-- Foundation schema: profiles, shops, catalogue, stock, sales, voids,
-- daily closings, settings and audit log.
--
-- All money values use numeric(14,2). All quantities use numeric(14,3).
-- Business dates follow Africa/Addis_Ababa (UTC+3, no daylight saving).

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Enums
-- ---------------------------------------------------------------------------
create type public.user_role as enum ('admin', 'cashier');

create type public.movement_type as enum (
  'delivery', 'sale', 'void', 'return', 'damage', 'adjustment'
);

create type public.sale_status as enum ('completed', 'voided');

create type public.payment_method as enum (
  'cash', 'telebirr', 'cbe_birr', 'bank_transfer'
);

create type public.void_status as enum ('pending', 'approved', 'rejected');

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.shops (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 120),
  address text,
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index shops_name_unique on public.shops (lower(name));

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null,
  full_name text not null check (length(trim(full_name)) between 1 and 120),
  role public.user_role not null default 'cashier',
  shop_id uuid references public.shops (id),
  can_discount boolean not null default false,
  can_reprint boolean not null default false,
  can_fill_stock boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index profiles_email_unique on public.profiles (lower(email));
create index profiles_shop_idx on public.profiles (shop_id);
create index profiles_role_idx on public.profiles (role);

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 80),
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index categories_name_unique on public.categories (lower(name));

create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories (id),
  name text not null check (length(trim(name)) between 1 and 120),
  price numeric(14, 2) not null check (price >= 0),
  unit text not null default 'piece' check (length(trim(unit)) between 1 and 30),
  image_url text,
  low_stock_level numeric(14, 3) not null default 0 check (low_stock_level >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index products_name_unique on public.products (lower(name));
create index products_category_idx on public.products (category_id);

create table public.price_history (
  id bigserial primary key,
  product_id uuid not null references public.products (id) on delete cascade,
  old_price numeric(14, 2) not null,
  new_price numeric(14, 2) not null,
  changed_by uuid references public.profiles (id),
  changed_at timestamptz not null default now()
);
create index price_history_product_idx on public.price_history (product_id, changed_at desc);

-- Current stock per shop and product. Writes only through stock functions.
create table public.shop_stock (
  shop_id uuid not null references public.shops (id),
  product_id uuid not null references public.products (id),
  quantity numeric(14, 3) not null default 0 check (quantity >= 0),
  updated_at timestamptz not null default now(),
  primary key (shop_id, product_id)
);
create index shop_stock_product_idx on public.shop_stock (product_id);

-- Every stock change is a ledger row. Never update or delete ledger rows.
create table public.stock_movements (
  id bigserial primary key,
  shop_id uuid not null references public.shops (id),
  product_id uuid not null references public.products (id),
  movement_type public.movement_type not null,
  quantity_change numeric(14, 3) not null,
  quantity_before numeric(14, 3) not null,
  quantity_after numeric(14, 3) not null check (quantity_after >= 0),
  reference_type text,
  reference_id uuid,
  note text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now()
);
create index stock_movements_shop_product_idx
  on public.stock_movements (shop_id, product_id, created_at desc);
create index stock_movements_reference_idx on public.stock_movements (reference_id);

create table public.sales (
  id uuid primary key,
  receipt_number text not null unique,
  shop_id uuid not null references public.shops (id),
  cashier_id uuid not null references public.profiles (id),
  status public.sale_status not null default 'completed',
  subtotal numeric(14, 2) not null check (subtotal >= 0),
  discount_amount numeric(14, 2) not null default 0 check (discount_amount >= 0),
  tax_amount numeric(14, 2) not null default 0 check (tax_amount >= 0),
  total numeric(14, 2) not null check (total >= 0),
  payment_method public.payment_method not null,
  payment_reference text,
  cash_received numeric(14, 2) not null default 0 check (cash_received >= 0),
  change_amount numeric(14, 2) not null default 0 check (change_amount >= 0),
  business_date date not null,
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references public.profiles (id),
  void_reason text,
  check (
    (payment_method = 'cash')
    or (payment_reference is not null and length(trim(payment_reference)) > 0)
  )
);
create index sales_business_date_idx on public.sales (business_date);
create index sales_cashier_created_idx on public.sales (cashier_id, created_at desc);
create index sales_shop_date_idx on public.sales (shop_id, business_date);
create index sales_status_date_idx on public.sales (status, business_date);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales (id) on delete restrict,
  product_id uuid not null references public.products (id),
  product_name text not null,
  category_name text not null,
  unit text not null,
  quantity numeric(14, 3) not null check (quantity > 0),
  unit_price numeric(14, 2) not null check (unit_price >= 0),
  line_total numeric(14, 2) not null check (line_total >= 0),
  created_at timestamptz not null default now()
);
create index sale_items_sale_idx on public.sale_items (sale_id);
create index sale_items_product_idx on public.sale_items (product_id);

create table public.void_requests (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales (id),
  requested_by uuid not null references public.profiles (id),
  reason text not null check (length(trim(reason)) between 3 and 500),
  status public.void_status not null default 'pending',
  reviewed_by uuid references public.profiles (id),
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now()
);
create index void_requests_sale_idx on public.void_requests (sale_id);
create index void_requests_status_idx on public.void_requests (status);

create table public.daily_closings (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops (id),
  cashier_id uuid not null references public.profiles (id),
  business_date date not null,
  expected_cash numeric(14, 2) not null default 0,
  counted_cash numeric(14, 2) not null default 0 check (counted_cash >= 0),
  difference numeric(14, 2) generated always as (counted_cash - expected_cash) stored,
  items jsonb not null default '[]'::jsonb,
  note text,
  created_at timestamptz not null default now(),
  unique (shop_id, business_date, cashier_id)
);
create index daily_closings_shop_date_idx on public.daily_closings (shop_id, business_date desc);

create table public.settings (
  id integer primary key default 1 check (id = 1),
  brand_name text not null default 'Alfiya',
  logo_url text,
  address text,
  phone text,
  tin text,
  receipt_footer text not null default 'Thank you for shopping with us!',
  currency text not null default 'ETB',
  tax_enabled boolean not null default false,
  tax_rate numeric(5, 2) not null default 0 check (tax_rate >= 0 and tax_rate <= 100),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles (id)
);

create table public.audit_log (
  id bigserial primary key,
  actor_id uuid references public.profiles (id),
  action text not null,
  entity_type text not null,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index audit_log_created_idx on public.audit_log (created_at desc);
create index audit_log_entity_idx on public.audit_log (entity_type, entity_id);

-- ---------------------------------------------------------------------------
-- Seed data
-- ---------------------------------------------------------------------------
insert into public.settings (id, brand_name) values (1, 'Alfiya')
on conflict (id) do nothing;

insert into public.categories (name, sort_order) values
  ('Bread', 1),
  ('Cake', 2)
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Helper functions
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger shops_set_updated_at before update on public.shops
  for each row execute function public.set_updated_at();
create trigger categories_set_updated_at before update on public.categories
  for each row execute function public.set_updated_at();
create trigger products_set_updated_at before update on public.products
  for each row execute function public.set_updated_at();
create trigger profiles_set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();
create trigger shop_stock_set_updated_at before update on public.shop_stock
  for each row execute function public.set_updated_at();
create trigger settings_set_updated_at before update on public.settings
  for each row execute function public.set_updated_at();

-- Role helpers. Security definer so policies can read profiles safely.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin' and is_active
  );
$$;

create or replace function public.is_active_user()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and is_active
  );
$$;

create or replace function public.current_shop_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select shop_id from public.profiles
  where id = auth.uid() and is_active and role = 'cashier';
$$;

-- New auth users get a profile. The admin Edge Function sets shop and
-- permissions right after it creates the user.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, full_name, role, shop_id)
  values (
    new.id,
    new.email,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''), split_part(new.email, '@', 1)),
    'cashier',
    nullif(new.raw_user_meta_data ->> 'shop_id', '')::uuid
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Record every price change of a product.
create or replace function public.record_price_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.price is distinct from old.price then
    insert into public.price_history (product_id, old_price, new_price, changed_by)
    values (new.id, old.price, new.price, auth.uid());
  end if;
  return new;
end;
$$;

create trigger products_record_price_change
  after update of price on public.products
  for each row execute function public.record_price_change();

-- App users can never change roles, ids or emails on profiles.
create or replace function public.guard_profile_changes()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() in ('authenticated', 'anon') then
    if new.role is distinct from old.role then
      raise exception 'Only the system can change a user role.' using errcode = '42501';
    end if;
    if new.id is distinct from old.id or new.email is distinct from old.email then
      raise exception 'User id and email cannot be changed here.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger profiles_guard_changes
  before update on public.profiles
  for each row execute function public.guard_profile_changes();

-- Append-only ledger protection for app users.
create or replace function public.block_ledger_change()
returns trigger
language plpgsql
as $$
begin
  if auth.role() in ('authenticated', 'anon') then
    raise exception 'Stock ledger rows cannot be changed.' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create trigger stock_movements_append_only
  before update or delete on public.stock_movements
  for each row execute function public.block_ledger_change();

-- Write an audit row. Callable by admins and by security definer functions.
create or replace function public.log_audit(
  p_action text,
  p_entity_type text,
  p_entity_id text,
  p_details jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.audit_log (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), p_action, p_entity_type, p_entity_id, coalesce(p_details, '{}'::jsonb));
end;
$$;

revoke all on function public.log_audit(text, text, text, jsonb) from public, anon;
grant execute on function public.log_audit(text, text, text, jsonb) to authenticated, service_role;

grant execute on function public.is_admin() to authenticated, service_role;
grant execute on function public.is_active_user() to authenticated, service_role;
grant execute on function public.current_shop_id() to authenticated, service_role;

-- Row Level Security for every public table.
--
-- Rules:
--  * Admins see and manage everything.
--  * Cashiers read only their own profile, their own shop, the active
--    catalogue and stock of their own shop, and their own sales.
--  * Cashiers never write stock, sales or catalogue rows directly.
--    Those writes go through security definer functions.
--  * Disabled users get no access, even with a valid token.

alter table public.shops enable row level security;
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.price_history enable row level security;
alter table public.shop_stock enable row level security;
alter table public.stock_movements enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.void_requests enable row level security;
alter table public.daily_closings enable row level security;
alter table public.settings enable row level security;
alter table public.audit_log enable row level security;

-- Table grants. RLS below limits the rows.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- shops ---------------------------------------------------------------------
create policy shops_select on public.shops
  for select to authenticated
  using (public.is_admin() or id = public.current_shop_id());

create policy shops_insert on public.shops
  for insert to authenticated
  with check (public.is_admin());

create policy shops_update on public.shops
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- profiles ------------------------------------------------------------------
create policy profiles_select on public.profiles
  for select to authenticated
  using (public.is_admin() or (id = auth.uid() and public.is_active_user()));

-- Admins change cashiers through the admin-manage-cashier Edge Function
-- (service role). No direct insert, update or delete policy is given here.

-- categories ----------------------------------------------------------------
create policy categories_select on public.categories
  for select to authenticated
  using (public.is_admin() or (is_active and public.current_shop_id() is not null));

create policy categories_insert on public.categories
  for insert to authenticated
  with check (public.is_admin());

create policy categories_update on public.categories
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- products ------------------------------------------------------------------
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (
      is_active
      and public.current_shop_id() is not null
      and exists (
        select 1 from public.shop_stock ss
        where ss.product_id = products.id
          and ss.shop_id = public.current_shop_id()
      )
    )
  );

create policy products_insert on public.products
  for insert to authenticated
  with check (public.is_admin());

create policy products_update on public.products
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- price_history -------------------------------------------------------------
create policy price_history_select on public.price_history
  for select to authenticated
  using (public.is_admin());

create policy price_history_insert on public.price_history
  for insert to authenticated
  with check (public.is_admin());

-- shop_stock ----------------------------------------------------------------
create policy shop_stock_select on public.shop_stock
  for select to authenticated
  using (public.is_admin() or shop_id = public.current_shop_id());

-- shop_stock writes happen only in security definer stock functions.

-- stock_movements -----------------------------------------------------------
create policy stock_movements_select on public.stock_movements
  for select to authenticated
  using (public.is_admin() or shop_id = public.current_shop_id());

-- sales ---------------------------------------------------------------------
create policy sales_select on public.sales
  for select to authenticated
  using (
    public.is_admin()
    or (cashier_id = auth.uid() and shop_id = public.current_shop_id())
  );

-- sale_items ----------------------------------------------------------------
create policy sale_items_select on public.sale_items
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.sales s
      where s.id = sale_items.sale_id
        and s.cashier_id = auth.uid()
        and s.shop_id = public.current_shop_id()
    )
  );

-- void_requests -------------------------------------------------------------
create policy void_requests_select on public.void_requests
  for select to authenticated
  using (
    public.is_admin()
    or (requested_by = auth.uid() and public.is_active_user())
  );

create policy void_requests_insert on public.void_requests
  for insert to authenticated
  with check (
    requested_by = auth.uid()
    and public.is_active_user()
    and status = 'pending'
    and exists (
      select 1 from public.sales s
      where s.id = void_requests.sale_id
        and s.cashier_id = auth.uid()
        and s.status = 'completed'
    )
  );

-- Approving or rejecting a void is done by an admin through a security
-- definer function in the next migration.

-- daily_closings ------------------------------------------------------------
create policy daily_closings_select on public.daily_closings
  for select to authenticated
  using (public.is_admin() or cashier_id = auth.uid());

-- settings ------------------------------------------------------------------
create policy settings_select on public.settings
  for select to authenticated
  using (true);

create policy settings_update on public.settings
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- audit_log -----------------------------------------------------------------
create policy audit_log_select on public.audit_log
  for select to authenticated
  using (public.is_admin());

create policy audit_log_insert on public.audit_log
  for insert to authenticated
  with check (public.is_admin() and actor_id = auth.uid());

-- Realtime ------------------------------------------------------------------
alter publication supabase_realtime add table public.profiles;
alter publication supabase_realtime add table public.sales;
alter publication supabase_realtime add table public.shop_stock;
alter publication supabase_realtime add table public.void_requests;
alter publication supabase_realtime add table public.products;

-- Storage buckets and rules.
-- product-images: product photos, public read, admin write.
-- branding: brand logo, public read, admin write.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('product-images', 'product-images', true, 5242880,
   array['image/png', 'image/jpeg', 'image/webp']),
  ('branding', 'branding', true, 5242880,
   array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

create policy "Admins can upload product images"
  on storage.objects for insert to authenticated
  with check (bucket_id in ('product-images', 'branding') and public.is_admin());

create policy "Admins can update product images"
  on storage.objects for update to authenticated
  using (bucket_id in ('product-images', 'branding') and public.is_admin())
  with check (bucket_id in ('product-images', 'branding') and public.is_admin());

create policy "Admins can delete product images"
  on storage.objects for delete to authenticated
  using (bucket_id in ('product-images', 'branding') and public.is_admin());

-- Stock ledger functions (Phase 2).
--
-- Writes to shop_stock and stock_movements go only through these security
-- definer functions. Every change writes a ledger row with user and time.
--
--   record_delivery(shop, items, note)       admin, or cashier with can_fill_stock
--   adjust_stock(shop, product, type, qty)   admin only (return, damage, adjustment)
--   stock_summary(shop, date)                admin, or cashier of that shop
--
-- stock_summary shows, per product and business day (Africa/Addis_Ababa):
-- carried over (opening), delivered, sold, voided, returned, damaged,
-- adjusted and remaining.

create or replace function public.record_delivery(
  p_shop_id uuid,
  p_items jsonb,
  p_note text default null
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
  v_qty numeric(14, 3);
  v_ids uuid[] := '{}';
  v_product public.products%rowtype;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_count integer := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and is_active) then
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
    raise exception 'Add at least one product.' using errcode = 'P0001';
  end if;

  -- First pass: validate every line and collect the product ids.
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
      raise exception 'Each product can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    if not exists (
      select 1 from public.products where id = v_product_id and is_active
    ) then
      raise exception 'A product in this delivery is not active.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
  end loop;

  -- Lock the stock rows in a stable order so two deliveries never deadlock.
  insert into public.shop_stock (shop_id, product_id, quantity)
  select p_shop_id, x, 0 from unnest(v_ids) as x
  on conflict (shop_id, product_id) do nothing;

  perform 1 from public.shop_stock
    where shop_id = p_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  -- Second pass: add the quantity and write the ledger rows.
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'quantity')::numeric(14, 3);

    select quantity into v_before from public.shop_stock
      where shop_id = p_shop_id and product_id = v_product_id
      for update;
    v_after := v_before + v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = p_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      p_shop_id, v_product_id, 'delivery', v_qty,
      v_before, v_after, 'delivery', null,
      v_note, v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform public.log_audit(
    'stock.delivery',
    'shop',
    p_shop_id::text,
    jsonb_build_object('items', p_items, 'note', v_note, 'lines', v_count)
  );

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'lines', v_count,
    'recorded_at', now()
  );
end;
$$;

-- Admin correction of stock: return, damage (reduce by quantity) or a signed
-- adjustment (increase or decrease).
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

  if not exists (select 1 from public.shops where id = p_shop_id) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.products where id = p_product_id) then
    raise exception 'This product was not found.' using errcode = 'P0001';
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
    v_before, v_after, 'manual', null,
    v_note, v_uid
  )
  returning * into v_movement;

  perform public.log_audit(
    'stock.' || p_movement_type,
    'product',
    p_product_id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'change', v_change,
      'before', v_before, 'after', v_after, 'note', v_note
    )
  );

  return to_jsonb(v_movement);
end;
$$;

-- Daily stock picture per product for one shop.
create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
  unit text,
  price numeric,
  carried_over numeric,
  delivered numeric,
  sold numeric,
  voided numeric,
  returned numeric,
  damaged numeric,
  adjusted numeric,
  remaining numeric
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
begin
  if not (public.is_admin() or p_shop_id = public.current_shop_id()) then
    raise exception 'You can see stock only for your own shop.' using errcode = '42501';
  end if;

  return query
  with mv as (
    select
      m.product_id,
      m.movement_type,
      m.quantity_change,
      (m.created_at at time zone 'Africa/Addis_Ababa')::date as bdate
    from public.stock_movements m
    where m.shop_id = p_shop_id
  ),
  scope as (
    select distinct mv.product_id from mv where mv.bdate <= v_date
    union
    select ss.product_id from public.shop_stock ss
      where ss.shop_id = p_shop_id
        and v_date = (now() at time zone 'Africa/Addis_Ababa')::date
  ),
  agg as (
    select
      s.product_id,
      coalesce(sum(case when mv.bdate < v_date then mv.quantity_change end), 0) as carried_over,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'delivery' then mv.quantity_change end), 0) as delivered,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'sale' then mv.quantity_change end), 0) as sold,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'void' then mv.quantity_change end), 0) as voided,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'return' then mv.quantity_change end), 0) as returned,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'damage' then mv.quantity_change end), 0) as damaged,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'adjustment' then mv.quantity_change end), 0) as adjusted
    from scope s
    left join mv on mv.product_id = s.product_id
    group by s.product_id
  )
  select
    s.product_id,
    p.name,
    p.category_id,
    p.unit,
    p.price,
    a.carried_over,
    a.delivered,
    a.sold,
    a.voided,
    a.returned,
    a.damaged,
    a.adjusted,
    a.carried_over + a.delivered - a.sold + a.voided
      - a.returned - a.damaged + a.adjusted as remaining
  from scope s
  join public.products p on p.id = s.product_id
  join agg a on a.product_id = s.product_id
  order by p.name;
end;
$$;

revoke all on function public.record_delivery(uuid, jsonb, text) from public, anon;
revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;
revoke all on function public.stock_summary(uuid, date) from public, anon;

grant execute on function public.record_delivery(uuid, jsonb, text) to authenticated, service_role;
grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;
grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;

-- Sales, receipts and voids (Phase 2).
--
--   create_sale(p_sale jsonb)        one transaction: check user, lock stock,
--                                    check quantity, read prices on the server,
--                                    assign receipt number, insert sale + items,
--                                    deduct stock, write ledger rows.
--   request_void(sale, reason)       cashier asks the admin for a void.
--   review_void_request(req, ok)     admin approves (stock is restored) or rejects.
--   report_sync_conflict(...)        offline sale that failed on sync is kept
--                                    for admin review, never dropped.
--   resolve_sync_conflict(...)       admin closes a sync conflict.
--
-- The sale id comes from the client (UUID). A retry with the same id returns
-- the first sale and writes nothing twice.

-- Receipt counter per shop and business day. Internal to create_sale.
create table public.receipt_counters (
  shop_id uuid not null references public.shops (id),
  business_date date not null,
  last_number integer not null default 0 check (last_number >= 0),
  primary key (shop_id, business_date)
);
alter table public.receipt_counters enable row level security;
revoke all on public.receipt_counters from public, anon, authenticated;

-- Offline sales that could not sync (for example stock ran out) wait here
-- for the admin. They are never deleted silently.
create table public.sync_conflicts (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null unique,
  shop_id uuid not null references public.shops (id),
  cashier_id uuid not null references public.profiles (id),
  payload jsonb not null default '{}'::jsonb,
  reason text not null,
  status text not null default 'open' check (status in ('open', 'resolved', 'dismissed')),
  created_at timestamptz not null default now(),
  resolved_by uuid references public.profiles (id),
  resolved_at timestamptz,
  resolution_note text
);
create index sync_conflicts_status_idx on public.sync_conflicts (status, created_at desc);
alter table public.sync_conflicts enable row level security;

create policy sync_conflicts_select on public.sync_conflicts
  for select to authenticated
  using (public.is_admin());

grant select on public.sync_conflicts to authenticated;
grant select, insert, update, delete on public.sync_conflicts to service_role;

-- ---------------------------------------------------------------------------
-- create_sale
-- ---------------------------------------------------------------------------
create or replace function public.create_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_sale_id uuid;
  v_shop_id uuid;
  v_shop public.shops%rowtype;
  v_existing public.sales%rowtype;
  v_method public.payment_method;
  v_reference text;
  v_cash_received numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_subtotal numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_line_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_category_name text;
  v_qty numeric(14, 3);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_qty_by_id jsonb := '{}'::jsonb;
  v_snapshot jsonb := '[]'::jsonb;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_sold_at timestamptz;
  v_business_date date;
  v_seq integer;
  v_receipt text;
  v_sale public.sales%rowtype;
  v_i integer;
begin
  -- 1. Active caller.
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  -- 2. Basic input.
  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_sale_id := (p_sale ->> 'id')::uuid;
    v_shop_id := (p_sale ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Sale id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_sale_id is null or v_shop_id is null then
    raise exception 'Sale id or shop is missing.' using errcode = 'P0001';
  end if;

  -- 3. Idempotent retry: the same sale id never creates a second sale.
  select * into v_existing from public.sales where id = v_sale_id;
  if found then
    if v_existing.cashier_id <> v_uid and not public.is_admin() then
      raise exception 'This sale belongs to another cashier.' using errcode = '42501';
    end if;
    return jsonb_build_object(
      'sale', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
        from public.sale_items si where si.sale_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  -- 4. Shop and caller permission.
  select * into v_shop from public.shops where id = v_shop_id and is_active;
  if not found then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;
  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can sell only in your own shop.' using errcode = '42501';
  end if;

  -- 5. Payment method and amounts.
  begin
    v_method := (p_sale ->> 'payment_method')::public.payment_method;
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  if v_method is null then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end if;

  v_reference := nullif(trim(coalesce(p_sale ->> 'payment_reference', '')), '');
  if v_method <> 'cash' and v_reference is null then
    raise exception 'Enter the payment reference number.' using errcode = 'P0001';
  end if;
  if v_reference is not null and length(v_reference) > 80 then
    raise exception 'The reference number is too long.' using errcode = 'P0001';
  end if;
  if v_method = 'cash' then
    v_reference := null;
  end if;

  begin
    v_cash_received := coalesce(nullif(p_sale ->> 'cash_received', '')::numeric, 0);
    v_discount := coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric, 0);
  exception when others then
    raise exception 'An amount in the sale is not valid.' using errcode = 'P0001';
  end;
  if v_cash_received < 0 or v_discount < 0 then
    raise exception 'Amounts cannot be negative.' using errcode = 'P0001';
  end if;

  -- 6. Sale time. Offline sales keep the time they were made on the device
  -- (up to 7 days old). Business date follows Africa/Addis_Ababa.
  begin
    v_sold_at := coalesce(nullif(p_sale ->> 'sold_at', '')::timestamptz, now());
  exception when others then
    v_sold_at := now();
  end;
  if v_sold_at > now() + interval '5 minutes' then
    v_sold_at := now();
  end if;
  if v_sold_at < now() - interval '7 days' then
    v_sold_at := now();
  end if;
  v_business_date := (v_sold_at at time zone 'Africa/Addis_Ababa')::date;

  -- 7. Items: validate and collect ids. Each product appears once.
  if p_sale -> 'items' is null
      or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one product to the sale.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some items in the sale are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each product can appear only once in a sale.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_qty_by_id := jsonb_set(
      v_qty_by_id, array[v_product_id::text], to_jsonb(v_qty), true
    );
  end loop;

  -- 8. Lock the stock rows in a stable order. Two cashiers selling the last
  -- item at once: the second waits here and then sees the new quantity.
  perform 1 from public.shop_stock
    where shop_id = v_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  -- 9. Read prices on the server, check stock, build the item snapshot.
  v_subtotal := 0;
  for v_i in 1 .. array_length(v_ids, 1) loop
    v_product_id := v_ids[v_i];
    v_qty := (v_qty_by_id ->> v_product_id::text)::numeric(14, 3);

    select p.* into v_product
      from public.products p
      join public.categories c on c.id = p.category_id
      where p.id = v_product_id and p.is_active and c.is_active;
    if not found then
      raise exception 'A product in the cart is no longer for sale.' using errcode = 'P0001';
    end if;

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id;
    if not found then
      v_before := 0;
    end if;
    if v_before < v_qty then
      raise exception 'Not enough stock for %: % % left.',
        v_product.name,
        trim(to_char(v_before, 'FM999999990.999')),
        v_product.unit
        using errcode = 'P0001';
    end if;

    select c.name into v_category_name from public.categories c
      where c.id = v_product.category_id;

    v_line := round(v_qty * v_product.price, 2);
    v_subtotal := v_subtotal + v_line;

    v_snapshot := v_snapshot || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', v_category_name,
      'unit', v_product.unit,
      'unit_price', v_product.price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  -- 10. Discount needs permission.
  v_discount := round(v_discount, 2);
  if v_discount > 0 then
    if not (v_profile.role = 'admin' or v_profile.can_discount) then
      raise exception 'You do not have permission to give a discount.' using errcode = '42501';
    end if;
    if v_discount > v_subtotal then
      raise exception 'The discount cannot be more than the subtotal.' using errcode = 'P0001';
    end if;
  end if;

  -- 11. Tax from settings.
  select * into v_settings from public.settings where id = 1;
  if v_settings.tax_enabled and v_settings.tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_settings.tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  -- 12. Cash received and change.
  if v_method = 'cash' then
    v_cash_received := round(v_cash_received, 2);
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  -- 13. Receipt number: R-YYMMDD-<shop>-0001, one counter per shop and day.
  insert into public.receipt_counters (shop_id, business_date, last_number)
  values (v_shop_id, v_business_date, 1)
  on conflict (shop_id, business_date)
    do update set last_number = public.receipt_counters.last_number + 1
  returning last_number into v_seq;

  v_receipt := 'R-' || to_char(v_business_date, 'YYMMDD')
    || '-' || upper(substr(replace(v_shop_id::text, '-', ''), 1, 4))
    || '-' || lpad(v_seq::text, 4, '0');

  -- 14. Insert the sale.
  insert into public.sales (
    id, receipt_number, shop_id, cashier_id, status,
    subtotal, discount_amount, tax_amount, total,
    payment_method, payment_reference, cash_received, change_amount,
    business_date, created_at
  ) values (
    v_sale_id, v_receipt, v_shop_id, v_uid, 'completed',
    v_subtotal, v_discount, v_tax, v_total,
    v_method, v_reference, v_cash_received, v_change,
    v_business_date, v_sold_at
  )
  returning * into v_sale;

  -- 15. Items with the name, category and price at time of sale, plus stock
  -- deduction and ledger rows.
  for v_line_item in select * from jsonb_array_elements(v_snapshot) loop
    v_product_id := (v_line_item ->> 'product_id')::uuid;
    v_qty := (v_line_item ->> 'quantity')::numeric(14, 3);

    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_sale.id, v_product_id,
      v_line_item ->> 'name',
      v_line_item ->> 'category_name',
      v_line_item ->> 'unit',
      v_qty,
      (v_line_item ->> 'unit_price')::numeric(14, 2),
      (v_line_item ->> 'line_total')::numeric(14, 2)
    );

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id
      for update;
    v_after := v_before - v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = v_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      v_shop_id, v_product_id, 'sale', -v_qty,
      v_before, v_after, 'sale', v_sale.id,
      'Receipt ' || v_receipt, v_uid
    );
  end loop;

  return jsonb_build_object(
    'sale', to_jsonb(v_sale),
    'items', coalesce((
      select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
      from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- request_void
-- ---------------------------------------------------------------------------
create or replace function public.request_void(
  p_sale_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_reason text := trim(coalesce(p_reason, ''));
  v_row public.void_requests%rowtype;
begin
  if not public.is_active_user() then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  select * into v_sale from public.sales where id = p_sale_id;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  if v_sale.cashier_id <> v_uid then
    raise exception 'You can request a void only for your own receipt.' using errcode = '42501';
  end if;
  if v_sale.status <> 'completed' then
    raise exception 'This sale is already voided.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 500 then
    raise exception 'Write a reason with 3 to 500 characters.' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.void_requests
    where sale_id = p_sale_id and status = 'pending'
  ) then
    raise exception 'A void request for this receipt is already waiting for the admin.' using errcode = 'P0001';
  end if;

  insert into public.void_requests (sale_id, requested_by, reason)
  values (p_sale_id, v_uid, v_reason)
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

-- ---------------------------------------------------------------------------
-- review_void_request
-- ---------------------------------------------------------------------------
create or replace function public.review_void_request(
  p_request_id uuid,
  p_approve boolean,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_req public.void_requests%rowtype;
  v_sale public.sales%rowtype;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_item public.sale_items%rowtype;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
begin
  if not public.is_admin() then
    raise exception 'Only an admin can approve or reject a void.' using errcode = '42501';
  end if;

  select * into v_req from public.void_requests
    where id = p_request_id for update;
  if not found then
    raise exception 'This void request was not found.' using errcode = 'P0001';
  end if;
  if v_req.status <> 'pending' then
    raise exception 'This void request was already reviewed.' using errcode = 'P0001';
  end if;

  select * into v_sale from public.sales where id = v_req.sale_id for update;

  if coalesce(p_approve, false) then
    if v_sale.status <> 'completed' then
      raise exception 'This sale is already voided.' using errcode = 'P0001';
    end if;

    -- Restore stock in product order. Each restore is a ledger row.
    for v_item in
      select * from public.sale_items
      where sale_id = v_sale.id
      order by product_id
    loop
      insert into public.shop_stock (shop_id, product_id, quantity)
      values (v_sale.shop_id, v_item.product_id, 0)
      on conflict (shop_id, product_id) do nothing;

      select quantity into v_before from public.shop_stock
        where shop_id = v_sale.shop_id and product_id = v_item.product_id
        for update;
      v_after := v_before + v_item.quantity;

      update public.shop_stock
        set quantity = v_after, updated_at = now()
        where shop_id = v_sale.shop_id and product_id = v_item.product_id;

      insert into public.stock_movements (
        shop_id, product_id, movement_type, quantity_change,
        quantity_before, quantity_after, reference_type, reference_id,
        note, created_by
      ) values (
        v_sale.shop_id, v_item.product_id, 'void', v_item.quantity,
        v_before, v_after, 'sale', v_sale.id,
        'Void ' || v_sale.receipt_number, v_uid
      );
    end loop;

    update public.sales
      set status = 'voided', voided_at = now(),
          voided_by = v_uid, void_reason = v_req.reason
      where id = v_sale.id
      returning * into v_sale;

    update public.void_requests
      set status = 'approved', reviewed_by = v_uid,
          reviewed_at = now(), review_note = v_note
      where id = v_req.id
      returning * into v_req;

    perform public.log_audit(
      'void.approved',
      'sale',
      v_sale.id::text,
      jsonb_build_object(
        'receipt', v_sale.receipt_number, 'reason', v_req.reason,
        'note', v_note, 'total', v_sale.total
      )
    );
  else
    update public.void_requests
      set status = 'rejected', reviewed_by = v_uid,
          reviewed_at = now(), review_note = v_note
      where id = v_req.id
      returning * into v_req;

    perform public.log_audit(
      'void.rejected',
      'sale',
      v_sale.id::text,
      jsonb_build_object(
        'receipt', v_sale.receipt_number, 'reason', v_req.reason,
        'note', v_note
      )
    );
  end if;

  return jsonb_build_object('request', to_jsonb(v_req), 'sale', to_jsonb(v_sale));
end;
$$;

-- ---------------------------------------------------------------------------
-- Offline sync conflicts
-- ---------------------------------------------------------------------------
create or replace function public.report_sync_conflict(
  p_sale_id uuid,
  p_shop_id uuid,
  p_payload jsonb,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_row public.sync_conflicts%rowtype;
  v_reason text := left(coalesce(nullif(trim(coalesce(p_reason, '')), ''), 'Sync failed.'), 500);
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from p_shop_id then
    raise exception 'You can report only for your own shop.' using errcode = '42501';
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;

  select * into v_row from public.sync_conflicts where sale_id = p_sale_id;
  if found then
    return to_jsonb(v_row);
  end if;

  insert into public.sync_conflicts (sale_id, shop_id, cashier_id, payload, reason)
  values (p_sale_id, p_shop_id, v_uid, coalesce(p_payload, '{}'::jsonb), v_reason)
  returning * into v_row;

  perform public.log_audit(
    'sync.conflict',
    'sale',
    p_sale_id::text,
    jsonb_build_object('reason', v_reason, 'shop_id', p_shop_id)
  );

  return to_jsonb(v_row);
end;
$$;

create or replace function public.resolve_sync_conflict(
  p_conflict_id uuid,
  p_dismiss boolean default false,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.sync_conflicts%rowtype;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  if not public.is_admin() then
    raise exception 'Only an admin can resolve a sync conflict.' using errcode = '42501';
  end if;

  select * into v_row from public.sync_conflicts
    where id = p_conflict_id for update;
  if not found then
    raise exception 'This conflict was not found.' using errcode = 'P0001';
  end if;
  if v_row.status <> 'open' then
    raise exception 'This conflict is already closed.' using errcode = 'P0001';
  end if;

  update public.sync_conflicts
    set status = case when coalesce(p_dismiss, false) then 'dismissed' else 'resolved' end,
        resolved_by = auth.uid(),
        resolved_at = now(),
        resolution_note = v_note
    where id = v_row.id
    returning * into v_row;

  perform public.log_audit(
    'sync.' || v_row.status,
    'sale',
    v_row.sale_id::text,
    jsonb_build_object('note', v_note, 'conflict_id', v_row.id)
  );

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.create_sale(jsonb) from public, anon;
revoke all on function public.request_void(uuid, text) from public, anon;
revoke all on function public.review_void_request(uuid, boolean, text) from public, anon;
revoke all on function public.report_sync_conflict(uuid, uuid, jsonb, text) from public, anon;
revoke all on function public.resolve_sync_conflict(uuid, boolean, text) from public, anon;

grant execute on function public.create_sale(jsonb) to authenticated, service_role;
grant execute on function public.request_void(uuid, text) to authenticated, service_role;
grant execute on function public.review_void_request(uuid, boolean, text) to authenticated, service_role;
grant execute on function public.report_sync_conflict(uuid, uuid, jsonb, text) to authenticated, service_role;
grant execute on function public.resolve_sync_conflict(uuid, boolean, text) to authenticated, service_role;

-- Realtime for admin void and conflict screens.
alter publication supabase_realtime add table public.sync_conflicts;

-- Alfiya Bread and Cake House
-- Security hardening: clients may no longer call log_audit directly.
-- Only the database owner and service_role (and the security definer
-- functions that use it internally) can write audit rows through it.
-- App users still write their own audit rows through the RLS-protected
-- audit_log table when a policy allows it.

revoke execute on function public.log_audit(text, text, text, jsonb) from authenticated;

-- Alfiya Bread and Cake House
-- Record a successful user login in the audit log.
-- Called by the app right after a sign in succeeds. Security definer so
-- it can write the audit row even though clients cannot call log_audit.

create or replace function public.log_login()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'You must be signed in to record a login.' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.profiles where id = v_uid and is_active
  ) then
    raise exception 'Your account is not active.' using errcode = '42501';
  end if;

  perform public.log_audit(
    'login',
    'auth',
    v_uid::text,
    jsonb_build_object('at', now())
  );
end;
$$;

revoke all on function public.log_login() from public, anon;
grant execute on function public.log_login() to authenticated, service_role;

-- Service role access for Edge Functions.
--
-- On new Supabase projects the service_role may not have usage on the public
-- schema or access to its tables and sequences by default, which makes Edge
-- Functions fail. Grant them explicitly here.
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;

-- Cashiers need to read every active product so the stock tab can list
-- all of them (with zero when nothing is stocked yet).
drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (is_active and public.current_shop_id() is not null)
  );

-- Fill stock is on by default for new cashiers.
alter table public.profiles alter column can_fill_stock set default true;
update public.profiles set can_fill_stock = true where shop_id is not null;

-- Daily stock picture: add "filled by" (who recorded the delivery) so both
-- cashiers and admins see, per shop and day, received, sold, remaining and
-- who filled the stock. The return type changes, so the function is
-- recreated.
--
--   record_delivery(shop, items, note)       admin, or cashier with can_fill_stock
--   stock_summary(shop, date)                admin, or cashier of that shop

drop function if exists public.stock_summary(uuid, date);

create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
  unit text,
  price numeric,
  carried_over numeric,
  delivered numeric,
  sold numeric,
  voided numeric,
  returned numeric,
  damaged numeric,
  adjusted numeric,
  remaining numeric,
  filled_by text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
begin
  if not (public.is_admin() or p_shop_id = public.current_shop_id()) then
    raise exception 'You can see stock only for your own shop.' using errcode = '42501';
  end if;

  return query
  with mv as (
    select
      m.product_id,
      m.movement_type,
      m.quantity_change,
      m.created_by,
      (m.created_at at time zone 'Africa/Addis_Ababa')::date as bdate
    from public.stock_movements m
    where m.shop_id = p_shop_id
  ),
  scope as (
    select distinct mv.product_id from mv where mv.bdate <= v_date
    union
    select ss.product_id from public.shop_stock ss
      where ss.shop_id = p_shop_id
        and v_date = (now() at time zone 'Africa/Addis_Ababa')::date
  ),
  agg as (
    select
      s.product_id,
      coalesce(sum(case when mv.bdate < v_date then mv.quantity_change end), 0) as carried_over,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'delivery' then mv.quantity_change end), 0) as delivered,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'sale' then mv.quantity_change end), 0) as sold,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'void' then mv.quantity_change end), 0) as voided,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'return' then mv.quantity_change end), 0) as returned,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'damage' then mv.quantity_change end), 0) as damaged,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'adjustment' then mv.quantity_change end), 0) as adjusted,
      coalesce((
        select string_agg(distinct pr.full_name, ', ' order by pr.full_name)
        from mv d
        join public.profiles pr on pr.id = d.created_by
        where d.product_id = s.product_id
          and d.bdate = v_date
          and d.movement_type = 'delivery'
      ), '') as filled_by
    from scope s
    left join mv on mv.product_id = s.product_id
    group by s.product_id
  )
  select
    s.product_id,
    p.name,
    p.category_id,
    p.unit,
    p.price,
    a.carried_over,
    a.delivered,
    a.sold,
    a.voided,
    a.returned,
    a.damaged,
    a.adjusted,
    a.carried_over + a.delivered - a.sold + a.voided
      - a.returned - a.damaged + a.adjusted as remaining,
    a.filled_by
  from scope s
  join public.products p on p.id = s.product_id
  join agg a on a.product_id = s.product_id
  order by p.name;
end;
$$;

revoke all on function public.stock_summary(uuid, date) from public, anon;
grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;

-- Price tags and payment proof (redesign push 2).
--
-- * The products table stays in place and holds price tags: one row per
--   category + price (for example "Bread 20 ETB"). Stock stays per shop and
--   price tag in shop_stock.
-- * Payment can be Cash or Transfer (Bank / Telebirr). A transfer needs a
--   reference number or a photo kept in the private payment-proofs bucket.
-- * stock_summary also returns the category name so stock views can group by
--   category and price tag.
-- * User-facing messages say "price tag" instead of "product".

-- ---------------------------------------------------------------------------
-- Payment proof photo on sales
-- ---------------------------------------------------------------------------
alter table public.sales add column if not exists payment_photo_path text;

alter table public.sales drop constraint if exists sales_payment_reference_check;
alter table public.sales drop constraint if exists sales_check;
alter table public.sales add constraint sales_payment_reference_check check (
  (payment_method = 'cash')
  or (payment_reference is not null and length(trim(payment_reference)) > 0)
  or (
    payment_photo_path is not null
    and length(trim(payment_photo_path)) > 0
  )
);

-- ---------------------------------------------------------------------------
-- Private bucket for payment photos
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('payment-proofs', 'payment-proofs', false, 5242880,
   array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists "Cashiers upload payment proof" on storage.objects;
create policy "Cashiers upload payment proof"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'payment-proofs'
    and public.is_active_user()
    and split_part(name, '/', 1) = auth.uid()::text
  );

drop policy if exists "Payment proof read" on storage.objects;
create policy "Payment proof read"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'payment-proofs'
    and (
      public.is_admin()
      or split_part(name, '/', 1) = auth.uid()::text
    )
  );

-- ---------------------------------------------------------------------------
-- stock_summary: add category_name
-- ---------------------------------------------------------------------------
drop function if exists public.stock_summary(uuid, date);

create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
  category_name text,
  unit text,
  price numeric,
  carried_over numeric,
  delivered numeric,
  sold numeric,
  voided numeric,
  returned numeric,
  damaged numeric,
  adjusted numeric,
  remaining numeric,
  filled_by text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
begin
  if not (public.is_admin() or p_shop_id = public.current_shop_id()) then
    raise exception 'You can see stock only for your own shop.' using errcode = '42501';
  end if;

  return query
  with mv as (
    select
      m.product_id,
      m.movement_type,
      m.quantity_change,
      m.created_by,
      (m.created_at at time zone 'Africa/Addis_Ababa')::date as bdate
    from public.stock_movements m
    where m.shop_id = p_shop_id
  ),
  scope as (
    select distinct mv.product_id from mv where mv.bdate <= v_date
    union
    select ss.product_id from public.shop_stock ss
      where ss.shop_id = p_shop_id
        and v_date = (now() at time zone 'Africa/Addis_Ababa')::date
  ),
  agg as (
    select
      s.product_id,
      coalesce(sum(case when mv.bdate < v_date then mv.quantity_change end), 0) as carried_over,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'delivery' then mv.quantity_change end), 0) as delivered,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'sale' then mv.quantity_change end), 0) as sold,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'void' then mv.quantity_change end), 0) as voided,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'return' then mv.quantity_change end), 0) as returned,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'damage' then mv.quantity_change end), 0) as damaged,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'adjustment' then mv.quantity_change end), 0) as adjusted,
      coalesce((
        select string_agg(distinct pr.full_name, ', ' order by pr.full_name)
        from mv d
        join public.profiles pr on pr.id = d.created_by
        where d.product_id = s.product_id
          and d.bdate = v_date
          and d.movement_type = 'delivery'
      ), '') as filled_by
    from scope s
    left join mv on mv.product_id = s.product_id
    group by s.product_id
  )
  select
    s.product_id,
    p.name,
    p.category_id,
    c.name,
    p.unit,
    p.price,
    a.carried_over,
    a.delivered,
    a.sold,
    a.voided,
    a.returned,
    a.damaged,
    a.adjusted,
    a.carried_over + a.delivered - a.sold + a.voided
      - a.returned - a.damaged + a.adjusted as remaining,
    a.filled_by
  from scope s
  join public.products p on p.id = s.product_id
  join public.categories c on c.id = p.category_id
  join agg a on a.product_id = s.product_id
  order by c.sort_order, c.name, p.price, p.name;
end;
$$;

-- ---------------------------------------------------------------------------
-- record_delivery (same rules, "price tag" wording)
-- ---------------------------------------------------------------------------
create or replace function public.record_delivery(
  p_shop_id uuid,
  p_items jsonb,
  p_note text default null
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
  v_qty numeric(14, 3);
  v_ids uuid[] := '{}';
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_count integer := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and is_active) then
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
      select 1 from public.products where id = v_product_id and is_active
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

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'quantity')::numeric(14, 3);

    select quantity into v_before from public.shop_stock
      where shop_id = p_shop_id and product_id = v_product_id
      for update;
    v_after := v_before + v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = p_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      p_shop_id, v_product_id, 'delivery', v_qty,
      v_before, v_after, 'delivery', null,
      v_note, v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform public.log_audit(
    'stock.delivery',
    'shop',
    p_shop_id::text,
    jsonb_build_object('items', p_items, 'note', v_note, 'lines', v_count)
  );

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'lines', v_count,
    'recorded_at', now()
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- adjust_stock (same rules, "price tag" wording)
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

  if not exists (select 1 from public.shops where id = p_shop_id) then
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
    v_before, v_after, 'manual', null,
    v_note, v_uid
  )
  returning * into v_movement;

  perform public.log_audit(
    'stock.' || p_movement_type,
    'product',
    p_product_id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'change', v_change,
      'before', v_before, 'after', v_after, 'note', v_note
    )
  );

  return to_jsonb(v_movement);
end;
$$;

-- ---------------------------------------------------------------------------
-- create_sale: payment reference OR photo, "price tag" wording
-- ---------------------------------------------------------------------------
create or replace function public.create_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_sale_id uuid;
  v_shop_id uuid;
  v_shop public.shops%rowtype;
  v_existing public.sales%rowtype;
  v_method public.payment_method;
  v_reference text;
  v_photo text;
  v_cash_received numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_subtotal numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_line_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_category_name text;
  v_qty numeric(14, 3);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_qty_by_id jsonb := '{}'::jsonb;
  v_snapshot jsonb := '[]'::jsonb;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_sold_at timestamptz;
  v_business_date date;
  v_seq integer;
  v_receipt text;
  v_sale public.sales%rowtype;
  v_i integer;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_sale_id := (p_sale ->> 'id')::uuid;
    v_shop_id := (p_sale ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Sale id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_sale_id is null or v_shop_id is null then
    raise exception 'Sale id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.sales where id = v_sale_id;
  if found then
    if v_existing.cashier_id <> v_uid and not public.is_admin() then
      raise exception 'This sale belongs to another cashier.' using errcode = '42501';
    end if;
    return jsonb_build_object(
      'sale', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
        from public.sale_items si where si.sale_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  select * into v_shop from public.shops where id = v_shop_id and is_active;
  if not found then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;
  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can sell only in your own shop.' using errcode = '42501';
  end if;

  begin
    v_method := (p_sale ->> 'payment_method')::public.payment_method;
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  if v_method is null then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end if;

  v_reference := nullif(trim(coalesce(p_sale ->> 'payment_reference', '')), '');
  v_photo := nullif(trim(coalesce(p_sale ->> 'payment_photo_path', '')), '');
  if v_method <> 'cash' then
    if v_reference is null and v_photo is null then
      raise exception 'Enter the payment reference number or attach a payment photo.' using errcode = 'P0001';
    end if;
    if v_photo is not null then
      if length(v_photo) > 200 then
        raise exception 'The payment photo path is too long.' using errcode = 'P0001';
      end if;
      if v_photo not like (v_uid::text || '/%') then
        raise exception 'The payment photo is not valid.' using errcode = '42501';
      end if;
    end if;
  end if;
  if v_reference is not null and length(v_reference) > 80 then
    raise exception 'The reference number is too long.' using errcode = 'P0001';
  end if;
  if v_method = 'cash' then
    v_reference := null;
    v_photo := null;
  end if;

  begin
    v_cash_received := coalesce(nullif(p_sale ->> 'cash_received', '')::numeric, 0);
    v_discount := coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric, 0);
  exception when others then
    raise exception 'An amount in the sale is not valid.' using errcode = 'P0001';
  end;
  if v_cash_received < 0 or v_discount < 0 then
    raise exception 'Amounts cannot be negative.' using errcode = 'P0001';
  end if;

  begin
    v_sold_at := coalesce(nullif(p_sale ->> 'sold_at', '')::timestamptz, now());
  exception when others then
    v_sold_at := now();
  end;
  if v_sold_at > now() + interval '5 minutes' then
    v_sold_at := now();
  end if;
  if v_sold_at < now() - interval '7 days' then
    v_sold_at := now();
  end if;
  v_business_date := (v_sold_at at time zone 'Africa/Addis_Ababa')::date;

  if p_sale -> 'items' is null
      or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one price tag to the sale.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some items in the sale are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a sale.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_qty_by_id := jsonb_set(
      v_qty_by_id, array[v_product_id::text], to_jsonb(v_qty), true
    );
  end loop;

  perform 1 from public.shop_stock
    where shop_id = v_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  v_subtotal := 0;
  for v_i in 1 .. array_length(v_ids, 1) loop
    v_product_id := v_ids[v_i];
    v_qty := (v_qty_by_id ->> v_product_id::text)::numeric(14, 3);

    select p.* into v_product
      from public.products p
      join public.categories c on c.id = p.category_id
      where p.id = v_product_id and p.is_active and c.is_active;
    if not found then
      raise exception 'A price tag in the cart is no longer for sale.' using errcode = 'P0001';
    end if;

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id;
    if not found then
      v_before := 0;
    end if;
    if v_before < v_qty then
      raise exception 'Not enough stock for %: % % left.',
        v_product.name,
        trim(to_char(v_before, 'FM999999990.999')),
        v_product.unit
        using errcode = 'P0001';
    end if;

    select c.name into v_category_name from public.categories c
      where c.id = v_product.category_id;

    v_line := round(v_qty * v_product.price, 2);
    v_subtotal := v_subtotal + v_line;

    v_snapshot := v_snapshot || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', v_category_name,
      'unit', v_product.unit,
      'unit_price', v_product.price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  v_discount := round(v_discount, 2);
  if v_discount > 0 then
    if not (v_profile.role = 'admin' or v_profile.can_discount) then
      raise exception 'You do not have permission to give a discount.' using errcode = '42501';
    end if;
    if v_discount > v_subtotal then
      raise exception 'The discount cannot be more than the subtotal.' using errcode = 'P0001';
    end if;
  end if;

  select * into v_settings from public.settings where id = 1;
  if v_settings.tax_enabled and v_settings.tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_settings.tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  if v_method = 'cash' then
    v_cash_received := round(v_cash_received, 2);
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  insert into public.receipt_counters (shop_id, business_date, last_number)
  values (v_shop_id, v_business_date, 1)
  on conflict (shop_id, business_date)
    do update set last_number = public.receipt_counters.last_number + 1
  returning last_number into v_seq;

  v_receipt := 'R-' || to_char(v_business_date, 'YYMMDD')
    || '-' || upper(substr(replace(v_shop_id::text, '-', ''), 1, 4))
    || '-' || lpad(v_seq::text, 4, '0');

  insert into public.sales (
    id, receipt_number, shop_id, cashier_id, status,
    subtotal, discount_amount, tax_amount, total,
    payment_method, payment_reference, payment_photo_path,
    cash_received, change_amount,
    business_date, created_at
  ) values (
    v_sale_id, v_receipt, v_shop_id, v_uid, 'completed',
    v_subtotal, v_discount, v_tax, v_total,
    v_method, v_reference, v_photo,
    v_cash_received, v_change,
    v_business_date, v_sold_at
  )
  returning * into v_sale;

  for v_line_item in select * from jsonb_array_elements(v_snapshot) loop
    v_product_id := (v_line_item ->> 'product_id')::uuid;
    v_qty := (v_line_item ->> 'quantity')::numeric(14, 3);

    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_sale.id, v_product_id,
      v_line_item ->> 'name',
      v_line_item ->> 'category_name',
      v_line_item ->> 'unit',
      v_qty,
      (v_line_item ->> 'unit_price')::numeric(14, 2),
      (v_line_item ->> 'line_total')::numeric(14, 2)
    );

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id
      for update;
    v_after := v_before - v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = v_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      v_shop_id, v_product_id, 'sale', -v_qty,
      v_before, v_after, 'sale', v_sale.id,
      'Receipt ' || v_receipt, v_uid
    );
  end loop;

  return jsonb_build_object(
    'sale', to_jsonb(v_sale),
    'items', coalesce((
      select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
      from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

revoke all on function public.stock_summary(uuid, date) from public, anon;
revoke all on function public.record_delivery(uuid, jsonb, text) from public, anon;
revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;
revoke all on function public.create_sale(jsonb) from public, anon;

grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;
grant execute on function public.record_delivery(uuid, jsonb, text) to authenticated, service_role;
grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;
grant execute on function public.create_sale(jsonb) to authenticated, service_role;

-- Reports, dashboard and settings (Phase 3).
--
--   day_report(shop, date, cashier)    cash, bank, Telebirr, receipts, items
--                                      sold, received, remaining, counted
--                                      cash and difference for one day.
--   save_day_report(...)               saves counted cash in daily_closings.
--   admin_report(from, to, shop, cashier)
--                                      overall, per shop, per cashier, per day
--                                      and per price tag totals for a period.
--   dashboard_snapshot(shop)           live totals for the admin dashboard.
--
-- All reports read completed sales only, except the void counters.
-- Business dates follow Africa/Addis_Ababa (UTC+3, no daylight saving).

-- ---------------------------------------------------------------------------
-- day_report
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
    and status = 'completed'
    and (v_scope is null or cashier_id = v_scope);

  select count(*), coalesce(sum(total), 0)
  into v_voided_count, v_voided_total
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'voided'
    and (v_scope is null or cashier_id = v_scope);

  select coalesce(sum(si.quantity), 0)
  into v_items_sold
  from public.sale_items si
  join public.sales s on s.id = si.sale_id
  where s.shop_id = p_shop_id
    and s.business_date = v_date
    and s.status = 'completed'
    and (v_scope is null or s.cashier_id = v_scope);

  with scope as (
    select distinct si.product_id
    from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where s.shop_id = p_shop_id
      and s.business_date = v_date
      and s.status = 'completed'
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
      and s.status = 'completed'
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
-- save_day_report: record the counted cash for the day.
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

  -- Expected cash is the cash from completed sales for this shop, day and
  -- cashier (or the whole shop when an admin saves without a cashier).
  select coalesce(sum(total), 0) into v_expected
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'completed'
    and payment_method = 'cash'
    and (v_scope is null or cashier_id = v_scope);

  select coalesce(jsonb_agg(jsonb_build_object(
    'product_id', p.id,
    'name', p.name,
    'sold', coalesce((
      select sum(si.quantity) from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where si.product_id = p.id
        and s.shop_id = p_shop_id
        and s.business_date = v_date
        and s.status = 'completed'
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
      and s.status = 'completed'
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
-- admin_report: overall, per shop, per cashier, per day and per price tag.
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
        and s.status = 'completed'
        and (p_shop_id is null or s.shop_id = p_shop_id)
        and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    ), 0),
    'voided_count', (
      select count(*) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided'
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    ),
    'voided_total', (
      select coalesce(sum(v.total), 0) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided'
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    )
  )
  into v_summary
  from public.sales
  where business_date between v_from and v_to
    and status = 'completed'
    and (p_shop_id is null or shop_id = p_shop_id)
    and (p_cashier_id is null or cashier_id = p_cashier_id);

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
        and s.status = 'completed'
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
      and s.status = 'completed'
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
        and s.status = 'completed'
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
      and s.status = 'completed'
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
    'transfer_total', d.bank_total + d.telebirr_total
  ) order by d.business_date), '[]'::jsonb)
  into v_by_day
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
      and s.status = 'completed'
      and (p_shop_id is null or s.shop_id = p_shop_id)
      and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    group by s.business_date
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
      and s.status = 'completed'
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
    'by_price_tag', v_by_price_tag
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- dashboard_snapshot: live admin dashboard data.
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
        and s.status = 'completed'
        and (p_shop_id is null or s.shop_id = p_shop_id)
    ), 0)
  )
  into v_today_json
  from public.sales
  where business_date = v_today
    and status = 'completed'
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(sum(total), 0) into v_month_total
  from public.sales
  where business_date between v_month_start and v_today
    and status = 'completed'
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(sum(ss.quantity), 0) into v_remaining
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  where p.is_active
    and (p_shop_id is null or ss.shop_id = p_shop_id);

  select count(*) into v_low_count
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  join public.shops sh on sh.id = ss.shop_id
  where p.is_active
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
    where p.is_active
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
      and s.status = 'completed'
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
      and s.status = 'completed'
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

-- Realtime for the admin dashboard and reports.
do $$
begin
  begin
    alter publication supabase_realtime add table public.sale_items;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.daily_closings;
  exception when duplicate_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.settings;
  exception when duplicate_object then null;
  end;
end $$;

-- Money entries (expenses and extra income) and saved receipt snapshots.
--
-- * public.money_entries keeps every expense and extra income entry.
--   Entries are written only through record_money_entry() and are never
--   edited or deleted. An admin voids a wrong entry with a reason; it stays
--   visible and is marked VOIDED. Voided entries do not count in totals.
--   Extra income is separate from sales and is never counted twice.
-- * public.sales.receipt_snapshot keeps everything printed on the receipt at
--   the time of sale, so later settings or price changes never alter old
--   receipts.
-- * day_report, admin_report, save_day_report and dashboard_snapshot include
--   extra income, expenses, the net result and the expected cash:
--   cash sales + cash income - cash expenses. Bank and Telebirr do not
--   change the expected cash in the drawer.

-- ---------------------------------------------------------------------------
-- Receipt snapshot column
-- ---------------------------------------------------------------------------
alter table public.sales add column if not exists receipt_snapshot jsonb;

-- ---------------------------------------------------------------------------
-- Money entries table
-- ---------------------------------------------------------------------------
create table if not exists public.money_entries (
  id uuid primary key,
  shop_id uuid not null references public.shops (id),
  recorded_by uuid not null references public.profiles (id),
  entry_type text not null check (entry_type in ('expense', 'income')),
  amount numeric(14, 2) not null check (amount > 0),
  reason text not null check (length(trim(reason)) between 1 and 300),
  paid_by text not null check (paid_by in ('cash', 'bank', 'telebirr')),
  status text not null default 'active' check (status in ('active', 'voided')),
  business_date date not null,
  recorded_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references public.profiles (id),
  void_reason text,
  check (
    status = 'active'
    or (
      voided_at is not null
      and voided_by is not null
      and void_reason is not null
      and length(trim(void_reason)) > 0
    )
  )
);
create index if not exists money_entries_shop_date_idx
  on public.money_entries (shop_id, business_date);
create index if not exists money_entries_recorded_by_idx
  on public.money_entries (recorded_by, business_date);

alter table public.money_entries enable row level security;
revoke all on public.money_entries from public, anon, authenticated;
grant select on public.money_entries to authenticated;
grant select, insert, update, delete on public.money_entries to service_role;

-- Cashiers see only their own entries. Admins see all entries.
drop policy if exists money_entries_select on public.money_entries;
create policy money_entries_select on public.money_entries
  for select to authenticated
  using (
    public.is_admin()
    or (
      recorded_by = auth.uid()
      and shop_id = public.current_shop_id()
      and public.is_active_user()
    )
  );

-- Entries are append-only. Only void_money_entry() may mark an entry voided.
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
  if new.id is distinct from old.id
      or new.shop_id is distinct from old.shop_id
      or new.recorded_by is distinct from old.recorded_by
      or new.entry_type is distinct from old.entry_type
      or new.amount is distinct from old.amount
      or new.reason is distinct from old.reason
      or new.paid_by is distinct from old.paid_by
      or new.business_date is distinct from old.business_date
      or new.recorded_at is distinct from old.recorded_at
      or old.status <> 'active' then
    raise exception 'A money entry can only be voided, not edited.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists money_entries_guard on public.money_entries;
create trigger money_entries_guard
  before update or delete on public.money_entries
  for each row execute function public.guard_money_entries();

-- ---------------------------------------------------------------------------
-- record_money_entry: save an expense or extra income entry.
-- The id comes from the client (UUID), so an offline retry never duplicates.
-- ---------------------------------------------------------------------------
create or replace function public.record_money_entry(p_entry jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_id uuid;
  v_shop_id uuid;
  v_existing public.money_entries%rowtype;
  v_type text;
  v_amount numeric(14, 2);
  v_reason text;
  v_paid_by text;
  v_at timestamptz;
  v_date date;
  v_row public.money_entries%rowtype;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_entry is null or jsonb_typeof(p_entry) <> 'object' then
    raise exception 'Entry data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_entry ->> 'id')::uuid;
    v_shop_id := (p_entry ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Entry id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Entry id or shop is missing.' using errcode = 'P0001';
  end if;

  -- Idempotent retry: the same id never creates a second entry.
  select * into v_existing from public.money_entries where id = v_id;
  if found then
    if v_existing.recorded_by <> v_uid and not public.is_admin() then
      raise exception 'This entry belongs to another user.' using errcode = '42501';
    end if;
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can record money only for your own shop.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.shops where id = v_shop_id and is_active) then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;

  v_type := trim(coalesce(p_entry ->> 'entry_type', ''));
  if v_type not in ('expense', 'income') then
    raise exception 'Choose expense or income.' using errcode = 'P0001';
  end if;

  begin
    v_amount := round((p_entry ->> 'amount')::numeric, 2);
  exception when others then
    raise exception 'Enter a valid amount.' using errcode = 'P0001';
  end;
  if v_amount is null or v_amount <= 0 then
    raise exception 'The amount must be more than zero.' using errcode = 'P0001';
  end if;

  v_reason := trim(coalesce(p_entry ->> 'reason', ''));
  if v_reason = '' then
    raise exception 'Write a reason.' using errcode = 'P0001';
  end if;
  if length(v_reason) > 300 then
    raise exception 'The reason must be 300 characters or less.' using errcode = 'P0001';
  end if;

  v_paid_by := trim(coalesce(p_entry ->> 'paid_by', ''));
  if v_paid_by not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;

  -- The server records the time. Offline entries keep the time they were
  -- made (up to 30 days old). The business date follows Addis Ababa.
  begin
    v_at := coalesce(nullif(p_entry ->> 'recorded_at', '')::timestamptz, now());
  exception when others then
    v_at := now();
  end;
  if v_at > now() + interval '5 minutes' then
    v_at := now();
  end if;
  if v_at < now() - interval '30 days' then
    v_at := now();
  end if;
  v_date := (v_at at time zone 'Africa/Addis_Ababa')::date;

  insert into public.money_entries (
    id, shop_id, recorded_by, entry_type, amount, reason, paid_by,
    business_date, recorded_at
  ) values (
    v_id, v_shop_id, v_uid, v_type, v_amount, v_reason, v_paid_by,
    v_date, v_at
  )
  returning * into v_row;

  perform public.log_audit(
    'money.' || v_type,
    'money_entry',
    v_row.id::text,
    jsonb_build_object(
      'shop_id', v_shop_id, 'amount', v_amount, 'paid_by', v_paid_by,
      'reason', v_reason, 'recorded_at', v_at
    )
  );

  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- void_money_entry: an admin voids a wrong entry with a reason.
-- The entry stays visible and is marked VOIDED.
-- ---------------------------------------------------------------------------
create or replace function public.void_money_entry(
  p_entry_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.money_entries%rowtype;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if not public.is_admin() then
    raise exception 'Only an admin can void a money entry.' using errcode = '42501';
  end if;
  if p_entry_id is null then
    raise exception 'The entry is missing.' using errcode = 'P0001';
  end if;

  select * into v_row from public.money_entries
    where id = p_entry_id for update;
  if not found then
    raise exception 'This entry was not found.' using errcode = 'P0001';
  end if;
  if v_row.status <> 'active' then
    raise exception 'This entry is already voided.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then
    raise exception 'Write a void reason with 3 to 300 characters.' using errcode = 'P0001';
  end if;

  perform set_config('alfiya.money_void', 'on', true);
  update public.money_entries
    set status = 'voided', voided_at = now(),
        voided_by = auth.uid(), void_reason = v_reason
    where id = v_row.id
    returning * into v_row;
  perform set_config('alfiya.money_void', '', true);

  perform public.log_audit(
    'money.voided',
    'money_entry',
    v_row.id::text,
    jsonb_build_object(
      'shop_id', v_row.shop_id, 'entry_type', v_row.entry_type,
      'amount', v_row.amount, 'reason', v_reason
    )
  );

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.record_money_entry(jsonb) from public, anon;
revoke all on function public.void_money_entry(uuid, text) from public, anon;
grant execute on function public.record_money_entry(jsonb) to authenticated, service_role;
grant execute on function public.void_money_entry(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Backfill old sales: build the receipt snapshot from the stored data.
-- Settings, shop name/address/phone and cashier name are taken as they are
-- now, because the old values at the time of sale are not stored.
-- ---------------------------------------------------------------------------
update public.sales s
set receipt_snapshot = jsonb_build_object(
  'brand_name', coalesce(nullif(trim(st.brand_name), ''), 'Alfiya'),
  'logo_url', st.logo_url,
  'address', st.address,
  'phone', st.phone,
  'tin', st.tin,
  'receipt_footer', st.receipt_footer,
  'currency', st.currency,
  'tax_enabled', st.tax_enabled,
  'tax_rate', st.tax_rate,
  'shop_name', sh.name,
  'shop_address', sh.address,
  'shop_phone', sh.phone,
  'cashier_name', coalesce(pr.full_name, ''),
  'receipt_number', s.receipt_number,
  'created_at', s.created_at,
  'business_date', s.business_date,
  'payment_method', s.payment_method,
  'payment_reference', s.payment_reference,
  'payment_photo_path', s.payment_photo_path,
  'subtotal', s.subtotal,
  'discount_amount', s.discount_amount,
  'tax_amount', s.tax_amount,
  'total', s.total,
  'cash_received', s.cash_received,
  'change_amount', s.change_amount,
  'lines', coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id,
      'name', si.product_name,
      'category_name', si.category_name,
      'unit', si.unit,
      'quantity', si.quantity,
      'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si
    where si.sale_id = s.id
  ), '[]'::jsonb),
  'backfilled', true
)
from public.settings st, public.shops sh, public.profiles pr
where s.receipt_snapshot is null
  and st.id = 1
  and sh.id = s.shop_id
  and pr.id = s.cashier_id;

-- ---------------------------------------------------------------------------
-- create_sale: also saves the receipt snapshot.
-- ---------------------------------------------------------------------------
create or replace function public.create_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_sale_id uuid;
  v_shop_id uuid;
  v_shop public.shops%rowtype;
  v_existing public.sales%rowtype;
  v_method public.payment_method;
  v_reference text;
  v_photo text;
  v_cash_received numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_subtotal numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_line_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_category_name text;
  v_qty numeric(14, 3);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_qty_by_id jsonb := '{}'::jsonb;
  v_snapshot jsonb := '[]'::jsonb;
  v_receipt_snapshot jsonb;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_sold_at timestamptz;
  v_business_date date;
  v_seq integer;
  v_receipt text;
  v_sale public.sales%rowtype;
  v_i integer;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_sale_id := (p_sale ->> 'id')::uuid;
    v_shop_id := (p_sale ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Sale id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_sale_id is null or v_shop_id is null then
    raise exception 'Sale id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.sales where id = v_sale_id;
  if found then
    if v_existing.cashier_id <> v_uid and not public.is_admin() then
      raise exception 'This sale belongs to another cashier.' using errcode = '42501';
    end if;
    return jsonb_build_object(
      'sale', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
        from public.sale_items si where si.sale_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  select * into v_shop from public.shops where id = v_shop_id and is_active;
  if not found then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;
  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can sell only in your own shop.' using errcode = '42501';
  end if;

  begin
    v_method := (p_sale ->> 'payment_method')::public.payment_method;
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  if v_method is null then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end if;

  v_reference := nullif(trim(coalesce(p_sale ->> 'payment_reference', '')), '');
  v_photo := nullif(trim(coalesce(p_sale ->> 'payment_photo_path', '')), '');
  if v_method <> 'cash' then
    if v_reference is null and v_photo is null then
      raise exception 'Enter the payment reference number or attach a payment photo.' using errcode = 'P0001';
    end if;
    if v_photo is not null then
      if length(v_photo) > 200 then
        raise exception 'The payment photo path is too long.' using errcode = 'P0001';
      end if;
      if v_photo not like (v_uid::text || '/%') then
        raise exception 'The payment photo is not valid.' using errcode = '42501';
      end if;
    end if;
  end if;
  if v_reference is not null and length(v_reference) > 80 then
    raise exception 'The reference number is too long.' using errcode = 'P0001';
  end if;
  if v_method = 'cash' then
    v_reference := null;
    v_photo := null;
  end if;

  begin
    v_cash_received := coalesce(nullif(p_sale ->> 'cash_received', '')::numeric, 0);
    v_discount := coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric, 0);
  exception when others then
    raise exception 'An amount in the sale is not valid.' using errcode = 'P0001';
  end;
  if v_cash_received < 0 or v_discount < 0 then
    raise exception 'Amounts cannot be negative.' using errcode = 'P0001';
  end if;

  begin
    v_sold_at := coalesce(nullif(p_sale ->> 'sold_at', '')::timestamptz, now());
  exception when others then
    v_sold_at := now();
  end;
  if v_sold_at > now() + interval '5 minutes' then
    v_sold_at := now();
  end if;
  if v_sold_at < now() - interval '7 days' then
    v_sold_at := now();
  end if;
  v_business_date := (v_sold_at at time zone 'Africa/Addis_Ababa')::date;

  if p_sale -> 'items' is null
      or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one price tag to the sale.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some items in the sale are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a sale.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_qty_by_id := jsonb_set(
      v_qty_by_id, array[v_product_id::text], to_jsonb(v_qty), true
    );
  end loop;

  perform 1 from public.shop_stock
    where shop_id = v_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  v_subtotal := 0;
  for v_i in 1 .. array_length(v_ids, 1) loop
    v_product_id := v_ids[v_i];
    v_qty := (v_qty_by_id ->> v_product_id::text)::numeric(14, 3);

    select p.* into v_product
      from public.products p
      join public.categories c on c.id = p.category_id
      where p.id = v_product_id and p.is_active and c.is_active;
    if not found then
      raise exception 'A price tag in the cart is no longer for sale.' using errcode = 'P0001';
    end if;

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id;
    if not found then
      v_before := 0;
    end if;
    if v_before < v_qty then
      raise exception 'Not enough stock for %: % % left.',
        v_product.name,
        trim(to_char(v_before, 'FM999999990.999')),
        v_product.unit
        using errcode = 'P0001';
    end if;

    select c.name into v_category_name from public.categories c
      where c.id = v_product.category_id;

    v_line := round(v_qty * v_product.price, 2);
    v_subtotal := v_subtotal + v_line;

    v_snapshot := v_snapshot || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', v_category_name,
      'unit', v_product.unit,
      'unit_price', v_product.price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  v_discount := round(v_discount, 2);
  if v_discount > 0 then
    if not (v_profile.role = 'admin' or v_profile.can_discount) then
      raise exception 'You do not have permission to give a discount.' using errcode = '42501';
    end if;
    if v_discount > v_subtotal then
      raise exception 'The discount cannot be more than the subtotal.' using errcode = 'P0001';
    end if;
  end if;

  select * into v_settings from public.settings where id = 1;
  if v_settings.tax_enabled and v_settings.tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_settings.tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  if v_method = 'cash' then
    v_cash_received := round(v_cash_received, 2);
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  insert into public.receipt_counters (shop_id, business_date, last_number)
  values (v_shop_id, v_business_date, 1)
  on conflict (shop_id, business_date)
    do update set last_number = public.receipt_counters.last_number + 1
  returning last_number into v_seq;

  v_receipt := 'R-' || to_char(v_business_date, 'YYMMDD')
    || '-' || upper(substr(replace(v_shop_id::text, '-', ''), 1, 4))
    || '-' || lpad(v_seq::text, 4, '0');

  -- Receipt snapshot: everything printed on the receipt at the time of sale.
  v_receipt_snapshot := jsonb_build_object(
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
    'cashier_name', v_profile.full_name,
    'receipt_number', v_receipt,
    'created_at', v_sold_at,
    'business_date', v_business_date,
    'payment_method', v_method,
    'payment_reference', v_reference,
    'payment_photo_path', v_photo,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'tax_amount', v_tax,
    'total', v_total,
    'cash_received', v_cash_received,
    'change_amount', v_change,
    'lines', v_snapshot,
    'backfilled', false
  );

  insert into public.sales (
    id, receipt_number, shop_id, cashier_id, status,
    subtotal, discount_amount, tax_amount, total,
    payment_method, payment_reference, payment_photo_path,
    cash_received, change_amount,
    business_date, created_at, receipt_snapshot
  ) values (
    v_sale_id, v_receipt, v_shop_id, v_uid, 'completed',
    v_subtotal, v_discount, v_tax, v_total,
    v_method, v_reference, v_photo,
    v_cash_received, v_change,
    v_business_date, v_sold_at, v_receipt_snapshot
  )
  returning * into v_sale;

  for v_line_item in select * from jsonb_array_elements(v_snapshot) loop
    v_product_id := (v_line_item ->> 'product_id')::uuid;
    v_qty := (v_line_item ->> 'quantity')::numeric(14, 3);

    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_sale.id, v_product_id,
      v_line_item ->> 'name',
      v_line_item ->> 'category_name',
      v_line_item ->> 'unit',
      v_qty,
      (v_line_item ->> 'unit_price')::numeric(14, 2),
      (v_line_item ->> 'line_total')::numeric(14, 2)
    );

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id
      for update;
    v_after := v_before - v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = v_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      v_shop_id, v_product_id, 'sale', -v_qty,
      v_before, v_after, 'sale', v_sale.id,
      'Receipt ' || v_receipt, v_uid
    );
  end loop;

  return jsonb_build_object(
    'sale', to_jsonb(v_sale),
    'items', coalesce((
      select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
      from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

revoke all on function public.create_sale(jsonb) from public, anon;
grant execute on function public.create_sale(jsonb) to authenticated, service_role;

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
    and status = 'completed'
    and (v_scope is null or cashier_id = v_scope);

  select count(*), coalesce(sum(total), 0)
  into v_voided_count, v_voided_total
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'voided'
    and (v_scope is null or cashier_id = v_scope);

  select coalesce(sum(si.quantity), 0)
  into v_items_sold
  from public.sale_items si
  join public.sales s on s.id = si.sale_id
  where s.shop_id = p_shop_id
    and s.business_date = v_date
    and s.status = 'completed'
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
    and status = 'active'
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
    and (v_scope is null or e.recorded_by = v_scope);

  with scope as (
    select distinct si.product_id
    from public.sale_items si
    join public.sales s on s.id = si.sale_id
    where s.shop_id = p_shop_id
      and s.business_date = v_date
      and s.status = 'completed'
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
      and s.status = 'completed'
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
    and status = 'completed'
    and payment_method = 'cash'
    and (v_scope is null or cashier_id = v_scope);

  select v_expected + coalesce(sum(
      case when entry_type = 'income' then amount else -amount end
    ), 0)
  into v_expected
  from public.money_entries
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'active'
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
        and s.status = 'completed'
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
      and s.status = 'completed'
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
        and s.status = 'completed'
        and (p_shop_id is null or s.shop_id = p_shop_id)
        and (p_cashier_id is null or s.cashier_id = p_cashier_id)
    ), 0),
    'voided_count', (
      select count(*) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided'
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    ),
    'voided_total', (
      select coalesce(sum(v.total), 0) from public.sales v
      where v.business_date between v_from and v_to
        and v.status = 'voided'
        and (p_shop_id is null or v.shop_id = p_shop_id)
        and (p_cashier_id is null or v.cashier_id = p_cashier_id)
    )
  )
  into v_summary
  from public.sales
  where business_date between v_from and v_to
    and status = 'completed'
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
    and status = 'active'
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
        and s.status = 'completed'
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
      and s.status = 'completed'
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
        and s.status = 'completed'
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
      and s.status = 'completed'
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
        and s.status = 'completed'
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
        and e.status = 'active'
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
      and s.status = 'completed'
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
        and s.status = 'completed'
        and (p_shop_id is null or s.shop_id = p_shop_id)
    ), 0)
  )
  into v_today_json
  from public.sales
  where business_date = v_today
    and status = 'completed'
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(sum(total), 0) into v_month_total
  from public.sales
  where business_date between v_month_start and v_today
    and status = 'completed'
    and (p_shop_id is null or shop_id = p_shop_id);

  select
    coalesce(sum(case when entry_type = 'income' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' then amount end), 0),
    coalesce(sum(case when entry_type = 'income' and paid_by = 'cash' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' and paid_by = 'cash' then amount end), 0)
  into v_income, v_expense, v_cash_income, v_cash_expense
  from public.money_entries
  where business_date = v_today
    and status = 'active'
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
  where p.is_active
    and (p_shop_id is null or ss.shop_id = p_shop_id);

  select count(*) into v_low_count
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  join public.shops sh on sh.id = ss.shop_id
  where p.is_active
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
    where p.is_active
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
      and s.status = 'completed'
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
      and s.status = 'completed'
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

-- Realtime for the dashboard when money entries change.
do $$
begin
  begin
    alter publication supabase_realtime add table public.money_entries;
  exception when duplicate_object then null;
  end;
end $$;
