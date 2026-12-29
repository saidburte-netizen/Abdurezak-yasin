-- ============================================================
-- FILE: supabase/migrations/20261229000012_reports_dashboard_settings.sql
-- ============================================================
-- Reports, dashboard and settings (Phase 3).
--
--   day_report(shop, date, cashier)    cash, bank, Telebirr, receipts, items
--                                      sold, received, remaining, counted
--                                      cash and difference for one day.
--   save_day_report(...)               saves counted cash in daily_closings.
--   admin_report(from, to, shop, cashier)
--                                      overall, per shop, per cashier, per day
--                                      and per price tag totals for a period.
--   dashboard_snapshot(shop)           live totals for the admin dashboard.
--
-- All reports read completed sales only, except the void counters.
-- Business dates follow Africa/Addis_Ababa (UTC+3, no daylight saving).

-- ---------------------------------------------------------------------------
-- day_report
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
    'items_sold', v_items_sold,
    'items', v_items,
    'counted_cash', v_counted,
    'difference', v_difference,
    'closed_at', v_closing.created_at,
    'note', v_closing.note
  );
end;
$$;
