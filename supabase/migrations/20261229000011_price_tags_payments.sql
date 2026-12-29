-- Price tags and payment proof (redesign push 2).
--
-- * The products table stays in place and holds price tags: one row per
--   category + price (for example "Bread 20 ETB"). Stock stays per shop and
--   price tag in shop_stock.
-- * Payment can be Cash or Transfer (Bank / Telebirr). A transfer needs a
--   reference number or a photo kept in the private payment-proofs bucket.
-- * stock_summary also returns the category name so stock views can group by
--   category and price tag.
-- * User-facing messages say "price tag" instead of "product".

-- ---------------------------------------------------------------------------
-- Payment proof photo on sales
-- ---------------------------------------------------------------------------
alter table public.sales add column if not exists payment_photo_path text;

alter table public.sales drop constraint if exists sales_payment_reference_check;
alter table public.sales drop constraint if exists sales_check;
alter table public.sales add constraint sales_payment_reference_check check (
  (payment_method = 'cash')
  or (payment_reference is not null and length(trim(payment_reference)) > 0)
  or (
    payment_photo_path is not null
    and length(trim(payment_photo_path)) > 0
  )
);

-- ---------------------------------------------------------------------------
-- Private bucket for payment photos
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('payment-proofs', 'payment-proofs', false, 5242880,
   array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists "Cashiers upload payment proof" on storage.objects;
create policy "Cashiers upload payment proof"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'payment-proofs'
    and public.is_active_user()
    and split_part(name, '/', 1) = auth.uid()::text
  );

drop policy if exists "Payment proof read" on storage.objects;
create policy "Payment proof read"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'payment-proofs'
    and (
      public.is_admin()
      or split_part(name, '/', 1) = auth.uid()::text
    )
  );

-- ---------------------------------------------------------------------------
-- stock_summary: add category_name
-- ---------------------------------------------------------------------------
drop function if exists public.stock_summary(uuid, date);

create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
  category_name text,
  unit text,
  price numeric,
  carried_over numeric,
  delivered numeric,
  sold numeric,
  voided numeric,
  returned numeric,
  damaged numeric,
  adjusted numeric,
  remaining numeric,
  filled_by text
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
      m.created_by,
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
      coalesce(sum(case when mv.bdate = v_date and mv.movement_type = 'adjustment' then mv.quantity_change end), 0) as adjusted,
      coalesce((
        select string_agg(distinct pr.full_name, ', ' order by pr.full_name)
        from mv d
        join public.profiles pr on pr.id = d.created_by
        where d.product_id = s.product_id
          and d.bdate = v_date
          and d.movement_type = 'delivery'
      ), '') as filled_by
    from scope s
    left join mv on mv.product_id = s.product_id
    group by s.product_id
  )
  select
    s.product_id,
    p.name,
    p.category_id,
    c.name,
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
      - a.returned - a.damaged + a.adjusted as remaining,
    a.filled_by
  from scope s
  join public.products p on p.id = s.product_id
  join public.categories c on c.id = p.category_id
  join agg a on a.product_id = s.product_id
  order by c.sort_order, c.name, p.price, p.name;
end;
$$;

-- ---------------------------------------------------------------------------
-- record_delivery (same rules, "price tag" wording)
-- ---------------------------------------------------------------------------
create or replace function public.record_delivery(
  p_shop_id uuid,
  p_items jsonb,
  p_note text default null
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
  v_qty numeric(14, 3);
  v_ids uuid[] := '{}';
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_count integer := 0;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id and is_active) then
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
      select 1 from public.products where id = v_product_id and is_active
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

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'quantity')::numeric(14, 3);

    select quantity into v_before from public.shop_stock
      where shop_id = p_shop_id and product_id = v_product_id
      for update;
    v_after := v_before + v_qty;

    update public.shop_stock
      set quantity = v_after, updated_at = now()
      where shop_id = p_shop_id and product_id = v_product_id;

    insert into public.stock_movements (
      shop_id, product_id, movement_type, quantity_change,
      quantity_before, quantity_after, reference_type, reference_id,
      note, created_by
    ) values (
      p_shop_id, v_product_id, 'delivery', v_qty,
      v_before, v_after, 'delivery', null,
      v_note, v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform public.log_audit(
    'stock.delivery',
    'shop',
    p_shop_id::text,
    jsonb_build_object('items', p_items, 'note', v_note, 'lines', v_count)
  );

  return jsonb_build_object(
    'shop_id', p_shop_id,
    'lines', v_count,
    'recorded_at', now()
  );
end;
$$;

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

-- ---------------------------------------------------------------------------
-- create_sale: payment reference OR photo, "price tag" wording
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

  insert into public.sales (
    id, receipt_number, shop_id, cashier_id, status,
    subtotal, discount_amount, tax_amount, total,
    payment_method, payment_reference, payment_photo_path,
    cash_received, change_amount,
    business_date, created_at
  ) values (
    v_sale_id, v_receipt, v_shop_id, v_uid, 'completed',
    v_subtotal, v_discount, v_tax, v_total,
    v_method, v_reference, v_photo,
    v_cash_received, v_change,
    v_business_date, v_sold_at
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

revoke all on function public.stock_summary(uuid, date) from public, anon;
revoke all on function public.record_delivery(uuid, jsonb, text) from public, anon;
revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;
revoke all on function public.create_sale(jsonb) from public, anon;

grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;
grant execute on function public.record_delivery(uuid, jsonb, text) to authenticated, service_role;
grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;
grant execute on function public.create_sale(jsonb) to authenticated, service_role;
