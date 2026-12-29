create or replace function public.stock_summary(
  p_shop_id uuid,
  p_date date default null
)
returns table (
  product_id uuid,
  product_name text,
  category_id uuid,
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
  join agg a on a.product_id = s.product_id
  order by p.name;
end;
$$;

revoke all on function public.stock_summary(uuid, date) from public, anon;

grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;

-- ============================================================
-- FILE: supabase/migrations/20261229000011_price_tags_payments.sql
-- ============================================================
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
