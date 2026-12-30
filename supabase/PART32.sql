-- ---------------------------------------------------------------------------
-- PART 32: record_delivery and adjust_stock now save editable stock records
-- New migration only. Run after PART31. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- record_delivery: also saves the delivery as an editable record.
-- ---------------------------------------------------------------------------
drop function if exists public.record_delivery(uuid, jsonb, text);

create or replace function public.record_delivery(
  p_shop_id uuid,
  p_items jsonb,
  p_note text default null,
  p_delivery_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_qty numeric(14, 3);
  v_ids uuid[] := '{}';
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_count integer := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_delivery_id uuid := coalesce(p_delivery_id, gen_random_uuid());
  v_date date := (now() at time zone 'Africa/Addis_Ababa')::date;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  select * into v_profile from public.profiles where id = v_uid;
  if v_profile.deleted_at is not null then
    raise exception 'Your account is not active. Sign in again.' using errcode = '42501';
  end if;

  if exists (select 1 from public.stock_deliveries where id = v_delivery_id) then
    return jsonb_build_object(
      'shop_id', p_shop_id, 'delivery_id', v_delivery_id,
      'already_exists', true, 'recorded_at', now()
    );
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and is_active and deleted_at is null) then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' then
    if v_profile.shop_id is distinct from p_shop_id then
      raise exception 'You can add stock only for your own shop.' using errcode = '42501';
    end if;
    if not v_profile.can_fill_stock then
      raise exception 'You do not have permission to fill stock.' using errcode = '42501';
    end if;
  end if;

  if v_note is not null and length(v_note) > 300 then
    raise exception 'The note must be 300 characters or less.' using errcode = 'P0001';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one price tag.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_items) loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some stock lines are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    if not exists (
      select 1 from public.products where id = v_product_id and is_active and deleted_at is null
    ) then
      raise exception 'A price tag in this delivery is not active.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
  end loop;

  insert into public.shop_stock (shop_id, product_id, quantity)
  select p_shop_id, x, 0 from unnest(v_ids) as x
  on conflict (shop_id, product_id) do nothing;

  perform 1 from public.shop_stock
    where shop_id = p_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  insert into public.stock_deliveries (id, shop_id, business_date, note, created_by)
  values (v_delivery_id, p_shop_id, v_date, v_note, v_uid);

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    select p.* into v_product from public.products p where p.id = v_product_id;

    select quantity into v_before from public.shop_stock
      where shop_id = p_shop_id and product_id = v_product_id
      for update;
    v_after := v_before + v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = p_shop_id and product_id = v_product_id;

    insert into public.stock_delivery_items (
      delivery_id, product_id, product_name, unit, quantity
    ) values (
      v_delivery_id, v_product_id, v_product.name, v_product.unit, v_qty
    );

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      p_shop_id, v_product_id, 'delivery', v_qty,
      v_before, v_after, 'delivery', v_delivery_id,
      v_note, v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform public.log_audit(
    'stock.delivery', 'shop', p_shop_id::text,
    jsonb_build_object('items', p_items, 'note', v_note, 'lines', v_count,
      'delivery_id', v_delivery_id)
  );

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'delivery_id', v_delivery_id,
    'lines', v_count,
    'recorded_at', now(),
    'already_exists', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- adjust_stock: also saves the manual stock entry as an editable record.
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
  v_entry_id uuid := gen_random_uuid();
  v_date date := (now() at time zone 'Africa/Addis_Ababa')::date;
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

  if not exists (select 1 from public.shops where id = p_shop_id and deleted_at is null) then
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
    v_before, v_after, 'manual', v_entry_id,
    v_note, v_uid
  )
  returning * into v_movement;

  insert into public.stock_entries (
    id, shop_id, product_id, movement_type, quantity_change, note,
    business_date, created_by
  ) values (
    v_entry_id, p_shop_id, p_product_id, v_type, v_change, v_note,
    v_date, v_uid
  );

  perform public.log_audit(
    'stock.' || p_movement_type, 'product', p_product_id::text,
    jsonb_build_object(
      'shop_id', p_shop_id, 'change', v_change,
      'before', v_before, 'after', v_after, 'note', v_note,
      'entry_id', v_entry_id
    )
  );

  return to_jsonb(v_movement) || jsonb_build_object('entry_id', v_entry_id);
end;
$$;
