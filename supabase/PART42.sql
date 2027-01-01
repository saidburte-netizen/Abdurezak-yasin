-- Transfer receipt photo: make sure the private bucket, every storage policy
-- and the admin delete function are in place on the live database.
--
-- * Cashiers and admins can upload, read and delete photos in their own folder.
-- * The admin can read and delete any payment photo.
-- * A cashier can remove a photo that is not kept on a sale (changed or
--   removed before the sale is saved).
-- * Admin receipt photo delete stays available from the app receipt screen.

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

drop policy if exists "Cashiers delete own payment proof" on storage.objects;
create policy "Cashiers delete own payment proof"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'payment-proofs'
    and public.is_active_user()
    and split_part(name, '/', 1) = auth.uid()::text
  );

drop policy if exists "Admins delete payment proof" on storage.objects;
create policy "Admins delete payment proof"
  on storage.objects for delete to authenticated
  using (bucket_id = 'payment-proofs' and public.is_admin());

alter table public.sales drop constraint if exists sales_payment_reference_check;

create or replace function public.admin_delete_sale_payment_photo(p_sale_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sale public.sales%rowtype;
begin
  perform public.require_admin();
  select * into v_sale from public.sales where id = p_sale_id for update;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  update public.sales set
    payment_photo_path = null,
    receipt_snapshot = case
      when receipt_snapshot is null then null
      else jsonb_set(receipt_snapshot, '{payment_photo_path}', 'null'::jsonb, true)
    end
  where id = p_sale_id
  returning * into v_sale;

  perform public.log_audit(
    'sale.payment_photo_deleted', 'sale', p_sale_id::text, '{}'::jsonb
  );
  return to_jsonb(v_sale);
end;
$$;

revoke all on function public.admin_delete_sale_payment_photo(uuid) from public, anon;
grant execute on function public.admin_delete_sale_payment_photo(uuid) to authenticated, service_role;
