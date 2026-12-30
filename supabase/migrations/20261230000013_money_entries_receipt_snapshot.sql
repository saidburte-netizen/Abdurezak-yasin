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
