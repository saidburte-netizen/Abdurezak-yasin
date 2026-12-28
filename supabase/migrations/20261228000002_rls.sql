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
