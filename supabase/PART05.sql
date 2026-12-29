create policy audit_log_insert on public.audit_log
  for insert to authenticated
  with check (public.is_admin() and actor_id = auth.uid());

-- Realtime ------------------------------------------------------------------
alter publication supabase_realtime add table public.profiles;

alter publication supabase_realtime add table public.sales;

alter publication supabase_realtime add table public.shop_stock;

alter publication supabase_realtime add table public.void_requests;

alter publication supabase_realtime add table public.products;

-- ============================================================
-- FILE: supabase/migrations/20261228000003_storage.sql
-- ============================================================
-- Storage buckets and rules.
-- product-images: product photos, public read, admin write.
-- branding: brand logo, public read, admin write.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('product-images', 'product-images', true, 5242880,
   array['image/png', 'image/jpeg', 'image/webp']),
  ('branding', 'branding', true, 5242880,
   array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

create policy "Admins can upload product images"
  on storage.objects for insert to authenticated
  with check (bucket_id in ('product-images', 'branding') and public.is_admin());

create policy "Admins can update product images"
  on storage.objects for update to authenticated
  using (bucket_id in ('product-images', 'branding') and public.is_admin())
  with check (bucket_id in ('product-images', 'branding') and public.is_admin());

create policy "Admins can delete product images"
  on storage.objects for delete to authenticated
  using (bucket_id in ('product-images', 'branding') and public.is_admin());

-- ============================================================
-- FILE: supabase/migrations/20261228000004_stock_functions.sql
-- ============================================================
-- Stock ledger functions (Phase 2).
--
-- Writes to shop_stock and stock_movements go only through these security
-- definer functions. Every change writes a ledger row with user and time.
--
--   record_delivery(shop, items, note)       admin, or cashier with can_fill_stock
--   adjust_stock(shop, product, type, qty)   admin only (return, damage, adjustment)
--   stock_summary(shop, date)                admin, or cashier of that shop
--
-- stock_summary shows, per product and business day (Africa/Addis_Ababa):
-- carried over (opening), delivered, sold, voided, returned, damaged,
-- adjusted and remaining.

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
  v_product public.products%rowtype;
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
    raise exception 'Add at least one product.' using errcode = 'P0001';
  end if;

  -- First pass: validate every line and collect the product ids.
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
      raise exception 'Each product can appear only once in a delivery.' using errcode = 'P0001';
    end if;
    if not exists (
      select 1 from public.products where id = v_product_id and is_active
    ) then
      raise exception 'A product in this delivery is not active.' using errcode = 'P0001';
    end if;
    v_ids := array_append(v_ids, v_product_id);
  end loop;

  -- Lock the stock rows in a stable order so two deliveries never deadlock.
  insert into public.shop_stock (shop_id, product_id, quantity)
  select p_shop_id, x, 0 from unnest(v_ids) as x
  on conflict (shop_id, product_id) do nothing;

  perform 1 from public.shop_stock
    where shop_id = p_shop_id and product_id = any(v_ids)
    order by product_id
    for update;

  -- Second pass: add the quantity and write the ledger rows.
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
