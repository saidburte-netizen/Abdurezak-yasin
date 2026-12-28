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
