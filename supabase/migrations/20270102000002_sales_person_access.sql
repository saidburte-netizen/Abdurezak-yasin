-- Sales person access, outdoor records with who added them, and admin view of
-- what each sales person did.
--
-- 1. A sales person is an active account with role 'sales_person'.
-- 2. A sales person can read the outdoor shops, deliveries, payments, outdoor
--    report, active categories / price tags and branch receipts (read only).
-- 3. A sales person can add outdoor deliveries and payments. Only an admin
--    can add or edit an outdoor shop, edit or delete an outdoor record, or
--    edit the paid amount.
-- 4. Every outdoor statement / report entry shows who added it.
-- 5. The admin gets sales_person_activity(): deliveries, payments, logins and
--    other actions of one sales person, with totals and line details.
-- 6. Admin delete of a sales person saves a History row so it can be restored
--    or deleted forever like a cashier.

-- ---------------------------------------------------------------------------
-- Role helpers
-- ---------------------------------------------------------------------------
create or replace function public.is_sales_person()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid()
      and role = 'sales_person'
      and is_active
      and deleted_at is null
  );
$$;

-- Admin or active sales person. Used by the outdoor reads and writes.
create or replace function public.require_outdoor_access()
returns uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Sign in again.' using errcode = '42501';
  end if;
  if not (public.is_admin() or public.is_sales_person()) then
    raise exception 'Only an admin or a sales person can do this.'
      using errcode = '42501';
  end if;
  return v_uid;
end;
$$;

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
drop policy if exists outdoor_shops_select on public.outdoor_shops;
create policy outdoor_shops_select on public.outdoor_shops
  for select to authenticated
  using (public.is_admin() or public.is_sales_person());

drop policy if exists outdoor_deliveries_select on public.outdoor_deliveries;
create policy outdoor_deliveries_select on public.outdoor_deliveries
  for select to authenticated
  using (public.is_admin() or public.is_sales_person());

drop policy if exists outdoor_delivery_items_select on public.outdoor_delivery_items;
create policy outdoor_delivery_items_select on public.outdoor_delivery_items
  for select to authenticated
  using (public.is_admin() or public.is_sales_person());

drop policy if exists outdoor_payments_select on public.outdoor_payments;
create policy outdoor_payments_select on public.outdoor_payments
  for select to authenticated
  using (public.is_admin() or public.is_sales_person());

drop policy if exists categories_select on public.categories;
create policy categories_select on public.categories
  for select to authenticated
  using (
    public.is_admin()
    or (
      is_active
      and deleted_at is null
      and public.current_shop_id() is not null
    )
    or (
      is_active
      and deleted_at is null
      and public.is_sales_person()
    )
  );

drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (
      is_active
      and deleted_at is null
      and public.current_shop_id() is not null
      and exists (
        select 1 from public.categories c
        where c.id = products.category_id and c.deleted_at is null
      )
    )
    or (
      is_active
      and deleted_at is null
      and public.is_sales_person()
      and exists (
        select 1 from public.categories c
        where c.id = products.category_id and c.deleted_at is null
      )
    )
  );

drop policy if exists sales_select on public.sales;
create policy sales_select on public.sales
  for select to authenticated
  using (
    public.is_admin()
    or (
      cashier_id = auth.uid()
      and shop_id = public.current_shop_id()
      and deleted_at is null
    )
    or (public.is_sales_person() and deleted_at is null)
  );

drop policy if exists sale_items_select on public.sale_items;
create policy sale_items_select on public.sale_items
  for select to authenticated
  using (
    public.is_admin()
    or public.is_sales_person()
    or exists (
      select 1 from public.sales s
      where s.id = sale_items.sale_id
        and s.cashier_id = auth.uid()
        and s.shop_id = public.current_shop_id()
        and s.deleted_at is null
    )
  );

-- ---------------------------------------------------------------------------
-- Outdoor writes: sales person can add deliveries and payments
-- ---------------------------------------------------------------------------
create or replace function public.save_outdoor_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_outdoor_access();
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
    jsonb_build_object(
      'shop_id', v_shop_id, 'total', v_total, 'business_date', v_date,
      'place', v_row.place
    )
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

create or replace function public.save_outdoor_payment(p_payment jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_outdoor_access();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_payments%rowtype;
  v_date date;
  v_amount numeric(14, 2);
  v_method text;
  v_ref text;
  v_row public.outdoor_payments%rowtype;
begin
  if p_payment is null or jsonb_typeof(p_payment) <> 'object' then
    raise exception 'Payment data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payment ->> 'id')::uuid;
    v_shop_id := (p_payment ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Payment id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Payment id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_payments where id = v_id;
  if found then
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_payment ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
    v_amount := round((p_payment ->> 'amount')::numeric, 2);
  exception when others then
    raise exception 'The payment date or amount is not valid.' using errcode = 'P0001';
  end;
  if v_amount is null or v_amount <= 0 then
    raise exception 'The amount must be more than zero.' using errcode = 'P0001';
  end if;
  v_method := trim(coalesce(p_payment ->> 'method', ''));
  if v_method not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;
  v_ref := nullif(trim(coalesce(p_payment ->> 'reference', '')), '');
  if v_ref is not null and length(v_ref) > 200 then
    raise exception 'The reference or note is too long.' using errcode = 'P0001';
  end if;

  insert into public.outdoor_payments (
    id, shop_id, business_date, amount, method, reference, created_by
  ) values (
    v_id, v_shop_id, v_date, v_amount, v_method, v_ref, v_uid
  ) returning * into v_row;

  perform public.log_audit(
    'outdoor.payment_created', 'outdoor_payment', v_row.id::text,
    jsonb_build_object(
      'shop_id', v_shop_id, 'amount', v_amount, 'method', v_method
    )
  );
  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- Outdoor reads: admin or sales person
-- ---------------------------------------------------------------------------
create or replace function public.outdoor_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_out jsonb;
begin
  perform public.require_outdoor_access();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', s.id,
    'name', s.name,
    'owner_contact', s.owner_contact,
    'phone', s.phone,
    'address', s.address,
    'opening_balance', s.opening_balance,
    'notes', s.notes,
    'delivered', coalesce(d.delivered, 0),
    'paid', coalesce(p.paid, 0),
    'balance', s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0),
    'balance_owed', greatest(s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0), 0),
    'advance', greatest(-(s.opening_balance + coalesce(d.delivered, 0) - coalesce(p.paid, 0)), 0),
    'created_at', s.created_at
  ) order by s.name), '[]'::jsonb)
  into v_out
  from public.outdoor_shops s
  left join (
    select shop_id, sum(total) as delivered from public.outdoor_deliveries
    where deleted_at is null group by shop_id
  ) d on d.shop_id = s.id
  left join (
    select shop_id, sum(amount) as paid from public.outdoor_payments
    where deleted_at is null group by shop_id
  ) p on p.shop_id = s.id
  where s.deleted_at is null;
  return v_out;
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
  perform public.require_outdoor_access();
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
        d.created_by,
        (select p.full_name from public.profiles p where p.id = d.created_by)
          as created_by_name,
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
        null::text as place,
        p.created_by,
        (select pr.full_name from public.profiles pr where pr.id = p.created_by)
          as created_by_name,
        '[]'::jsonb as items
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
      'created_by', v_row.created_by,
      'created_by_name', v_row.created_by_name,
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
  perform public.require_outdoor_access();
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
      d.created_by,
      (select p.full_name from public.profiles p where p.id = d.created_by)
        as created_by_name,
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
      null::text as place,
      p.created_by,
      (select pr.full_name from public.profiles pr where pr.id = p.created_by)
        as created_by_name,
      '[]'::jsonb as items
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
-- Admin: what one sales person did
-- ---------------------------------------------------------------------------
create or replace function public.sales_person_activity(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_profile public.profiles%rowtype;
  v_deliveries jsonb;
  v_payments jsonb;
  v_logins jsonb;
  v_actions jsonb;
  v_delivered numeric(14, 2) := 0;
  v_paid numeric(14, 2) := 0;
  v_delivery_count integer := 0;
  v_payment_count integer := 0;
begin
  perform public.require_admin();
  select * into v_profile from public.profiles
    where id = p_user_id and role = 'sales_person';
  if not found then
    raise exception 'This sales person was not found.' using errcode = 'P0001';
  end if;

  select coalesce(sum(total), 0), count(*)
    into v_delivered, v_delivery_count
    from public.outdoor_deliveries
    where created_by = p_user_id and deleted_at is null;
  select coalesce(sum(amount), 0), count(*)
    into v_paid, v_payment_count
    from public.outdoor_payments
    where created_by = p_user_id and deleted_at is null;

  select coalesce(jsonb_agg(x.obj order by x.created_at desc), '[]'::jsonb)
    into v_deliveries
  from (
    select d.created_at,
      jsonb_build_object(
        'id', d.id,
        'shop_id', d.shop_id,
        'shop_name', s.name,
        'business_date', d.business_date,
        'total', d.total,
        'place', d.place,
        'note', d.note,
        'created_at', d.created_at,
        'deleted_at', d.deleted_at,
        'items', coalesce((
          select jsonb_agg(jsonb_build_object(
            'category_name', i.category_name, 'product_id', i.product_id,
            'price_tag', i.price_tag, 'unit', i.unit, 'quantity', i.quantity,
            'unit_price', i.unit_price, 'line_total', i.line_total
          ) order by i.sort_order, i.id)
          from public.outdoor_delivery_items i where i.delivery_id = d.id
        ), '[]'::jsonb)
      ) as obj
    from public.outdoor_deliveries d
    join public.outdoor_shops s on s.id = d.shop_id
    where d.created_by = p_user_id
    order by d.created_at desc
    limit 100
  ) x;

  select coalesce(jsonb_agg(x.obj order by x.created_at desc), '[]'::jsonb)
    into v_payments
  from (
    select p.created_at,
      jsonb_build_object(
        'id', p.id,
        'shop_id', p.shop_id,
        'shop_name', s.name,
        'business_date', p.business_date,
        'amount', p.amount,
        'method', p.method,
        'reference', p.reference,
        'created_at', p.created_at,
        'deleted_at', p.deleted_at
      ) as obj
    from public.outdoor_payments p
    join public.outdoor_shops s on s.id = p.shop_id
    where p.created_by = p_user_id
    order by p.created_at desc
    limit 100
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
    'at', a.created_at, 'action', a.action, 'details', a.details
  ) order by a.created_at desc), '[]'::jsonb)
    into v_logins
  from (
    select * from public.audit_log
    where actor_id = p_user_id and action = 'login'
    order by created_at desc
    limit 50
  ) a;

  select coalesce(jsonb_agg(jsonb_build_object(
    'at', a.created_at, 'action', a.action,
    'entity_type', a.entity_type, 'entity_id', a.entity_id,
    'details', a.details
  ) order by a.created_at desc), '[]'::jsonb)
    into v_actions
  from (
    select * from public.audit_log
    where actor_id = p_user_id and action <> 'login'
    order by created_at desc
    limit 100
  ) a;

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'summary', jsonb_build_object(
      'delivered', v_delivered,
      'paid', v_paid,
      'delivery_count', v_delivery_count,
      'payment_count', v_payment_count,
      'logins_count', (
        select count(*) from public.audit_log
        where actor_id = p_user_id and action = 'login'
      )
    ),
    'deliveries', v_deliveries,
    'payments', v_payments,
    'logins', v_logins,
    'actions', v_actions
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Admin delete of a sales person with History (restore / delete forever use
-- the existing cashier History rows).
-- ---------------------------------------------------------------------------
create or replace function public.admin_delete_sales_person(
  p_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_reason text := trim(coalesce(p_reason, ''));
  v_old jsonb;
  v_row jsonb;
begin
  if p_id is null then
    raise exception 'The record is missing.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then
    raise exception 'Write a delete reason with 3 to 300 characters.'
      using errcode = 'P0001';
  end if;
  if p_id = v_uid then
    raise exception 'You cannot delete your own account.' using errcode = '42501';
  end if;
  select to_jsonb(p) into v_old from public.profiles p
    where p.id = p_id and p.role = 'sales_person' and p.deleted_at is null
    for update;
  if v_old is null then
    raise exception 'This sales person was not found.' using errcode = 'P0001';
  end if;
  update public.profiles set
    deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason,
    is_active = false
    where id = p_id
    returning to_jsonb(profiles.*) into v_row;
  begin
    update auth.users set banned_until = now() + interval '100 years'
      where id = p_id;
  exception when others then
    null;
  end;

  perform public.write_history('cashier', p_id, 'delete', v_old, v_row, v_reason);
  perform public.log_audit(
    'sales_person.deleted', 'profile', p_id::text,
    jsonb_build_object('reason', v_reason)
  );
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------
revoke all on function public.is_sales_person() from public, anon;
revoke all on function public.require_outdoor_access() from public, anon;
revoke all on function public.save_outdoor_delivery(jsonb) from public, anon;
revoke all on function public.save_outdoor_payment(jsonb) from public, anon;
revoke all on function public.outdoor_overview() from public, anon;
revoke all on function public.outdoor_statement(uuid) from public, anon;
revoke all on function public.outdoor_report(date, date, uuid) from public, anon;
revoke all on function public.sales_person_activity(uuid) from public, anon;
revoke all on function public.admin_delete_sales_person(uuid, text) from public, anon;

grant execute on function public.is_sales_person() to authenticated, service_role;
grant execute on function public.require_outdoor_access() to authenticated, service_role;
grant execute on function public.save_outdoor_delivery(jsonb) to authenticated, service_role;
grant execute on function public.save_outdoor_payment(jsonb) to authenticated, service_role;
grant execute on function public.outdoor_overview() to authenticated, service_role;
grant execute on function public.outdoor_statement(uuid) to authenticated, service_role;
grant execute on function public.outdoor_report(date, date, uuid) to authenticated, service_role;
grant execute on function public.sales_person_activity(uuid) to authenticated, service_role;
grant execute on function public.admin_delete_sales_person(uuid, text) to authenticated, service_role;
