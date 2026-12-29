-- Admin correction of stock: return, damage (reduce by quantity) or a signed
-- adjustment (increase or decrease).
create or replace function public.adjust_stock(
  p_shop_id uuid,
  p_product_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_type public.movement_type;
  v_change numeric(14, 3);
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_movement public.stock_movements%rowtype;
begin
  if not public.is_admin() then
    raise exception 'Only an admin can change stock by hand.' using errcode = '42501';
  end if;

  if p_movement_type not in ('return', 'damage', 'adjustment') then
    raise exception 'Use return, damage or adjustment.' using errcode = 'P0001';
  end if;
  v_type := p_movement_type::public.movement_type;

  if p_quantity is null then
    raise exception 'Enter a quantity.' using errcode = 'P0001';
  end if;

  if v_type = 'adjustment' then
    if p_quantity = 0 then
      raise exception 'The adjustment cannot be zero.' using errcode = 'P0001';
    end if;
    if v_note is null or length(v_note) < 3 then
      raise exception 'Write a note for the adjustment.' using errcode = 'P0001';
    end if;
    v_change := round(p_quantity, 3);
  else
    if p_quantity <= 0 then
      raise exception 'The quantity must be more than zero.' using errcode = 'P0001';
    end if;
    v_change := -round(p_quantity, 3);
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.products where id = p_product_id) then
    raise exception 'This product was not found.' using errcode = 'P0001';
  end if;

  insert into public.shop_stock (shop_id, product_id, quantity)
  values (p_shop_id, p_product_id, 0)
  on conflict (shop_id, product_id) do nothing;

  select quantity into v_before from public.shop_stock
    where shop_id = p_shop_id and product_id = p_product_id
    for update;
  v_after := v_before + v_change;
  if v_after < 0 then
    raise exception 'This change would make the stock negative. Only % is left.', trim(to_char(v_before, 'FM999999990.999')) using errcode = 'P0001';
  end if;

  update public.shop_stock
    set quantity = v_after, updated_at = now()
    where shop_id = p_shop_id and product_id = p_product_id;

  insert into public.stock_movements (
    shop_id, product_id, movement_type, quantity_change,
    quantity_before, quantity_after, reference_type, reference_id,
    note, created_by
  ) values (
    p_shop_id, p_product_id, v_type, v_change,
    v_before, v_after, 'manual', null,
    v_note, v_uid
  )
  returning * into v_movement;

  perform public.log_audit(
    'stock.' || p_movement_type,
    'product',
    p_product_id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'change', v_change,
      'before', v_before, 'after', v_after, 'note', v_note
    )
  );

  return to_jsonb(v_movement);
end;
$$;

-- Daily stock picture per product for one shop.
create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
  unit text,
  price numeric,
  carried_over numeric,
  delivered numeric,
  sold numeric,
  voided numeric,
  returned numeric,
  damaged numeric,
  adjusted numeric,
  remaining numeric
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_date date := coalesce(p_date, (now() at time zone 'Africa/Addis_Ababa')::date);
begin
  if not (public.is_admin() or p_shop_id = public.current_shop_id()) then
    raise exception 'You can see stock only for your own shop.' using errcode = '42501';
  end if;

  return query
  with mv as (
    select
      m.product_id,
      m.movement_type,
      m.quantity_change,
      (m.created_at at time zone 'Africa/Addis_Ababa')::date as bdate
    from public.stock_movements m
    where m.shop_id = p_shop_id
  ),
  scope as (
    select distinct mv.product_id from mv where mv.bdate <= v_date
    union
    select ss.product_id from public.shop_stock ss
      where ss.shop_id = p_shop_id
        and v_date = (now() at time zone 'Africa/Addis_Ababa')::date
  ),
  agg as (
    select
      s.product_id,
      coalesce(sum(case when mv.bdate < v_date then mv.quantity_change end), 0) as carried_over,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'delivery' then mv.quantity_change end), 0) as delivered,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'sale' then mv.quantity_change end), 0) as sold,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'void' then mv.quantity_change end), 0) as voided,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'return' then mv.quantity_change end), 0) as returned,
      coalesce(-sum(case when mv.bdate = v_date and mv.movement_type = 'damage' then mv.quantity_change end), 0) as damaged,
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'adjustment' then mv.quantity_change end), 0) as adjusted
    from scope s
    left join mv on mv.product_id = s.product_id
    group by s.product_id
  )
  select
    s.product_id,
    p.name,
    p.category_id,
    p.unit,
    p.price,
    a.carried_over,
    a.delivered,
    a.sold,
    a.voided,
    a.returned,
    a.damaged,
    a.adjusted,
    a.carried_over + a.delivered - a.sold + a.voided
      - a.returned - a.damaged + a.adjusted as remaining
  from scope s
  join public.products p on p.id = s.product_id
  join agg a on a.product_id = s.product_id
  order by p.name;
end;
$$;
