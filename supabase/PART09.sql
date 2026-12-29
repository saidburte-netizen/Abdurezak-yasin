-- ---------------------------------------------------------------------------
-- request_void
-- ---------------------------------------------------------------------------
create or replace function public.request_void(
  p_sale_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_reason text := trim(coalesce(p_reason, ''));
  v_row public.void_requests%rowtype;
begin
  if not public.is_active_user() then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  select * into v_sale from public.sales where id = p_sale_id;
  if not found then
    raise exception 'This receipt was not found.' using errcode = 'P0001';
  end if;
  if v_sale.cashier_id <> v_uid then
    raise exception 'You can request a void only for your own receipt.' using errcode = '42501';
  end if;
  if v_sale.status <> 'completed' then
    raise exception 'This sale is already voided.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 500 then
    raise exception 'Write a reason with 3 to 500 characters.' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from public.void_requests
    where sale_id = p_sale_id and status = 'pending'
  ) then
    raise exception 'A void request for this receipt is already waiting for the admin.' using errcode = 'P0001';
  end if;

  insert into public.void_requests (sale_id, requested_by, reason)
  values (p_sale_id, v_uid, v_reason)
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;
