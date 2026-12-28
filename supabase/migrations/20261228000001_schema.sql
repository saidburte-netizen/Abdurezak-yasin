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
