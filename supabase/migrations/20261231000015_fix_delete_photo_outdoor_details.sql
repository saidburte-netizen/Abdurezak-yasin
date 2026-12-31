-- Fix delete / recreate names, permanent delete from History, outdoor delivery
-- place and item details, and admin transfer photo delete.
--
-- 1. A deleted shop, category or price tag does not block a new record with
--    the same name. Unique names apply to active rows only.
-- 2. admin_purge_record removes a deleted record from History forever.
-- 3. Outdoor deliveries keep an optional place and their product lines show
--    in statements and period reports.
-- 4. Admins can delete a transfer receipt photo. Cashiers keep upload and
--    view access.

-- ---------------------------------------------------------------------------
-- Active-only unique names (a deleted record frees its name again)
-- ---------------------------------------------------------------------------
drop index if exists public.shops_name_unique;
create unique index shops_name_unique
  on public.shops (lower(name)) where deleted_at is null;

drop index if exists public.categories_name_unique;
create unique index categories_name_unique
  on public.categories (lower(name)) where deleted_at is null;

drop index if exists public.products_name_unique;
create unique index products_name_unique
  on public.products (lower(name)) where deleted_at is null;

-- ---------------------------------------------------------------------------
-- Outdoor delivery place and product details
-- ---------------------------------------------------------------------------
alter table public.outdoor_deliveries add column if not exists place text;

create or replace function public.save_outdoor_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
  v_clean jsonb;
  v_total numeric(14, 2);
  v_row public.outdoor_deliveries%rowtype;
  v_item jsonb;
begin
  if p_delivery is null or jsonb_typeof(p_delivery) <> 'object' then
    raise exception 'Delivery data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_delivery ->> 'id')::uuid;
    v_shop_id := (p_delivery ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Delivery id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Delivery id or shop is missing.' using errcode = 'P0001';
  end if;
  if length(coalesce(p_delivery ->> 'place', '')) > 200 then
    raise exception 'The place is too long.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_deliveries where id = v_id;
  if found then
    return jsonb_build_object(
      'delivery', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
        from public.outdoor_delivery_items i where i.delivery_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_delivery ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
  exception when others then
    raise exception 'The delivery date is not valid.' using errcode = 'P0001';
  end;

  v_clean := public.outdoor_clean_items(p_delivery -> 'items');
  v_total := round((v_clean ->> 'total')::numeric, 2);

  insert into public.outdoor_deliveries (
    id, shop_id, business_date, total, note, place, created_by
  ) values (
    v_id, v_shop_id, v_date, v_total,
    nullif(trim(coalesce(p_delivery ->> 'note', '')), ''),
    nullif(trim(coalesce(p_delivery ->> 'place', '')), ''), v_uid
  ) returning * into v_row;

  for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
    insert into public.outdoor_delivery_items (
      delivery_id, category_name, product_id, price_tag, unit,
      quantity, unit_price, line_total, sort_order
    ) values (
      v_row.id,
      v_item ->> 'category_name',
      (v_item ->> 'product_id')::uuid,
      v_item ->> 'price_tag',
      v_item ->> 'unit',
      (v_item ->> 'quantity')::numeric(14, 3),
      (v_item ->> 'unit_price')::numeric(14, 2),
      (v_item ->> 'line_total')::numeric(14, 5),
      (v_item ->> 'sort_order')::int
    );
  end loop;

  perform public.log_audit(
    'outdoor.delivery_created', 'outdoor_delivery', v_row.id::text,
    jsonb_build_object('shop_id', v_shop_id, 'total', v_total, 'business_date', v_date)
  );
  return jsonb_build_object(
    'delivery', to_jsonb(v_row),
    'items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_row.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

create or replace function public.outdoor_statement(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_shop public.outdoor_shops%rowtype;
  v_balance numeric(14, 2);
  v_delivered numeric(14, 2) := 0;
  v_paid numeric(14, 2) := 0;
  v_entries jsonb := '[]'::jsonb;
  v_row record;
begin
  perform public.require_admin();
  select * into v_shop from public.outdoor_shops
    where id = p_shop_id and deleted_at is null;
  if not found then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;
  v_balance := v_shop.opening_balance;

  for v_row in
    select * from (
      select
        d.id, 'delivery'::text as kind, d.business_date, d.created_at,
        coalesce((
          select string_agg(
            i.price_tag || ' ' || trim(to_char(i.quantity, 'FM999999990.999'))
            || ' x ' || trim(to_char(i.unit_price, 'FM999999990.00')),
            ', ' order by i.sort_order, i.id
          ) from public.outdoor_delivery_items i where i.delivery_id = d.id
        ), 'Delivery') as description,
        d.total as amount, null::text as method, d.note as reference,
        d.place,
        coalesce((
          select jsonb_agg(jsonb_build_object(
            'category_name', i.category_name, 'product_id', i.product_id,
            'price_tag', i.price_tag, 'unit', i.unit, 'quantity', i.quantity,
            'unit_price', i.unit_price, 'line_total', i.line_total
          ) order by i.sort_order, i.id)
          from public.outdoor_delivery_items i where i.delivery_id = d.id
        ), '[]'::jsonb) as items
      from public.outdoor_deliveries d
      where d.shop_id = p_shop_id and d.deleted_at is null
      union all
      select
        p.id, 'payment'::text, p.business_date, p.created_at,
        'Payment'::text as description,
        p.amount, p.method, p.reference,
        null::text as place, '[]'::jsonb as items
      from public.outdoor_payments p
      where p.shop_id = p_shop_id and p.deleted_at is null
    ) x
    order by x.business_date, x.created_at, x.kind
  loop
    if v_row.kind = 'delivery' then
      v_balance := v_balance + v_row.amount;
      v_delivered := v_delivered + v_row.amount;
    else
      v_balance := v_balance - v_row.amount;
      v_paid := v_paid + v_row.amount;
    end if;
    v_entries := v_entries || jsonb_build_array(jsonb_build_object(
      'id', v_row.id,
      'kind', v_row.kind,
      'business_date', v_row.business_date,
      'description', v_row.description,
      'amount', v_row.amount,
      'method', v_row.method,
      'reference', v_row.reference,
      'place', v_row.place,
      'items', v_row.items,
      'running_balance', v_balance
    ));
  end loop;

  return jsonb_build_object(
    'shop', to_jsonb(v_shop),
    'opening_balance', v_shop.opening_balance,
    'delivered', v_delivered,
    'paid', v_paid,
    'balance', v_balance,
    'balance_owed', greatest(v_balance, 0),
    'advance', greatest(-v_balance, 0),
    'entries', v_entries
  );
end;
$$;

create or replace function public.outdoor_report(
  p_from date default null,
  p_to date default null,
  p_shop_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_from date := coalesce(p_from, (now() at time zone 'Africa/Addis_Ababa')::date);
  v_to date := coalesce(p_to, coalesce(p_from, (now() at time zone 'Africa/Addis_Ababa')::date));
  v_summary jsonb;
  v_by_shop jsonb;
  v_by_day jsonb;
  v_entries jsonb;
begin
  perform public.require_admin();
  if v_from > v_to then
    raise exception 'The start date must be before the end date.' using errcode = 'P0001';
  end if;
  if v_to - v_from > 731 then
    raise exception 'Choose a period of two years or less.' using errcode = 'P0001';
  end if;

  select jsonb_build_object(
    'opening_balance', coalesce(sum(ob), 0),
    'delivered', coalesce(sum(del), 0),
    'paid', coalesce(sum(pd), 0),
    'balance', coalesce(sum(ob + all_del - all_pd), 0),
    'balance_owed', coalesce(sum(greatest(ob + all_del - all_pd, 0)), 0),
    'advance', coalesce(sum(greatest(-(ob + all_del - all_pd), 0)), 0)
  ) into v_summary
  from (
    select
      s.opening_balance as ob,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date between v_from and v_to), 0) as del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date between v_from and v_to), 0) as pd,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date <= v_to), 0) as all_del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date <= v_to), 0) as all_pd
    from public.outdoor_shops s
    where s.deleted_at is null
      and (p_shop_id is null or s.id = p_shop_id)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', x.id,
    'name', x.name,
    'opening_balance', x.ob,
    'delivered', x.del,
    'paid', x.pd,
    'balance', x.ob + x.all_del - x.all_pd,
    'balance_owed', greatest(x.ob + x.all_del - x.all_pd, 0),
    'advance', greatest(-(x.ob + x.all_del - x.all_pd), 0)
  ) order by x.name), '[]'::jsonb)
  into v_by_shop
  from (
    select
      s.id, s.name, s.opening_balance as ob,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date between v_from and v_to), 0) as del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date between v_from and v_to), 0) as pd,
      coalesce((select sum(d.total) from public.outdoor_deliveries d
        where d.shop_id = s.id and d.deleted_at is null
          and d.business_date <= v_to), 0) as all_del,
      coalesce((select sum(p.amount) from public.outdoor_payments p
        where p.shop_id = s.id and p.deleted_at is null
          and p.business_date <= v_to), 0) as all_pd
    from public.outdoor_shops s
    where s.deleted_at is null
      and (p_shop_id is null or s.id = p_shop_id)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
    'date', d.day,
    'delivered', coalesce(del.total, 0),
    'paid', coalesce(pd.total, 0)
  ) order by d.day), '[]'::jsonb)
  into v_by_day
  from (
    select generate_series(v_from, v_to, interval '1 day')::date as day
  ) d
  left join (
    select business_date, sum(total) as total from public.outdoor_deliveries
    where deleted_at is null and business_date between v_from and v_to
      and (p_shop_id is null or shop_id = p_shop_id)
    group by business_date
  ) del on del.business_date = d.day
  left join (
    select business_date, sum(amount) as total from public.outdoor_payments
    where deleted_at is null and business_date between v_from and v_to
      and (p_shop_id is null or shop_id = p_shop_id)
    group by business_date
  ) pd on pd.business_date = d.day;

  select coalesce(jsonb_agg(e order by e.business_date, e.created_at), '[]'::jsonb)
  into v_entries
  from (
    select
      d.id, 'delivery'::text as kind, d.shop_id, s.name as shop_name,
      d.business_date, d.created_at, d.total as amount,
      coalesce((
        select string_agg(
          i.price_tag || ' ' || trim(to_char(i.quantity, 'FM999999990.999'))
          || ' x ' || trim(to_char(i.unit_price, 'FM999999990.00')), ', '
          order by i.sort_order, i.id
        )
        from public.outdoor_delivery_items i where i.delivery_id = d.id
      ), 'Delivery') as description,
      null::text as method, d.note as reference,
      d.place,
      coalesce((
        select jsonb_agg(jsonb_build_object(
          'category_name', i.category_name, 'product_id', i.product_id,
          'price_tag', i.price_tag, 'unit', i.unit, 'quantity', i.quantity,
          'unit_price', i.unit_price, 'line_total', i.line_total
        ) order by i.sort_order, i.id)
        from public.outdoor_delivery_items i where i.delivery_id = d.id
      ), '[]'::jsonb) as items
    from public.outdoor_deliveries d
    join public.outdoor_shops s on s.id = d.shop_id
    where d.deleted_at is null and s.deleted_at is null
      and d.business_date between v_from and v_to
      and (p_shop_id is null or d.shop_id = p_shop_id)
    union all
    select
      p.id, 'payment'::text, p.shop_id, s.name,
      p.business_date, p.created_at, p.amount,
      'Payment'::text, p.method, p.reference,
      null::text as place, '[]'::jsonb as items
    from public.outdoor_payments p
    join public.outdoor_shops s on s.id = p.shop_id
    where p.deleted_at is null and s.deleted_at is null
      and p.business_date between v_from and v_to
      and (p_shop_id is null or p.shop_id = p_shop_id)
  ) e;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'shop_id', p_shop_id,
    'summary', v_summary,
    'by_shop', v_by_shop,
    'by_day', v_by_day,
    'entries', v_entries
  );
end;
$$;


-- ---------------------------------------------------------------------------
-- admin_save_record: outdoor delivery keeps its place on edit
-- ---------------------------------------------------------------------------
create or replace function public.admin_save_record(p_entity text, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old jsonb;
  v_row jsonb;
  v_name text;
  v_reason text := nullif(trim(coalesce(p_payload ->> 'reason', '')), '');
  v_clean jsonb;
  v_total numeric(14, 2);
  v_item jsonb;
  v_amount numeric(14, 2);
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Record data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payload ->> 'id')::uuid;
  exception when others then
    raise exception 'Record id is not valid.' using errcode = 'P0001';
  end;
  if v_id is null then
    raise exception 'Record id is missing.' using errcode = 'P0001';
  end if;

  if p_entity = 'category' then
    select to_jsonb(c) into v_old from public.categories c where c.id = v_id and c.deleted_at is null for update;
    if v_old is null then raise exception 'This category was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 80 then raise exception 'Write the category name.' using errcode = 'P0001'; end if;
    update public.categories set
      name = v_name,
      sort_order = coalesce((p_payload ->> 'sort_order')::int, (v_old ->> 'sort_order')::int),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(c) into v_row from public.categories c where c.id = v_id;

  elsif p_entity = 'price_tag' then
    select to_jsonb(p) into v_old from public.products p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This price tag was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'price', '')::numeric, (v_old ->> 'price')::numeric), 2);
    exception when others then raise exception 'The price is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The price cannot be negative.' using errcode = 'P0001'; end if;
    update public.products set
      name = v_name,
      category_id = coalesce(nullif(p_payload ->> 'category_id', '')::uuid, (v_old ->> 'category_id')::uuid),
      price = v_amount,
      unit = coalesce(nullif(trim(coalesce(p_payload ->> 'unit', v_old ->> 'unit')), ''), 'piece'),
      low_stock_level = coalesce(nullif(p_payload ->> 'low_stock_level', '')::numeric, (v_old ->> 'low_stock_level')::numeric),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.products p where p.id = v_id;

  elsif p_entity = 'shop' then
    select to_jsonb(s) into v_old from public.shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    update public.shops set
      name = v_name,
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), '')
    where id = v_id;
    select to_jsonb(s) into v_row from public.shops s where s.id = v_id;

  elsif p_entity = 'cashier' then
    select to_jsonb(p) into v_old from public.profiles p
      where p.id = v_id and p.role = 'cashier' and p.deleted_at is null for update;
    if v_old is null then raise exception 'This cashier was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'full_name', v_old ->> 'full_name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the cashier name.' using errcode = 'P0001'; end if;
    update public.profiles set
      full_name = v_name,
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      can_discount = coalesce((p_payload ->> 'can_discount')::boolean, (v_old ->> 'can_discount')::boolean),
      can_reprint = coalesce((p_payload ->> 'can_reprint')::boolean, (v_old ->> 'can_reprint')::boolean),
      can_fill_stock = coalesce((p_payload ->> 'can_fill_stock')::boolean, (v_old ->> 'can_fill_stock')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.profiles p where p.id = v_id;

  elsif p_entity = 'money_entry' then
    select to_jsonb(m) into v_old from public.money_entries m
      where m.id = v_id and m.deleted_at is null for update;
    if v_old is null then raise exception 'This entry was not found.' using errcode = 'P0001'; end if;
    if v_old ->> 'status' <> 'active' then
      raise exception 'A voided entry cannot be edited.' using errcode = 'P0001';
    end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'reason', v_old ->> 'reason'));
    if v_name = '' or length(v_name) > 300 then raise exception 'Write a reason with 300 characters or less.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    if coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type') not in ('expense', 'income') then
      raise exception 'Choose expense or income.' using errcode = 'P0001';
    end if;
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set
      amount = v_amount,
      reason = v_name,
      paid_by = coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by'),
      entry_type = coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type'),
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date)
    where id = v_id;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = v_id;

  elsif p_entity = 'outdoor_shop' then
    select to_jsonb(s) into v_old from public.outdoor_shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This outdoor shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'opening_balance', '')::numeric, (v_old ->> 'opening_balance')::numeric), 2);
    exception when others then raise exception 'The opening balance is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The opening balance cannot be negative.' using errcode = 'P0001'; end if;
    update public.outdoor_shops set
      name = v_name,
      owner_contact = nullif(trim(coalesce(p_payload ->> 'owner_contact', v_old ->> 'owner_contact', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), ''),
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      opening_balance = v_amount,
      notes = nullif(trim(coalesce(p_payload ->> 'notes', v_old ->> 'notes', '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(s) into v_row from public.outdoor_shops s where s.id = v_id;

  elsif p_entity = 'outdoor_delivery' then
    select * into v_existing from public.outdoor_deliveries
      where id = v_id and deleted_at is null for update;
    if not found then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_existing) || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));
    v_clean := public.outdoor_clean_items(p_payload -> 'items');
    v_total := round((v_clean ->> 'total')::numeric, 2);
    begin
      v_date := coalesce(nullif(p_payload ->> 'business_date', '')::date, v_existing.business_date);
    exception when others then raise exception 'The delivery date is not valid.' using errcode = 'P0001'; end;
    delete from public.outdoor_delivery_items where delivery_id = v_id;
    for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
      insert into public.outdoor_delivery_items (
        delivery_id, category_name, product_id, price_tag, unit,
        quantity, unit_price, line_total, sort_order
      ) values (
        v_id, v_item ->> 'category_name', (v_item ->> 'product_id')::uuid,
        v_item ->> 'price_tag', v_item ->> 'unit',
        (v_item ->> 'quantity')::numeric(14, 3),
        (v_item ->> 'unit_price')::numeric(14, 2),
        (v_item ->> 'line_total')::numeric(14, 5),
        (v_item ->> 'sort_order')::int
      );
    end loop;
    if length(coalesce(p_payload ->> 'place', coalesce(v_existing.place, ''))) > 200 then
      raise exception 'The place is too long.' using errcode = 'P0001';
    end if;
    update public.outdoor_deliveries set
      business_date = v_date, total = v_total,
      note = nullif(trim(coalesce(p_payload ->> 'note', v_existing.note, '')), ''),
      place = nullif(trim(coalesce(p_payload ->> 'place', v_existing.place, '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(d) into v_row from public.outdoor_deliveries d where d.id = v_id;
    v_row := v_row || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));

  elsif p_entity = 'outdoor_payment' then
    select to_jsonb(p) into v_old from public.outdoor_payments p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This payment was not found.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'method', v_old ->> 'method') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    update public.outdoor_payments set
      amount = v_amount,
      method = coalesce(p_payload ->> 'method', v_old ->> 'method'),
      reference = nullif(trim(coalesce(p_payload ->> 'reference', v_old ->> 'reference', '')), ''),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date),
      updated_at = now()
    where id = v_id;
    select to_jsonb(p) into v_row from public.outdoor_payments p where p.id = v_id;

  else
    raise exception 'This record type cannot be edited here.' using errcode = 'P0001';
  end if;

  perform public.write_history(p_entity, v_id, 'edit', v_old, v_row,
    coalesce(v_reason, 'Edited by admin'));
  perform public.log_audit(p_entity || '.edited', p_entity, v_id::text, '{}'::jsonb);
  return v_row;
end;
$$;


-- ---------------------------------------------------------------------------
-- Delete forever: remove a soft-deleted record and its History rows
-- ---------------------------------------------------------------------------
create or replace function public.admin_purge_record(p_history_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_hist public.record_history%rowtype;
  v_entity text;
  v_id uuid;
  v_deleted boolean := false;
begin
  select * into v_hist from public.record_history where id = p_history_id;
  if not found then
    raise exception 'This history row was not found.' using errcode = 'P0001';
  end if;
  if v_hist.action <> 'delete' then
    raise exception 'Only a deleted record can be deleted forever.' using errcode = 'P0001';
  end if;
  v_entity := v_hist.entity_type;
  v_id := v_hist.entity_id;

  if v_entity = 'outdoor_shop' then
    if not exists (select 1 from public.outdoor_shops where id = v_id and deleted_at is not null) then
      raise exception 'This outdoor shop is not deleted.' using errcode = 'P0001';
    end if;
    delete from public.outdoor_deliveries where shop_id = v_id;
    delete from public.outdoor_payments where shop_id = v_id;
    delete from public.outdoor_shops where id = v_id;
    v_deleted := true;

  elsif v_entity = 'outdoor_delivery' then
    if not exists (select 1 from public.outdoor_deliveries where id = v_id and deleted_at is not null) then
      raise exception 'This delivery is not deleted.' using errcode = 'P0001';
    end if;
    delete from public.outdoor_deliveries where id = v_id;
    v_deleted := true;

  elsif v_entity = 'outdoor_payment' then
    if not exists (select 1 from public.outdoor_payments where id = v_id and deleted_at is not null) then
      raise exception 'This payment is not deleted.' using errcode = 'P0001';
    end if;
    delete from public.outdoor_payments where id = v_id;
    v_deleted := true;

  elsif v_entity = 'money_entry' then
    if not exists (select 1 from public.money_entries where id = v_id and deleted_at is not null) then
      raise exception 'This entry is not deleted.' using errcode = 'P0001';
    end if;
    perform set_config('alfiya.money_void', 'on', true);
    delete from public.money_entries where id = v_id;
    perform set_config('alfiya.money_void', '', true);
    v_deleted := true;

  elsif v_entity = 'stock_entry' then
    if not exists (select 1 from public.stock_entries where id = v_id and deleted_at is not null) then
      raise exception 'This stock entry is not deleted.' using errcode = 'P0001';
    end if;
    begin
      delete from public.stock_entries where id = v_id;
      v_deleted := true;
    exception when foreign_key_violation then
      v_deleted := false;
    end;

  elsif v_entity = 'stock_delivery' then
    if not exists (select 1 from public.stock_deliveries where id = v_id and deleted_at is not null) then
      raise exception 'This delivery is not deleted.' using errcode = 'P0001';
    end if;
    delete from public.stock_delivery_items where delivery_id = v_id;
    delete from public.stock_deliveries where id = v_id;
    v_deleted := true;

  elsif v_entity = 'category' then
    if not exists (select 1 from public.categories where id = v_id and deleted_at is not null) then
      raise exception 'This category is not deleted.' using errcode = 'P0001';
    end if;
    begin
      delete from public.categories where id = v_id;
      v_deleted := true;
    exception when foreign_key_violation then
      v_deleted := false;
    end;

  elsif v_entity = 'price_tag' then
    if not exists (select 1 from public.products where id = v_id and deleted_at is not null) then
      raise exception 'This price tag is not deleted.' using errcode = 'P0001';
    end if;
    begin
      delete from public.shop_stock where product_id = v_id;
      delete from public.products where id = v_id;
      v_deleted := true;
    exception when foreign_key_violation then
      v_deleted := false;
    end;

  elsif v_entity = 'shop' then
    if not exists (select 1 from public.shops where id = v_id and deleted_at is not null) then
      raise exception 'This shop is not deleted.' using errcode = 'P0001';
    end if;
    begin
      delete from public.shops where id = v_id;
      v_deleted := true;
    exception when foreign_key_violation then
      v_deleted := false;
    end;

  elsif v_entity = 'cashier' then
    if not exists (select 1 from public.profiles where id = v_id and deleted_at is not null) then
      raise exception 'This cashier is not deleted.' using errcode = 'P0001';
    end if;
    begin
      delete from public.profiles where id = v_id;
      begin
        delete from auth.users where id = v_id;
      exception when others then
        null;
      end;
      v_deleted := true;
    exception when foreign_key_violation then
      v_deleted := false;
    end;

  elsif v_entity = 'sale' then
    if not exists (select 1 from public.sales where id = v_id and deleted_at is not null) then
      raise exception 'This receipt is not deleted.' using errcode = 'P0001';
    end if;
    -- Old receipts and the stock ledger keep the sale row as a hidden archive.
    v_deleted := false;

  else
    raise exception 'This record type cannot be deleted forever.' using errcode = 'P0001';
  end if;

  delete from public.record_history
    where entity_type = v_entity and entity_id = v_id;

  perform public.log_audit(
    v_entity || '.purged', v_entity, v_id::text,
    jsonb_build_object('hard_deleted', v_deleted)
  );
  return jsonb_build_object(
    'entity_type', v_entity, 'entity_id', v_id,
    'permanently_removed', v_deleted
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Transfer receipt photo delete for admin
-- ---------------------------------------------------------------------------
alter table public.sales drop constraint if exists sales_payment_reference_check;

create or replace function public.admin_delete_sale_payment_photo(p_sale_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sale public.sales%rowtype;
begin
  perform public.require_admin();
  select * into v_sale from public.sales where id = p_sale_id for update;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  update public.sales set
    payment_photo_path = null,
    receipt_snapshot = case
      when receipt_snapshot is null then null
      else jsonb_set(receipt_snapshot, '{payment_photo_path}', 'null'::jsonb, true)
    end
  where id = p_sale_id
  returning * into v_sale;

  perform public.log_audit(
    'sale.payment_photo_deleted', 'sale', p_sale_id::text, '{}'::jsonb
  );
  return to_jsonb(v_sale);
end;
$$;

drop policy if exists "Admins delete payment proof" on storage.objects;
create policy "Admins delete payment proof"
  on storage.objects for delete to authenticated
  using (bucket_id = 'payment-proofs' and public.is_admin());

revoke all on function public.admin_purge_record(bigint) from public, anon;
revoke all on function public.admin_delete_sale_payment_photo(uuid) from public, anon;
grant execute on function public.admin_purge_record(bigint) to authenticated, service_role;
grant execute on function public.admin_delete_sale_payment_photo(uuid) to authenticated, service_role;
