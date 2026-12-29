-- ---------------------------------------------------------------------------
-- save_day_report: record the counted cash for the day.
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

  -- Expected cash is the cash from completed sales for this shop, day and
  -- cashier (or the whole shop when an admin saves without a cashier).
  select coalesce(sum(total), 0) into v_expected
  from public.sales
  where shop_id = p_shop_id
    and business_date = v_date
    and status = 'completed'
    and payment_method = 'cash'
    and (v_scope is null or cashier_id = v_scope);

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
