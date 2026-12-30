-- ---------------------------------------------------------------------------
-- PART 31: Outdoor shops: overview, statement and report
-- New migration only. Run after PART30. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- Outdoor reads: list with balances, statement, period report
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
  perform public.require_admin();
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
        d.total as amount, null::text as method, d.note as reference
      from public.outdoor_deliveries d
      where d.shop_id = p_shop_id and d.deleted_at is null
      union all
      select
        p.id, 'payment'::text, p.business_date, p.created_at,
        'Payment'::text as description,
        p.amount, p.method, p.reference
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
        select string_agg(i.price_tag || ' x ' || trim(to_char(i.quantity, 'FM999999990.999')), ', ')
        from public.outdoor_delivery_items i where i.delivery_id = d.id
      ), 'Delivery') as description,
      null::text as method, d.note as reference
    from public.outdoor_deliveries d
    join public.outdoor_shops s on s.id = d.shop_id
    where d.deleted_at is null and s.deleted_at is null
      and d.business_date between v_from and v_to
      and (p_shop_id is null or d.shop_id = p_shop_id)
    union all
    select
      p.id, 'payment'::text, p.shop_id, s.name,
      p.business_date, p.created_at, p.amount,
      'Payment'::text, p.method, p.reference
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
