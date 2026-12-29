revoke all on function public.report_sync_conflict(uuid, uuid, jsonb, text) from public, anon;

revoke all on function public.resolve_sync_conflict(uuid, boolean, text) from public, anon;

grant execute on function public.create_sale(jsonb) to authenticated, service_role;

grant execute on function public.request_void(uuid, text) to authenticated, service_role;

grant execute on function public.review_void_request(uuid, boolean, text) to authenticated, service_role;

grant execute on function public.report_sync_conflict(uuid, uuid, jsonb, text) to authenticated, service_role;

grant execute on function public.resolve_sync_conflict(uuid, boolean, text) to authenticated, service_role;

-- Realtime for admin void and conflict screens.
alter publication supabase_realtime add table public.sync_conflicts;

-- ============================================================
-- FILE: supabase/migrations/20261228000006_revoke_log_audit.sql
-- ============================================================
-- Alfiya Bread and Cake House
-- Security hardening: clients may no longer call log_audit directly.
-- Only the database owner and service_role (and the security definer
-- functions that use it internally) can write audit rows through it.
-- App users still write their own audit rows through the RLS-protected
-- audit_log table when a policy allows it.

revoke execute on function public.log_audit(text, text, text, jsonb) from authenticated;

-- ============================================================
-- FILE: supabase/migrations/20261228000007_login_audit.sql
-- ============================================================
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

-- ============================================================
-- FILE: supabase/migrations/20261228000008_service_role_grants.sql
-- ============================================================
-- Service role access for Edge Functions.
--
-- On new Supabase projects the service_role may not have usage on the public
-- schema or access to its tables and sequences by default, which makes Edge
-- Functions fail. Grant them explicitly here.
grant usage on schema public to service_role;

grant all on all tables in schema public to service_role;

grant all on all sequences in schema public to service_role;

-- ============================================================
-- FILE: supabase/migrations/20261228000009_cashier_stock_rls.sql
-- ============================================================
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

-- ============================================================
-- FILE: supabase/migrations/20261228000010_stock_summary_filler.sql
-- ============================================================
-- Daily stock picture: add "filled by" (who recorded the delivery) so both
-- cashiers and admins see, per shop and day, received, sold, remaining and
-- who filled the stock. The return type changes, so the function is
-- recreated.
--
--   record_delivery(shop, items, note)       admin, or cashier with can_fill_stock
--   stock_summary(shop, date)                admin, or cashier of that shop

drop function if exists public.stock_summary(uuid, date);
