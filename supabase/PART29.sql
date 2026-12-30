-- ---------------------------------------------------------------------------
-- PART 29: RLS policies for soft delete, admin helpers and outdoor line validation
-- New migration only. Run after PART28. Safe to run again.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- RLS updates: deleted rows leave cashier selection and lists
-- ---------------------------------------------------------------------------
drop policy if exists shops_select on public.shops;
create policy shops_select on public.shops
  for select to authenticated
  using (
    public.is_admin()
    or (id = public.current_shop_id() and deleted_at is null)
  );

drop policy if exists categories_select on public.categories;
create policy categories_select on public.categories
  for select to authenticated
  using (
    public.is_admin()
    or (is_active and deleted_at is null and public.current_shop_id() is not null)
  );

drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (
      is_active
      and deleted_at is null
      and public.current_shop_id() is not null
      and exists (
        select 1 from public.categories c
        where c.id = products.category_id and c.deleted_at is null
      )
    )
  );

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select to authenticated
  using (
    public.is_admin()
    or (id = auth.uid() and public.is_active_user() and deleted_at is null)
  );

drop policy if exists sales_select on public.sales;
create policy sales_select on public.sales
  for select to authenticated
  using (
    public.is_admin()
    or (
      cashier_id = auth.uid()
      and shop_id = public.current_shop_id()
      and deleted_at is null
    )
  );

drop policy if exists money_entries_select on public.money_entries;
create policy money_entries_select on public.money_entries
  for select to authenticated
  using (
    public.is_admin()
    or (
      recorded_by = auth.uid()
      and shop_id = public.current_shop_id()
      and public.is_active_user()
      and deleted_at is null
    )
  );

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
create or replace function public.addis_noon(p_date date)
returns timestamptz
language sql
immutable
as $$
  select ((p_date + time '12:00') at time zone 'Africa/Addis_Ababa');
$$;

-- The admin may edit a money entry from the admin RPCs (which set the flag
-- inside the function only). Other roles still cannot change entries.
create or replace function public.guard_money_entries()
returns trigger
language plpgsql
as $$
begin
  if coalesce(current_setting('alfiya.money_void', true), '') <> 'on' then
    if tg_op = 'DELETE' then
      raise exception 'Money entries cannot be deleted.' using errcode = '42501';
    end if;
    raise exception 'Money entries cannot be changed. Void a wrong entry instead.'
      using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create or replace function public.require_admin()
returns uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Sign in again.' using errcode = '42501';
  end if;
  if not public.is_admin() then
    raise exception 'Only an admin can do this.' using errcode = '42501';
  end if;
  return v_uid;
end;
$$;

create or replace function public.write_history(
  p_entity text,
  p_entity_id uuid,
  p_action text,
  p_old jsonb,
  p_new jsonb,
  p_reason text default null
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
  v_name text;
begin
  select full_name into v_name from public.profiles where id = auth.uid();
  insert into public.record_history (
    entity_type, entity_id, action, old_values, new_values, reason,
    actor_id, actor_name
  ) values (
    p_entity, p_entity_id, p_action, p_old, p_new,
    nullif(trim(coalesce(p_reason, '')), ''), auth.uid(), coalesce(v_name, 'Admin')
  ) returning id into v_id;
  return v_id;
end;
$$;

-- Add a ledger row and change stock in one step. Internal helper.
create or replace function public.apply_stock_delta(
  p_shop_id uuid,
  p_product_id uuid,
  p_delta numeric,
  p_movement_type public.movement_type,
  p_ref_type text,
  p_ref_id uuid,
  p_note text,
  p_at timestamptz,
  p_actor uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before numeric(14, 3);
  v_after numeric(14, 3);
  v_name text;
begin
  if p_delta is null or p_delta = 0 then
    return;
  end if;
  insert into public.shop_stock (shop_id, product_id, quantity)
  values (p_shop_id, p_product_id, 0)
  on conflict (shop_id, product_id) do nothing;

  select quantity into v_before from public.shop_stock
    where shop_id = p_shop_id and product_id = p_product_id for update;
  v_after := v_before + p_delta;
  if v_after < 0 then
    select name into v_name from public.products where id = p_product_id;
    raise exception 'Not enough stock for %. This change needs % more.',
      coalesce(v_name, 'this price tag'),
      trim(to_char(-v_after, 'FM999999990.999'))
      using errcode = 'P0001';
  end if;

  update public.shop_stock
    set quantity = v_after, updated_at = now()
    where shop_id = p_shop_id and product_id = p_product_id;

  insert into public.stock_movements (
    shop_id, product_id, movement_type, quantity_change,
    quantity_before, quantity_after, reference_type, reference_id,
    note, created_by, created_at
  ) values (
    p_shop_id, p_product_id, p_movement_type, p_delta,
    v_before, v_after, p_ref_type, p_ref_id,
    p_note, p_actor, coalesce(p_at, now())
  );
end;
$$;

-- Validate outdoor delivery lines and return total + clean items array.
create or replace function public.outdoor_clean_items(p_items jsonb)
returns jsonb
language plpgsql
immutable
as $$
declare
  v_item jsonb;
  v_qty numeric(14, 3);
  v_price numeric(14, 2);
  v_tag text;
  v_cat text;
  v_unit text;
  v_product uuid;
  v_total numeric(14, 2) := 0;
  v_out jsonb := '[]'::jsonb;
  v_i integer := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one delivery line.' using errcode = 'P0001';
  end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    begin
      v_qty := round((v_item ->> 'quantity')::numeric, 3);
      v_price := round(coalesce(nullif(v_item ->> 'unit_price', '')::numeric, 0), 2);
      v_product := nullif(v_item ->> 'product_id', '')::uuid;
    exception when others then
      raise exception 'Some delivery lines are not valid.' using errcode = 'P0001';
    end;
    v_tag := trim(coalesce(v_item ->> 'price_tag', v_item ->> 'name', ''));
    v_cat := trim(coalesce(v_item ->> 'category_name', v_item ->> 'category', ''));
    v_unit := trim(coalesce(v_item ->> 'unit', 'piece'));
    if v_tag = '' then
      raise exception 'Choose or write the price tag for each line.' using errcode = 'P0001';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Each quantity must be more than zero.' using errcode = 'P0001';
    end if;
    if v_price is null or v_price < 0 then
      raise exception 'Each unit price must be zero or more.' using errcode = 'P0001';
    end if;
    if length(v_tag) > 120 then
      raise exception 'The price tag name is too long.' using errcode = 'P0001';
    end if;
    v_i := v_i + 1;
    v_total := v_total + round(v_qty * v_price, 2);
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'category_name', left(v_cat, 80),
      'product_id', v_product,
      'price_tag', v_tag,
      'unit', left(v_unit, 30),
      'quantity', v_qty,
      'unit_price', v_price,
      'line_total', round(v_qty * v_price, 2),
      'sort_order', v_i
    ));
  end loop;
  return jsonb_build_object('items', v_out, 'total', round(v_total, 2));
end;
$$;
