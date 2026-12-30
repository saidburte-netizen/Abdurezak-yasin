-- ---------------------------------------------------------------------------
-- PART 39: dashboard_snapshot with soft delete filters and final grants
-- New migration only. Run after PART38. Safe to run again.
-- ---------------------------------------------------------------------------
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
        and s.status = 'completed' and s.deleted_at is null
        and (p_shop_id is null or s.shop_id = p_shop_id)
    ), 0)
  )
  into v_today_json
  from public.sales
  where business_date = v_today
    and status = 'completed' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id);

  select coalesce(sum(total), 0) into v_month_total
  from public.sales
  where business_date between v_month_start and v_today
    and status = 'completed' and deleted_at is null
    and (p_shop_id is null or shop_id = p_shop_id);

  select
    coalesce(sum(case when entry_type = 'income' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' then amount end), 0),
    coalesce(sum(case when entry_type = 'income' and paid_by = 'cash' then amount end), 0),
    coalesce(sum(case when entry_type = 'expense' and paid_by = 'cash' then amount end), 0)
  into v_income, v_expense, v_cash_income, v_cash_expense
  from public.money_entries
  where business_date = v_today
    and status = 'active' and deleted_at is null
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
      and e.deleted_at is null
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
  where p.is_active and p.deleted_at is null
    and (p_shop_id is null or ss.shop_id = p_shop_id);

  select count(*) into v_low_count
  from public.shop_stock ss
  join public.products p on p.id = ss.product_id
  join public.shops sh on sh.id = ss.shop_id
  where p.is_active and p.deleted_at is null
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
    where p.is_active and p.deleted_at is null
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
      and s.status = 'completed' and s.deleted_at is null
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
      and s.status = 'completed' and s.deleted_at is null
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
