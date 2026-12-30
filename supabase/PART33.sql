-- ---------------------------------------------------------------------------
-- PART 33: admin_edit_sale: stock, totals and EDITED receipt in one transaction
-- New migration only. Run after PART32. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- admin_edit_sale: one transaction for items, stock, totals and snapshot.
-- The original receipt snapshot is kept. The receipt is marked EDITED.
-- ---------------------------------------------------------------------------
create or replace function public.admin_edit_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_old public.sales%rowtype;
  v_shop public.shops%rowtype;
  v_profile public.profiles%rowtype;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_product public.products%rowtype;
  v_category_name text;
  v_product_id uuid;
  v_qty numeric(14, 3);
  v_price numeric(14, 2);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_old_qty jsonb := '{}'::jsonb;
  v_new_qty jsonb := '{}'::jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_subtotal numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_cash_received numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_method public.payment_method;
  v_reference text;
  v_photo text;
  v_date date;
  v_tax_enabled boolean;
  v_tax_rate numeric(5, 2);
  v_snapshot jsonb;
  v_original jsonb;
  v_row public.sales%rowtype;
  v_old_items jsonb;
  v_new_items jsonb;
  v_i integer;
  v_delta numeric(14, 3);
  v_key text;
begin
  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_sale ->> 'id')::uuid;
  exception when others then
    raise exception 'Sale id is not valid.' using errcode = 'P0001';
  end;
  select * into v_old from public.sales
    where id = v_id and deleted_at is null for update;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  if v_old.status <> 'completed' then
    raise exception 'A voided receipt cannot be edited.' using errcode = 'P0001';
  end if;

  v_old_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id, 'product_name', si.product_name,
      'quantity', si.quantity, 'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si where si.sale_id = v_id
  ), '[]'::jsonb);
  for v_item in select * from jsonb_array_elements(v_old_items) loop
    v_key := v_item ->> 'product_id';
    v_old_qty := jsonb_set(v_old_qty, array[v_key],
      to_jsonb(coalesce((v_old_qty ->> v_key)::numeric, 0) + (v_item ->> 'quantity')::numeric), true);
  end loop;

  if p_sale -> 'items' is null or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one price tag to the receipt.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
    exception when others then
      raise exception 'Some items in the receipt are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a receipt.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);

    select p.* into v_product from public.products p where p.id = v_product_id;
    if not found then
      raise exception 'A price tag in this receipt was not found.' using errcode = 'P0001';
    end if;
    begin
      v_price := round(coalesce(nullif(v_item ->> 'unit_price', '')::numeric, v_product.price), 2);
    exception when others then
      raise exception 'The unit price is not valid.' using errcode = 'P0001';
    end;
    if v_price < 0 then
      raise exception 'The unit price cannot be negative.' using errcode = 'P0001';
    end if;
    select c.name into v_category_name from public.categories c where c.id = v_product.category_id;
    v_line := round(v_qty * v_price, 2);
    v_subtotal := v_subtotal + v_line;
    v_new_qty := jsonb_set(v_new_qty, array[v_product_id::text], to_jsonb(v_qty), true);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', coalesce(v_category_name, ''),
      'unit', v_product.unit,
      'unit_price', v_price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  -- Stock correction for every product in the old or new receipt.
  for v_key in select distinct jsonb_object_keys(v_old_qty || v_new_qty) loop
    v_delta := coalesce((v_new_qty ->> v_key)::numeric, 0)
             - coalesce((v_old_qty ->> v_key)::numeric, 0);
    perform public.apply_stock_delta(
      v_old.shop_id, v_key::uuid, -v_delta, 'sale', 'sale_edit', v_id,
      'Receipt ' || v_old.receipt_number || ' edited', public.addis_noon(v_old.business_date), v_uid
    );
  end loop;

  begin
    v_discount := round(coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric,
      v_old.discount_amount), 2);
    v_cash_received := round(coalesce(nullif(p_sale ->> 'cash_received', '')::numeric,
      v_old.cash_received), 2);
  exception when others then
    raise exception 'An amount in the receipt is not valid.' using errcode = 'P0001';
  end;
  if v_discount < 0 or v_discount > v_subtotal then
    raise exception 'The discount must be between zero and the subtotal.' using errcode = 'P0001';
  end if;

  begin
    v_method := coalesce(
      nullif(p_sale ->> 'payment_method', '')::public.payment_method, v_old.payment_method
    );
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  v_reference := nullif(trim(coalesce(
    p_sale ->> 'payment_reference', v_old.payment_reference, ''
  )), '');
  v_photo := nullif(trim(coalesce(
    p_sale ->> 'payment_photo_path', v_old.payment_photo_path, ''
  )), '');
  if v_method = 'cash' then
    v_reference := null;
    v_photo := null;
  else
    if v_reference is null and v_photo is null then
      raise exception 'Enter the payment reference number or keep the payment photo.' using errcode = 'P0001';
    end if;
  end if;

  v_snapshot := coalesce(v_old.receipt_snapshot, '{}'::jsonb);
  if v_old.original_receipt_snapshot is null then
    if v_old.receipt_snapshot is not null then
      v_original := v_old.receipt_snapshot;
    else
      select * into v_settings from public.settings where id = 1;
      select * into v_shop from public.shops where id = v_old.shop_id;
      select * into v_profile from public.profiles where id = v_old.cashier_id;
      v_original := jsonb_build_object(
        'brand_name', coalesce(nullif(trim(v_settings.brand_name), ''), 'Alfiya'),
        'logo_url', v_settings.logo_url,
        'address', v_settings.address,
        'phone', v_settings.phone,
        'tin', v_settings.tin,
        'receipt_footer', v_settings.receipt_footer,
        'currency', v_settings.currency,
        'tax_enabled', v_settings.tax_enabled,
        'tax_rate', v_settings.tax_rate,
        'shop_name', v_shop.name,
        'shop_address', v_shop.address,
        'shop_phone', v_shop.phone,
        'cashier_name', coalesce(v_profile.full_name, ''),
        'receipt_number', v_old.receipt_number,
        'created_at', v_old.created_at,
        'business_date', v_old.business_date,
        'payment_method', v_old.payment_method,
        'payment_reference', v_old.payment_reference,
        'payment_photo_path', v_old.payment_photo_path,
        'subtotal', v_old.subtotal,
        'discount_amount', v_old.discount_amount,
        'tax_amount', v_old.tax_amount,
        'total', v_old.total,
        'cash_received', v_old.cash_received,
        'change_amount', v_old.change_amount,
        'lines', v_old_items
      );
    end if;
  else
    v_original := v_old.original_receipt_snapshot;
  end if;

  v_tax_enabled := coalesce((v_snapshot ->> 'tax_enabled')::boolean, false);
  v_tax_rate := coalesce((v_snapshot ->> 'tax_rate')::numeric, 0);
  if v_tax_enabled and v_tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  if v_method = 'cash' then
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the new total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  v_date := v_old.business_date;
  if nullif(p_sale ->> 'business_date', '') is not null then
    begin
      v_date := (p_sale ->> 'business_date')::date;
    exception when others then
      raise exception 'The date is not valid.' using errcode = 'P0001';
    end;
  end if;

  v_snapshot := v_snapshot || jsonb_build_object(
    'receipt_number', v_old.receipt_number,
    'created_at', v_old.created_at,
    'business_date', v_date,
    'payment_method', v_method,
    'payment_reference', v_reference,
    'payment_photo_path', v_photo,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'tax_amount', v_tax,
    'total', v_total,
    'cash_received', v_cash_received,
    'change_amount', v_change,
    'lines', v_lines,
    'edited', true,
    'edited_at', now(),
    'edited_by', coalesce((select full_name from public.profiles where id = v_uid), 'Admin')
  );

  delete from public.sale_items where sale_id = v_id;
  for v_item in select * from jsonb_array_elements(v_lines) loop
    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_id, (v_item ->> 'product_id')::uuid, v_item ->> 'name',
      v_item ->> 'category_name', v_item ->> 'unit',
      (v_item ->> 'quantity')::numeric(14, 3),
      (v_item ->> 'unit_price')::numeric(14, 2),
      (v_item ->> 'line_total')::numeric(14, 2)
    );
  end loop;

  update public.sales set
    subtotal = v_subtotal,
    discount_amount = v_discount,
    tax_amount = v_tax,
    total = v_total,
    payment_method = v_method,
    payment_reference = v_reference,
    payment_photo_path = v_photo,
    cash_received = v_cash_received,
    change_amount = v_change,
    business_date = v_date,
    receipt_snapshot = v_snapshot,
    original_receipt_snapshot = v_original,
    receipt_edited = true,
    edited_at = now(),
    edited_by = v_uid
  where id = v_id
  returning * into v_row;

  v_new_items := coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id, 'product_name', si.product_name,
      'quantity', si.quantity, 'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si where si.sale_id = v_id
  ), '[]'::jsonb);

  perform public.write_history(
    'sale', v_id, 'edit',
    to_jsonb(v_old) || jsonb_build_object('items', v_old_items),
    to_jsonb(v_row) || jsonb_build_object('items', v_new_items),
    coalesce(nullif(trim(coalesce(p_sale ->> 'reason', '')), ''), 'Receipt edited')
  );
  perform public.log_audit(
    'sale.edited', 'sale', v_id::text,
    jsonb_build_object('receipt_number', v_old.receipt_number, 'old_total', v_old.total, 'new_total', v_total)
  );

  return jsonb_build_object(
    'sale', to_jsonb(v_row),
    'items', (select coalesce(jsonb_agg(to_jsonb(si) order by si.created_at, si.id), '[]'::jsonb)
      from public.sale_items si where si.sale_id = v_id)
  );
end;
$$;
