-- ============================================================
-- FILE: supabase/migrations/20261228000001_schema.sql
-- ============================================================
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
