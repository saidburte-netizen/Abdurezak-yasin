-- ---------------------------------------------------------------------------
-- PART 30: Outdoor shops: save shop, save delivery, save payment (admin only, idempotent)
-- New migration only. Run after PART29. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- Outdoor shop RPCs (create, idempotent by client UUID)
-- ---------------------------------------------------------------------------
create or replace function public.save_outdoor_shop(p_shop jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_existing public.outdoor_shops%rowtype;
  v_name text;
  v_row public.outdoor_shops%rowtype;
  v_opening numeric(14, 2);
begin
  if p_shop is null or jsonb_typeof(p_shop) <> 'object' then
    raise exception 'Shop data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_shop ->> 'id')::uuid;
  exception when others then
    raise exception 'Shop id is not valid.' using errcode = 'P0001';
  end;
  if v_id is null then
    raise exception 'Shop id is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_shops where id = v_id;
  if found then
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  v_name := trim(coalesce(p_shop ->> 'name', ''));
  if v_name = '' or length(v_name) > 120 then
    raise exception 'Write the shop name.' using errcode = 'P0001';
  end if;
  begin
    v_opening := round(coalesce(nullif(p_shop ->> 'opening_balance', '')::numeric, 0), 2);
  exception when others then
    raise exception 'The opening balance is not valid.' using errcode = 'P0001';
  end;
  if v_opening < 0 then
    raise exception 'The opening balance cannot be negative.' using errcode = 'P0001';
  end if;

  insert into public.outdoor_shops (
    id, name, owner_contact, phone, address, opening_balance, notes, created_by
  ) values (
    v_id, v_name,
    nullif(trim(coalesce(p_shop ->> 'owner_contact', '')), ''),
    nullif(trim(coalesce(p_shop ->> 'phone', '')), ''),
    nullif(trim(coalesce(p_shop ->> 'address', '')), ''),
    v_opening,
    nullif(trim(coalesce(p_shop ->> 'notes', '')), ''),
    v_uid
  ) returning * into v_row;

  perform public.log_audit(
    'outdoor.shop_created', 'outdoor_shop', v_row.id::text,
    jsonb_build_object('name', v_row.name, 'opening_balance', v_row.opening_balance)
  );
  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

create or replace function public.save_outdoor_delivery(p_delivery jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_deliveries%rowtype;
  v_date date;
  v_clean jsonb;
  v_total numeric(14, 2);
  v_row public.outdoor_deliveries%rowtype;
  v_item jsonb;
begin
  if p_delivery is null or jsonb_typeof(p_delivery) <> 'object' then
    raise exception 'Delivery data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_delivery ->> 'id')::uuid;
    v_shop_id := (p_delivery ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Delivery id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Delivery id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_deliveries where id = v_id;
  if found then
    return jsonb_build_object(
      'delivery', to_jsonb(v_existing),
      'items', coalesce((
        select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
        from public.outdoor_delivery_items i where i.delivery_id = v_existing.id
      ), '[]'::jsonb),
      'already_exists', true
    );
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_delivery ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
  exception when others then
    raise exception 'The delivery date is not valid.' using errcode = 'P0001';
  end;

  v_clean := public.outdoor_clean_items(p_delivery -> 'items');
  v_total := round((v_clean ->> 'total')::numeric, 2);

  insert into public.outdoor_deliveries (
    id, shop_id, business_date, total, note, created_by
  ) values (
    v_id, v_shop_id, v_date, v_total,
    nullif(trim(coalesce(p_delivery ->> 'note', '')), ''), v_uid
  ) returning * into v_row;

  for v_item in select * from jsonb_array_elements(v_clean -> 'items') loop
    insert into public.outdoor_delivery_items (
      delivery_id, category_name, product_id, price_tag, unit,
      quantity, unit_price, line_total, sort_order
    ) values (
      v_row.id,
      v_item ->> 'category_name',
      (v_item ->> 'product_id')::uuid,
      v_item ->> 'price_tag',
      v_item ->> 'unit',
      (v_item ->> 'quantity')::numeric(14, 3),
      (v_item ->> 'unit_price')::numeric(14, 2),
      (v_item ->> 'line_total')::numeric(14, 5),
      (v_item ->> 'sort_order')::int
    );
  end loop;

  perform public.log_audit(
    'outdoor.delivery_created', 'outdoor_delivery', v_row.id::text,
    jsonb_build_object('shop_id', v_shop_id, 'total', v_total, 'business_date', v_date)
  );
  return jsonb_build_object(
    'delivery', to_jsonb(v_row),
    'items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.sort_order, i.id)
      from public.outdoor_delivery_items i where i.delivery_id = v_row.id
    ), '[]'::jsonb),
    'already_exists', false
  );
end;
$$;

create or replace function public.save_outdoor_payment(p_payment jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_id uuid;
  v_shop_id uuid;
  v_existing public.outdoor_payments%rowtype;
  v_date date;
  v_amount numeric(14, 2);
  v_method text;
  v_ref text;
  v_row public.outdoor_payments%rowtype;
begin
  if p_payment is null or jsonb_typeof(p_payment) <> 'object' then
    raise exception 'Payment data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_payment ->> 'id')::uuid;
    v_shop_id := (p_payment ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Payment id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Payment id or shop is missing.' using errcode = 'P0001';
  end if;

  select * into v_existing from public.outdoor_payments where id = v_id;
  if found then
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  if not exists (
    select 1 from public.outdoor_shops
    where id = v_shop_id and deleted_at is null
  ) then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;

  begin
    v_date := coalesce(
      nullif(p_payment ->> 'business_date', '')::date,
      (now() at time zone 'Africa/Addis_Ababa')::date
    );
    v_amount := round((p_payment ->> 'amount')::numeric, 2);
  exception when others then
    raise exception 'The payment date or amount is not valid.' using errcode = 'P0001';
  end;
  if v_amount is null or v_amount <= 0 then
    raise exception 'The amount must be more than zero.' using errcode = 'P0001';
  end if;
  v_method := trim(coalesce(p_payment ->> 'method', ''));
  if v_method not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;
  v_ref := nullif(trim(coalesce(p_payment ->> 'reference', '')), '');
  if v_ref is not null and length(v_ref) > 200 then
    raise exception 'The reference or note is too long.' using errcode = 'P0001';
  end if;

  insert into public.outdoor_payments (
    id, shop_id, business_date, amount, method, reference, created_by
  ) values (
    v_id, v_shop_id, v_date, v_amount, v_method, v_ref, v_uid
  ) returning * into v_row;

  perform public.log_audit(
    'outdoor.payment_created', 'outdoor_payment', v_row.id::text,
    jsonb_build_object('shop_id', v_shop_id, 'amount', v_amount, 'method', v_method)
  );
  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;
