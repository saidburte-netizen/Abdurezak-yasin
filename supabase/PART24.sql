-- ---------------------------------------------------------------------------
-- create_sale: also saves the receipt snapshot.
-- ---------------------------------------------------------------------------
create or replace function public.create_sale(p_sale jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_sale_id uuid;
  v_shop_id uuid;
  v_shop public.shops%rowtype;
  v_existing public.sales%rowtype;
  v_method public.payment_method;
  v_reference text;
  v_photo text;
  v_cash_received numeric(14, 2) := 0;
  v_discount numeric(14, 2) := 0;
  v_subtotal numeric(14, 2) := 0;
  v_tax numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_settings public.settings%rowtype;
  v_item jsonb;
  v_line_item jsonb;
  v_product_id uuid;
  v_product public.products%rowtype;
  v_category_name text;
  v_qty numeric(14, 3);
  v_line numeric(14, 2);
  v_ids uuid[] := '{}';
  v_qty_by_id jsonb := '{}'::jsonb;
  v_snapshot jsonb := '[]'::jsonb;
  v_receipt_snapshot jsonb;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_sold_at timestamptz;
  v_business_date date;
  v_seq integer;
  v_receipt text;
  v_sale public.sales%rowtype;
  v_i integer;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_sale is null or jsonb_typeof(p_sale) <> 'object' then
    raise exception 'Sale data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_sale_id := (p_sale ->> 'id')::uuid;
    v_shop_id := (p_sale ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Sale id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_sale_id is null or v_shop_id is null then
    raise exception 'Sale id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.sales where id = v_sale_id;
  if found then
    if v_existing.cashier_id <> v_uid and not public.is_admin() then
      raise exception 'This sale belongs to another cashier.' using errcode = '42501';
    end if;
    return jsonb_build_object(
      'sale', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
        from public.sale_items si where si.sale_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  select * into v_shop from public.shops where id = v_shop_id and is_active;
  if not found then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;
  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can sell only in your own shop.' using errcode = '42501';
  end if;

  begin
    v_method := (p_sale ->> 'payment_method')::public.payment_method;
  exception when others then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end;
  if v_method is null then
    raise exception 'Choose a payment method.' using errcode = 'P0001';
  end if;

  v_reference := nullif(trim(coalesce(p_sale ->> 'payment_reference', '')), '');
  v_photo := nullif(trim(coalesce(p_sale ->> 'payment_photo_path', '')), '');
  if v_method <> 'cash' then
    if v_reference is null and v_photo is null then
      raise exception 'Enter the payment reference number or attach a payment photo.' using errcode = 'P0001';
    end if;
    if v_photo is not null then
      if length(v_photo) > 200 then
        raise exception 'The payment photo path is too long.' using errcode = 'P0001';
      end if;
      if v_photo not like (v_uid::text || '/%') then
        raise exception 'The payment photo is not valid.' using errcode = '42501';
      end if;
    end if;
  end if;
  if v_reference is not null and length(v_reference) > 80 then
    raise exception 'The reference number is too long.' using errcode = 'P0001';
  end if;
  if v_method = 'cash' then
    v_reference := null;
    v_photo := null;
  end if;

  begin
    v_cash_received := coalesce(nullif(p_sale ->> 'cash_received', '')::numeric, 0);
    v_discount := coalesce(nullif(p_sale ->> 'discount_amount', '')::numeric, 0);
  exception when others then
    raise exception 'An amount in the sale is not valid.' using errcode = 'P0001';
  end;
  if v_cash_received < 0 or v_discount < 0 then
    raise exception 'Amounts cannot be negative.' using errcode = 'P0001';
  end if;

  begin
    v_sold_at := coalesce(nullif(p_sale ->> 'sold_at', '')::timestamptz, now());
  exception when others then
    v_sold_at := now();
  end;
  if v_sold_at > now() + interval '5 minutes' then
    v_sold_at := now();
  end if;
  if v_sold_at < now() - interval '7 days' then
    v_sold_at := now();
  end if;
  v_business_date := (v_sold_at at time zone 'Africa/Addis_Ababa')::date;

  if p_sale -> 'items' is null
      or jsonb_typeof(p_sale -> 'items') <> 'array'
      or jsonb_array_length(p_sale -> 'items') = 0 then
    raise exception 'Add at least one price tag to the sale.' using errcode = 'P0001';
  end if;

  for v_item in select * from jsonb_array_elements(p_sale -> 'items') loop
    begin
      v_product_id := (v_item ->> 'product_id')::uuid;
      v_qty := (v_item ->> 'quantity')::numeric(14, 3);
    exception when others then
      raise exception 'Some items in the sale are not valid.' using errcode = 'P0001';
    end;
    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Each item needs a quantity more than zero.' using errcode = 'P0001';
    end if;
    if v_product_id = any(v_ids) then
      raise exception 'Each price tag can appear only once in a sale.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
    v_qty_by_id := jsonb_set(
      v_qty_by_id, array[v_product_id::text], to_jsonb(v_qty), true
    );
  end loop;

  perform 1 from public.shop_stock
    where shop_id = v_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  v_subtotal := 0;
  for v_i in 1 .. array_length(v_ids, 1) loop
    v_product_id := v_ids[v_i];
    v_qty := (v_qty_by_id ->> v_product_id::text)::numeric(14, 3);

    select p.* into v_product
      from public.products p
      join public.categories c on c.id = p.category_id
      where p.id = v_product_id and p.is_active and c.is_active;
    if not found then
      raise exception 'A price tag in the cart is no longer for sale.' using errcode = 'P0001';
    end if;

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id;
    if not found then
      v_before := 0;
    end if;
    if v_before < v_qty then
      raise exception 'Not enough stock for %: % % left.',
        v_product.name,
        trim(to_char(v_before, 'FM999999990.999')),
        v_product.unit
        using errcode = 'P0001';
    end if;

    select c.name into v_category_name from public.categories c
      where c.id = v_product.category_id;

    v_line := round(v_qty * v_product.price, 2);
    v_subtotal := v_subtotal + v_line;

    v_snapshot := v_snapshot || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'name', v_product.name,
      'category_name', v_category_name,
      'unit', v_product.unit,
      'unit_price', v_product.price,
      'quantity', v_qty,
      'line_total', v_line
    ));
  end loop;

  v_discount := round(v_discount, 2);
  if v_discount > 0 then
    if not (v_profile.role = 'admin' or v_profile.can_discount) then
      raise exception 'You do not have permission to give a discount.' using errcode = '42501';
    end if;
    if v_discount > v_subtotal then
      raise exception 'The discount cannot be more than the subtotal.' using errcode = 'P0001';
    end if;
  end if;

  select * into v_settings from public.settings where id = 1;
  if v_settings.tax_enabled and v_settings.tax_rate > 0 then
    v_tax := round((v_subtotal - v_discount) * v_settings.tax_rate / 100.0, 2);
  else
    v_tax := 0;
  end if;
  v_total := v_subtotal - v_discount + v_tax;

  if v_method = 'cash' then
    v_cash_received := round(v_cash_received, 2);
    if v_cash_received < v_total then
      raise exception 'Cash received is less than the total.' using errcode = 'P0001';
    end if;
    v_change := v_cash_received - v_total;
  else
    v_cash_received := 0;
    v_change := 0;
  end if;

  insert into public.receipt_counters (shop_id, business_date, last_number)
  values (v_shop_id, v_business_date, 1)
  on conflict (shop_id, business_date)
    do update set last_number = public.receipt_counters.last_number + 1
  returning last_number into v_seq;

  v_receipt := 'R-' || to_char(v_business_date, 'YYMMDD')
    || '-' || upper(substr(replace(v_shop_id::text, '-', ''), 1, 4))
    || '-' || lpad(v_seq::text, 4, '0');

  -- Receipt snapshot: everything printed on the receipt at the time of sale.
  v_receipt_snapshot := jsonb_build_object(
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
    'cashier_name', v_profile.full_name,
    'receipt_number', v_receipt,
    'created_at', v_sold_at,
    'business_date', v_business_date,
    'payment_method', v_method,
    'payment_reference', v_reference,
    'payment_photo_path', v_photo,
    'subtotal', v_subtotal,
    'discount_amount', v_discount,
    'tax_amount', v_tax,
    'total', v_total,
    'cash_received', v_cash_received,
    'change_amount', v_change,
    'lines', v_snapshot,
    'backfilled', false
  );

  insert into public.sales (
    id, receipt_number, shop_id, cashier_id, status,
    subtotal, discount_amount, tax_amount, total,
    payment_method, payment_reference, payment_photo_path,
    cash_received, change_amount,
    business_date, created_at, receipt_snapshot
  ) values (
    v_sale_id, v_receipt, v_shop_id, v_uid, 'completed',
    v_subtotal, v_discount, v_tax, v_total,
    v_method, v_reference, v_photo,
    v_cash_received, v_change,
    v_business_date, v_sold_at, v_receipt_snapshot
  )
  returning * into v_sale;

  for v_line_item in select * from jsonb_array_elements(v_snapshot) loop
    v_product_id := (v_line_item ->> 'product_id')::uuid;
    v_qty := (v_line_item ->> 'quantity')::numeric(14, 3);

    insert into public.sale_items (
      sale_id, product_id, product_name, category_name, unit,
      quantity, unit_price, line_total
    ) values (
      v_sale.id, v_product_id,
      v_line_item ->> 'name',
      v_line_item ->> 'category_name',
      v_line_item ->> 'unit',
      v_qty,
      (v_line_item ->> 'unit_price')::numeric(14, 2),
      (v_line_item ->> 'line_total')::numeric(14, 2)
    );

    select quantity into v_before from public.shop_stock
      where shop_id = v_shop_id and product_id = v_product_id
      for update;
    v_after := v_before - v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = v_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      v_shop_id, v_product_id, 'sale', -v_qty,
      v_before, v_after, 'sale', v_sale.id,
      'Receipt ' || v_receipt, v_uid
    );
  end loop;

  return jsonb_build_object(
    'sale', to_jsonb(v_sale),
    'items', coalesce((
      select jsonb_agg(to_jsonb(si) order by si.created_at, si.id)
      from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

revoke all on function public.create_sale(jsonb) from public, anon;
grant execute on function public.create_sale(jsonb) to authenticated, service_role;
