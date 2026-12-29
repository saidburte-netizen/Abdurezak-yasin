-- ---------------------------------------------------------------------------
-- adjust_stock (same rules, "price tag" wording)
-- ---------------------------------------------------------------------------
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
    raise exception 'This price tag was not found.' using errcode = 'P0001';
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
