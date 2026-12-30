-- ---------------------------------------------------------------------------
-- PART 34: admin_edit_stock_delivery and admin_edit_stock_entry
-- New migration only. Run after PART33. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- admin_edit_stock_delivery
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_stock_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.stock_deliveries%rowtype;
  v_date date;
  v_note text;
  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(14, 3);
  v_product public.products%rowtype;
  v_ids uuid[] := '{}';
  v_old_qty jsonb := '{}'::jsonb;
  v_new_qty jsonb := '{}'::jsonb;
  v_key text;
  v_delta numeric(14, 3);
  v_row public.stock_deliveries%rowtype;
  v_old_items jsonb;
begin
  if p_delivery is null or jsonb_typeof(p_delivery) <> 'object' then
    raise exception 'Delivery data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_delivery ->> 'id')::uuid;
  exception when others then
    raise exception 'Delivery id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.stock_deliveries
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This delivery was not found.' using errcode = 'P0001';
  end if;

  v_old_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', i.product_id, 'product_name', i.product_name,
      'quantity', i.quantity
    )) from public.stock_delivery_items i where i.delivery_id = v_id
  ), '[]'::jsonb);
  for v_item in select * from jsonb_array_elements(v_old_items) loop
    v_old_qty := jsonb_set(v_old_qty, array[v_item ->> 'product_id'], to_jsonb((v_item ->> 'quantity')::numeric), true);
  end loop;

  if p_delivery -> 'items' is null or jsonb_typeof(p_delivery -> 'items') <> 'array'
      or jsonb_array_length(p_delivery -> 'items') = 0 then
    raise exception 'Add at least one price tag.' using errcode = 'P0001';
  end if;
  for v_item in select * from jsonb_array_elements(p_delivery -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
    exception when others then
      raise exception 'Some stock lines are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_new_qty := jsonb_set(v_new_qty, array[v_product_id::text], to_jsonb(v_qty), true);
  end loop;

  v_date := v_old.business_date;
  if nullif(p_delivery ->> 'business_date', '') is not null then
    begin
      v_date := (p_delivery ->> 'business_date')::date;
    exception when others then
      raise exception 'The delivery date is not valid.' using errcode = 'P0001';
    end;
  end if;
  v_note := nullif(trim(coalesce(p_delivery ->> 'note', v_old.note, '')), '');

  for v_key in select distinct jsonb_object_keys(v_old_qty || v_new_qty) loop
    v_delta := coalesce((v_new_qty ->> v_key)::numeric, 0)
             - coalesce((v_old_qty ->> v_key)::numeric, 0);
    perform public.apply_stock_delta(
      v_old.shop_id, v_key::uuid, v_delta, 'delivery', 'delivery_edit', v_id,
      'Delivery edited' || coalesce(' • ' || v_note, ''), public.addis_noon(v_date), v_uid
    );
  end loop;

  delete from public.stock_delivery_items where delivery_id = v_id;
  for v_item in select * from jsonb_array_elements(p_delivery -> 'items') loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := round((v_item ->> 'quantity')::numeric, 3);
    select * into v_product from public.products where id = v_product_id;
    insert into public.stock_delivery_items (
      delivery_id, product_id, product_name, unit, quantity
    ) values (v_id, v_product_id, v_product.name, v_product.unit, v_qty);
  end loop;

  update public.stock_deliveries
    set business_date = v_date, note = v_note, updated_at = now()
    where id = v_id returning * into v_row;

  perform public.write_history(
    'stock_delivery', v_id, 'edit',
    to_jsonb(v_old) || jsonb_build_object('items', v_old_items),
    to_jsonb(v_row) || jsonb_build_object('items', p_delivery -> 'items'),
    coalesce(nullif(trim(coalesce(p_delivery ->> 'reason', '')), ''), 'Delivery edited')
  );
  perform public.log_audit('stock.delivery_edited', 'stock_delivery', v_id::text, '{}'::jsonb);

  return jsonb_build_object(
    'delivery', to_jsonb(v_row),
    'items', coalesce((select jsonb_agg(to_jsonb(i)) from public.stock_delivery_items i where i.delivery_id = v_id), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_edit_stock_entry
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_stock_entry(p_entry jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.stock_entries%rowtype;
  v_type public.movement_type;
  v_qty numeric(14, 3);
  v_change numeric(14, 3);
  v_note text;
  v_row public.stock_entries%rowtype;
begin
  if p_entry is null or jsonb_typeof(p_entry) <> 'object' then
    raise exception 'Stock entry data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_entry ->> 'id')::uuid;
  exception when others then
    raise exception 'Stock entry id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.stock_entries
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This stock entry was not found.' using errcode = 'P0001';
  end if;

  begin
    v_type := coalesce(nullif(p_entry ->> 'movement_type', '')::public.movement_type, v_old.movement_type);
    v_qty := round(coalesce(nullif(p_entry ->> 'quantity', '')::numeric,
      abs(v_old.quantity_change)), 3);
  exception when others then
    raise exception 'The stock change is not valid.' using errcode = 'P0001';
  end;
  if v_type not in ('return', 'damage', 'adjustment') then
    raise exception 'Use return, damage or adjustment.' using errcode = 'P0001';
  end if;
  if v_type = 'adjustment' then
    if v_qty = 0 then
      raise exception 'The adjustment cannot be zero.' using errcode = 'P0001';
    end if;
    v_change := v_qty;
  else
    if v_qty <= 0 then
      raise exception 'The quantity must be more than zero.' using errcode = 'P0001';
    end if;
    v_change := -abs(v_qty);
  end if;
  v_note := nullif(trim(coalesce(p_entry ->> 'note', v_old.note, '')), '');
  if v_type = 'adjustment' and (v_note is null or length(v_note) < 3) then
    raise exception 'Write a note for the adjustment.' using errcode = 'P0001';
  end if;

  if v_type is distinct from v_old.movement_type then
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, -v_old.quantity_change, v_old.movement_type,
      'stock_entry_edit', v_id, 'Stock entry edited (old effect reversed)',
      public.addis_noon(v_old.business_date), v_uid
    );
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, v_change, v_type,
      'stock_entry_edit', v_id, 'Stock entry edited' || coalesce(' • ' || v_note, ''),
      public.addis_noon(v_old.business_date), v_uid
    );
  else
    perform public.apply_stock_delta(
      v_old.shop_id, v_old.product_id, v_change - v_old.quantity_change, v_old.movement_type,
      'stock_entry_edit', v_id, 'Stock entry edited' || coalesce(' • ' || v_note, ''),
      public.addis_noon(v_old.business_date), v_uid
    );
  end if;

  update public.stock_entries set
    movement_type = v_type, quantity_change = v_change, note = v_note, updated_at = now()
  where id = v_id returning * into v_row;

  perform public.write_history(
    'stock_entry', v_id, 'edit', to_jsonb(v_old), to_jsonb(v_row),
    coalesce(nullif(trim(coalesce(p_entry ->> 'reason', '')), ''), 'Stock entry edited')
  );
  perform public.log_audit('stock.entry_edited', 'stock_entry', v_id::text, '{}'::jsonb);
  return to_jsonb(v_row);
end;
$$;
