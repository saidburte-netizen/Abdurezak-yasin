-- ---------------------------------------------------------------------------
-- admin_report: overall, per shop, per cashier, per day and per price tag.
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
    'transfer_total', d.bank_total + d.telebirr_total
  ) order by d.business_date), '[]'::jsonb)
  into v_by_day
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
    'by_price_tag', v_by_price_tag
  );
end;
$$;
