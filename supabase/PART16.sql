revoke all on function public.stock_summary(uuid, date) from public, anon;

revoke all on function public.record_delivery(uuid, jsonb, text) from public, anon;

revoke all on function public.adjust_stock(uuid, uuid, text, numeric, text) from public, anon;

revoke all on function public.create_sale(jsonb) from public, anon;

grant execute on function public.stock_summary(uuid, date) to authenticated, service_role;

grant execute on function public.record_delivery(uuid, jsonb, text) to authenticated, service_role;

grant execute on function public.adjust_stock(uuid, uuid, text, numeric, text) to authenticated, service_role;

grant execute on function public.create_sale(jsonb) to authenticated, service_role;
