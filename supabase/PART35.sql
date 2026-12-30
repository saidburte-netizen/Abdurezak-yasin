-- ---------------------------------------------------------------------------
-- PART 35: admin_save_record and admin_delete_record for every record type
-- New migration only. Run after PART34. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- admin_save_record: edit simple records and outdoor deliveries/payments.
-- ---------------------------------------------------------------------------
create or replace function public.admin_save_record(p_entity text, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old jsonb;
  v_row jsonb;
  v_name text;
  v_reason text := nullif(trim(coalesce(p_payload ->> 'reason', '')), '');
  v_clean jsonb;
  v_total numeric(14, 2);
  v_item jsonb;
  v_amount numeric(14, 2);
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Record data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payload ->> 'id')::uuid;
  exception when others then
    raise exception 'Record id is not valid.' using errcode = 'P0001';
  end;
  if v_id is null then
    raise exception 'Record id is missing.' using errcode = 'P0001';
  end if;

  if p_entity = 'category' then
    select to_jsonb(c) into v_old from public.categories c where c.id = v_id and c.deleted_at is null for update;
    if v_old is null then raise exception 'This category was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 80 then raise exception 'Write the category name.' using errcode = 'P0001'; end if;
    update public.categories set
      name = v_name,
      sort_order = coalesce((p_payload ->> 'sort_order')::int, (v_old ->> 'sort_order')::int),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(c) into v_row from public.categories c where c.id = v_id;

  elsif p_entity = 'price_tag' then
    select to_jsonb(p) into v_old from public.products p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This price tag was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'price', '')::numeric, (v_old ->> 'price')::numeric), 2);
    exception when others then raise exception 'The price is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The price cannot be negative.' using errcode = 'P0001'; end if;
    update public.products set
      name = v_name,
      category_id = coalesce(nullif(p_payload ->> 'category_id', '')::uuid, (v_old ->> 'category_id')::uuid),
      price = v_amount,
      unit = coalesce(nullif(trim(coalesce(p_payload ->> 'unit', v_old ->> 'unit')), ''), 'piece'),
      low_stock_level = coalesce(nullif(p_payload ->> 'low_stock_level', '')::numeric, (v_old ->> 'low_stock_level')::numeric),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, (v_old ->> 'is_active')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.products p where p.id = v_id;

  elsif p_entity = 'shop' then
    select to_jsonb(s) into v_old from public.shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    update public.shops set
      name = v_name,
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), '')
    where id = v_id;
    select to_jsonb(s) into v_row from public.shops s where s.id = v_id;

  elsif p_entity = 'cashier' then
    select to_jsonb(p) into v_old from public.profiles p
      where p.id = v_id and p.role = 'cashier' and p.deleted_at is null for update;
    if v_old is null then raise exception 'This cashier was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'full_name', v_old ->> 'full_name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the cashier name.' using errcode = 'P0001'; end if;
    update public.profiles set
      full_name = v_name,
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      can_discount = coalesce((p_payload ->> 'can_discount')::boolean, (v_old ->> 'can_discount')::boolean),
      can_reprint = coalesce((p_payload ->> 'can_reprint')::boolean, (v_old ->> 'can_reprint')::boolean),
      can_fill_stock = coalesce((p_payload ->> 'can_fill_stock')::boolean, (v_old ->> 'can_fill_stock')::boolean)
    where id = v_id;
    select to_jsonb(p) into v_row from public.profiles p where p.id = v_id;

  elsif p_entity = 'money_entry' then
    select to_jsonb(m) into v_old from public.money_entries m
      where m.id = v_id and m.deleted_at is null for update;
    if v_old is null then raise exception 'This entry was not found.' using errcode = 'P0001'; end if;
    if v_old ->> 'status' <> 'active' then
      raise exception 'A voided entry cannot be edited.' using errcode = 'P0001';
    end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'reason', v_old ->> 'reason'));
    if v_name = '' or length(v_name) > 300 then raise exception 'Write a reason with 300 characters or less.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    if coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type') not in ('expense', 'income') then
      raise exception 'Choose expense or income.' using errcode = 'P0001';
    end if;
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set
      amount = v_amount,
      reason = v_name,
      paid_by = coalesce(p_payload ->> 'paid_by', v_old ->> 'paid_by'),
      entry_type = coalesce(p_payload ->> 'entry_type', v_old ->> 'entry_type'),
      shop_id = coalesce(nullif(p_payload ->> 'shop_id', '')::uuid, (v_old ->> 'shop_id')::uuid),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date)
    where id = v_id;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = v_id;

  elsif p_entity = 'outdoor_shop' then
    select to_jsonb(s) into v_old from public.outdoor_shops s where s.id = v_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This outdoor shop was not found.' using errcode = 'P0001'; end if;
    v_name := trim(coalesce(p_payload ->> 'name', v_old ->> 'name'));
    if v_name = '' or length(v_name) > 120 then raise exception 'Write the shop name.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'opening_balance', '')::numeric, (v_old ->> 'opening_balance')::numeric), 2);
    exception when others then raise exception 'The opening balance is not valid.' using errcode = 'P0001'; end;
    if v_amount < 0 then raise exception 'The opening balance cannot be negative.' using errcode = 'P0001'; end if;
    update public.outdoor_shops set
      name = v_name,
      owner_contact = nullif(trim(coalesce(p_payload ->> 'owner_contact', v_old ->> 'owner_contact', '')), ''),
      phone = nullif(trim(coalesce(p_payload ->> 'phone', v_old ->> 'phone', '')), ''),
      address = nullif(trim(coalesce(p_payload ->> 'address', v_old ->> 'address', '')), ''),
      opening_balance = v_amount,
      notes = nullif(trim(coalesce(p_payload ->> 'notes', v_old ->> 'notes', '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(s) into v_row from public.outdoor_shops s where s.id = v_id;

  elsif p_entity = 'outdoor_delivery' then
    select * into v_existing from public.outdoor_deliveries
      where id = v_id and deleted_at is null for update;
    if not found then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_existing) || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));
    v_clean := public.outdoor_clean_items(p_payload -> 'items');
    v_total := round((v_clean ->> 'total')::numeric, 2);
    begin
      v_date := coalesce(nullif(p_payload ->> 'business_date', '')::date, v_existing.business_date);
    exception when others then raise exception 'The delivery date is not valid.' using errcode = 'P0001'; end;
    delete from public.outdoor_delivery_items where delivery_id = v_id;
    for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
      insert into public.outdoor_delivery_items (
        delivery_id, category_name, product_id, price_tag, unit,
        quantity, unit_price, line_total, sort_order
      ) values (
        v_id, v_item ->> 'category_name', (v_item ->> 'product_id')::uuid,
        v_item ->> 'price_tag', v_item ->> 'unit',
        (v_item ->> 'quantity')::numeric(14, 3),
        (v_item ->> 'unit_price')::numeric(14, 2),
        (v_item ->> 'line_total')::numeric(14, 5),
        (v_item ->> 'sort_order')::int
      );
    end loop;
    update public.outdoor_deliveries set
      business_date = v_date, total = v_total,
      note = nullif(trim(coalesce(p_payload ->> 'note', v_existing.note, '')), ''),
      updated_at = now()
    where id = v_id;
    select to_jsonb(d) into v_row from public.outdoor_deliveries d where d.id = v_id;
    v_row := v_row || jsonb_build_object('items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_id
    ), '[]'::jsonb));

  elsif p_entity = 'outdoor_payment' then
    select to_jsonb(p) into v_old from public.outdoor_payments p where p.id = v_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This payment was not found.' using errcode = 'P0001'; end if;
    begin
      v_amount := round(coalesce(nullif(p_payload ->> 'amount', '')::numeric, (v_old ->> 'amount')::numeric), 2);
    exception when others then raise exception 'Enter a valid amount.' using errcode = 'P0001'; end;
    if v_amount <= 0 then raise exception 'The amount must be more than zero.' using errcode = 'P0001'; end if;
    if coalesce(p_payload ->> 'method', v_old ->> 'method') not in ('cash', 'bank', 'telebirr') then
      raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
    end if;
    update public.outdoor_payments set
      amount = v_amount,
      method = coalesce(p_payload ->> 'method', v_old ->> 'method'),
      reference = nullif(trim(coalesce(p_payload ->> 'reference', v_old ->> 'reference', '')), ''),
      business_date = coalesce(nullif(p_payload ->> 'business_date', '')::date, (v_old ->> 'business_date')::date),
      updated_at = now()
    where id = v_id;
    select to_jsonb(p) into v_row from public.outdoor_payments p where p.id = v_id;

  else
    raise exception 'This record type cannot be edited here.' using errcode = 'P0001';
  end if;

  perform public.write_history(p_entity, v_id, 'edit', v_old, v_row,
    coalesce(v_reason, 'Edited by admin'));
  perform public.log_audit(p_entity || '.edited', p_entity, v_id::text, '{}'::jsonb);
  return v_row;
end;
$$;

-- ---------------------------------------------------------------------------
-- admin_delete_record: soft delete for every record type, with stock repair.
-- ---------------------------------------------------------------------------
create or replace function public.admin_delete_record(
  p_entity text,
  p_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_reason text := trim(coalesce(p_reason, ''));
  v_old jsonb;
  v_row jsonb;
  v_item jsonb;
  v_delivery public.stock_deliveries%rowtype;
  v_entry public.stock_entries%rowtype;
  v_sale public.sales%rowtype;
begin
  if p_id is null then
    raise exception 'The record is missing.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then
    raise exception 'Write a delete reason with 3 to 300 characters.' using errcode = 'P0001';
  end if;

  if p_entity = 'sale' then
    select * into v_sale from public.sales
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This receipt was not found.' using errcode = 'P0001'; end if;
    if v_sale.status <> 'completed' then
      raise exception 'A voided receipt cannot be deleted.' using errcode = 'P0001';
    end if;
    v_old := to_jsonb(v_sale) || jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('product_id', si.product_id, 'quantity', si.quantity))
      from public.sale_items si where si.sale_id = p_id
    ), '[]'::jsonb));
    for v_item in select * from jsonb_array_elements(v_old -> 'items') loop
      perform public.apply_stock_delta(
        v_sale.shop_id, (v_item ->> 'product_id')::uuid,
        (v_item ->> 'quantity')::numeric, 'sale', 'sale_delete', p_id,
        'Receipt ' || v_sale.receipt_number || ' deleted',
        public.addis_noon(v_sale.business_date), v_uid
      );
    end loop;
    update public.sales set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason
      where id = p_id returning to_jsonb(sales.*) into v_row;

  elsif p_entity = 'stock_delivery' then
    select * into v_delivery from public.stock_deliveries
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_delivery) || jsonb_build_object('items', coalesce((
      select jsonb_agg(jsonb_build_object('product_id', i.product_id, 'quantity', i.quantity))
      from public.stock_delivery_items i where i.delivery_id = p_id
    ), '[]'::jsonb));
    if jsonb_array_length(v_old -> 'items') = 0 then
      select * into v_delivery from public.stock_deliveries where id = p_id;
    end if;
    -- Use the stored items; an empty old list has nothing to reverse.
    for v_item in select * from jsonb_array_elements(coalesce(v_old -> 'items', '[]'::jsonb)) loop
      perform public.apply_stock_delta(
        v_delivery.shop_id, (v_item ->> 'product_id')::uuid,
        -((v_item ->> 'quantity')::numeric), 'delivery', 'delivery_delete', p_id,
        'Delivery deleted • ' || v_reason,
        public.addis_noon(v_delivery.business_date), v_uid
      );
    end loop;
    update public.stock_deliveries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(stock_deliveries.*) into v_row;

  elsif p_entity = 'stock_entry' then
    select * into v_entry from public.stock_entries
      where id = p_id and deleted_at is null for update;
    if not found then raise exception 'This stock entry was not found.' using errcode = 'P0001'; end if;
    v_old := to_jsonb(v_entry);
    perform public.apply_stock_delta(
      v_entry.shop_id, v_entry.product_id, -v_entry.quantity_change, v_entry.movement_type,
      'stock_entry_delete', p_id, 'Stock entry deleted • ' || v_reason,
      public.addis_noon(v_entry.business_date), v_uid
    );
    update public.stock_entries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(stock_entries.*) into v_row;

  elsif p_entity = 'category' then
    select to_jsonb(c) into v_old from public.categories c where c.id = p_id and c.deleted_at is null for update;
    if v_old is null then raise exception 'This category was not found.' using errcode = 'P0001'; end if;
    update public.categories set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(categories.*) into v_row;

  elsif p_entity = 'price_tag' then
    select to_jsonb(p) into v_old from public.products p where p.id = p_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This price tag was not found.' using errcode = 'P0001'; end if;
    update public.products set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(products.*) into v_row;

  elsif p_entity = 'shop' then
    select to_jsonb(s) into v_old from public.shops s where s.id = p_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This shop was not found.' using errcode = 'P0001'; end if;
    update public.shops set deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(shops.*) into v_row;

  elsif p_entity = 'cashier' then
    if p_id = v_uid then
      raise exception 'You cannot delete your own account.' using errcode = '42501';
    end if;
    select to_jsonb(p) into v_old from public.profiles p
      where p.id = p_id and p.role = 'cashier' and p.deleted_at is null for update;
    if v_old is null then raise exception 'This cashier was not found.' using errcode = 'P0001'; end if;
    update public.profiles set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, is_active = false
      where id = p_id returning to_jsonb(profiles.*) into v_row;
    begin
      update auth.users set banned_until = now() + interval '100 years' where id = p_id;
    exception when others then
      null;
    end;

  elsif p_entity = 'money_entry' then
    select to_jsonb(m) into v_old from public.money_entries m
      where m.id = p_id and m.deleted_at is null for update;
    if v_old is null then raise exception 'This entry was not found.' using errcode = 'P0001'; end if;
    perform set_config('alfiya.money_void', 'on', true);
    update public.money_entries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason
    where id = p_id;
    perform set_config('alfiya.money_void', '', true);
    select to_jsonb(m) into v_row from public.money_entries m where m.id = p_id;

  elsif p_entity = 'outdoor_shop' then
    select to_jsonb(s) into v_old from public.outdoor_shops s where s.id = p_id and s.deleted_at is null for update;
    if v_old is null then raise exception 'This outdoor shop was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_shops set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_shops.*) into v_row;

  elsif p_entity = 'outdoor_delivery' then
    select to_jsonb(d) into v_old from public.outdoor_deliveries d
      where d.id = p_id and d.deleted_at is null for update;
    if v_old is null then raise exception 'This delivery was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_deliveries set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_deliveries.*) into v_row;

  elsif p_entity = 'outdoor_payment' then
    select to_jsonb(p) into v_old from public.outdoor_payments p
      where p.id = p_id and p.deleted_at is null for update;
    if v_old is null then raise exception 'This payment was not found.' using errcode = 'P0001'; end if;
    update public.outdoor_payments set
      deleted_at = now(), deleted_by = v_uid, delete_reason = v_reason, updated_at = now()
      where id = p_id returning to_jsonb(outdoor_payments.*) into v_row;

  else
    raise exception 'This record type cannot be deleted.' using errcode = 'P0001';
  end if;

  perform public.write_history(p_entity, p_id, 'delete', v_old, v_row, v_reason);
  perform public.log_audit(p_entity || '.deleted', p_entity, p_id::text,
    jsonb_build_object('reason', v_reason));
  return v_row;
end;
$$;
