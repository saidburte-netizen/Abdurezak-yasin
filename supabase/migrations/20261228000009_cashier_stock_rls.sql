-- Cashiers need to read every active product so the stock tab can list
-- all of them (with zero when nothing is stocked yet).
drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated
  using (
    public.is_admin()
    or (is_active and public.current_shop_id() is not null)
  );

-- Fill stock is on by default for new cashiers.
alter table public.profiles alter column can_fill_stock set default true;
update public.profiles set can_fill_stock = true where shop_id is not null;
