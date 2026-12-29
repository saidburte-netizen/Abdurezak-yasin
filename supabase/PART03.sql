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

-- ============================================================
-- FILE: supabase/migrations/20261228000002_rls.sql
-- ============================================================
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
