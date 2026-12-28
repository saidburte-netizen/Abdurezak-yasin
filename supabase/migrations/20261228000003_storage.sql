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
