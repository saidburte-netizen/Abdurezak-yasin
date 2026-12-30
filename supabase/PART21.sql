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
