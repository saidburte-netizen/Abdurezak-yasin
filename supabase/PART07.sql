revoke all on function public.record_delivery(uuid, jsonb, text) from public, anon;

revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;

revoke all on function public.stock_summary(uuid, date) from public, anon;

grant execute on function public.record_delivery(uuid, jsonb, text) to authenticated, service_role;

grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;

grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;

-- ============================================================
-- FILE: supabase/migrations/20261228000005_sales_functions.sql
-- ============================================================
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
