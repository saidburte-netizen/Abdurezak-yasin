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
