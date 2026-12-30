-- ---------------------------------------------------------------------------
-- PART 36: admin_restore_record and function permissions
-- New migration only. Run after PART35. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- admin_restore_record: restore a soft-deleted record using its delete
-- history row. Stock is corrected in the same transaction.
-- ---------------------------------------------------------------------------
create or replace function public.admin_restore_record(p_history_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_hist public.record_history%rowtype;
  v_entity text;
  v_id uuid;
  v_row jsonb;
  v_reason text := 'Restored from History';
  v_item jsonb;
  v_sale public.sales%rowtype;
  v_delivery public.stock_deliveries%rowtype;
  v_entry public.stock_entries%rowtype;
begin
  select * into v_hist from public.record_history where id = p_history_id;
  if not found then
    raise exception 'This history row was not found.' using errcode = 'P0001';
  end if;
  if v_hist.action <> 'delete' then
    raise exception 'Only a deleted record can be restored.' using errcode = 'P0001';
  end if;
  v_entity := v_hist.entity_type;
  v_id := v_hist.entity_id;

  if v_entity = 'sale' then
    select * into v_sale from public.sales where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This receipt is not deleted.' using errcode = 'P0001'; end if;
    for v_item in select * from jsonb_array_elements(coalesce(v_hist.old_values -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_sale.shop_id, (v_item ->> 'product_id')::uuid,
        -((v_item ->> 'quantity')::numeric), 'sale', 'sale_restore', v_id,
        'Receipt ' || v_sale.receipt_number || ' restored',
        public.addis_noon(v_sale.business_date), v_uid
      );
    end loop;
    update public.sales set deleted_at = null, deleted_by = null, delete_reason = null
      where id = v_id returning to_jsonb(sales.*) into v_row;

  elsif v_entity = 'stock_delivery' then
    select * into v_delivery from public.stock_deliveries where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This delivery is not deleted.' using errcode = 'P0001'; end if;
    for v_item in select * from jsonb_array_elements(coalesce(v_hist.old_values -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_delivery.shop_id, (v_item ->> 'product_id')::uuid,
        (v_item ->> 'quantity')::numeric, 'delivery', 'delivery_restore', v_id,
        'Delivery restored', public.addis_noon(v_delivery.business_date), v_uid
      );
    end loop;
    update public.stock_deliveries set
      deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id returning to_jsonb(stock_deliveries.*) into v_row;

  elsif v_entity = 'stock_entry' then
    select * into v_entry from public.stock_entries where id = v_id and deleted_at is not null for update;
    if not found then raise exception 'This stock entry is not deleted.' using errcode = 'P0001'; end if;
    perform public.apply_stock_delta(
      v_entry.shop_id, v_entry.product_id, v_entry.quantity_change, v_entry.movement_type,
      'stock_entry_restore', v_id, 'Stock entry restored',
      public.addis_noon(v_entry.business_date), v_uid
    );
    update public.stock_entries set
      deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id returning to_jsonb(stock_entries.*) into v_row;

  elsif v_entity = 'category' then
    update public.categories set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(categories.*) into v_row;
  elsif v_entity = 'price_tag' then
    update public.products set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(products.*) into v_row;
  elsif v_entity = 'shop' then
    update public.shops set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(shops.*) into v_row;
  elsif v_entity = 'cashier' then
    update public.profiles set deleted_at = null, deleted_by = null, delete_reason = null, is_active = true
      where id = v_id and deleted_at is not null returning to_jsonb(profiles.*) into v_row;
    begin
      update auth.users set banned_until = null where id = v_id;
    exception when others then
      null;
    end;
  elsif v_entity = 'money_entry' then
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set deleted_at = null, deleted_by = null, delete_reason = null
      where id = v_id and deleted_at is not null;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = v_id and v_row is null;
  elsif v_entity = 'outdoor_shop' then
    update public.outdoor_shops set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_shops.*) into v_row;
  elsif v_entity = 'outdoor_delivery' then
    update public.outdoor_deliveries set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_deliveries.*) into v_row;
  elsif v_entity = 'outdoor_payment' then
    update public.outdoor_payments set deleted_at = null, deleted_by = null, delete_reason = null, updated_at = now()
      where id = v_id and deleted_at is not null returning to_jsonb(outdoor_payments.*) into v_row;
  else
    raise exception 'This record type cannot be restored.' using errcode = 'P0001';
  end if;

  if v_row is null then
    raise exception 'This record is not deleted.' using errcode = 'P0001';
  end if;

  perform public.write_history(v_entity, v_id, 'restore', v_hist.new_values, v_row, v_reason);
  perform public.log_audit(v_entity || '.restored', v_entity, v_id::text,
    jsonb_build_object('history_id', p_history_id));
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants
