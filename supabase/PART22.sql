-- ---------------------------------------------------------------------------
-- record_money_entry: save an expense or extra income entry.
-- The id comes from the client (UUID), so an offline retry never duplicates.
-- ---------------------------------------------------------------------------
create or replace function public.record_money_entry(p_entry jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_id uuid;
  v_shop_id uuid;
  v_existing public.money_entries%rowtype;
  v_type text;
  v_amount numeric(14, 2);
  v_reason text;
  v_paid_by text;
  v_at timestamptz;
  v_date date;
  v_row public.money_entries%rowtype;
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if p_entry is null or jsonb_typeof(p_entry) <> 'object' then
    raise exception 'Entry data is missing.' using errcode = 'P0001';
  end if;
  begin
    v_id := (p_entry ->> 'id')::uuid;
    v_shop_id := (p_entry ->> 'shop_id')::uuid;
  exception when others then
    raise exception 'Entry id or shop is not valid.' using errcode = 'P0001';
  end;
  if v_id is null or v_shop_id is null then
    raise exception 'Entry id or shop is missing.' using errcode = 'P0001';
  end if;

  -- Idempotent retry: the same id never creates a second entry.
  select * into v_existing from public.money_entries where id = v_id;
  if found then
    if v_existing.recorded_by <> v_uid and not public.is_admin() then
      raise exception 'This entry belongs to another user.' using errcode = '42501';
    end if;
    return to_jsonb(v_existing) || jsonb_build_object('already_exists', true);
  end if;

  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from v_shop_id then
    raise exception 'You can record money only for your own shop.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.shops where id = v_shop_id and is_active) then
    raise exception 'This shop is not active.' using errcode = 'P0001';
  end if;

  v_type := trim(coalesce(p_entry ->> 'entry_type', ''));
  if v_type not in ('expense', 'income') then
    raise exception 'Choose expense or income.' using errcode = 'P0001';
  end if;

  begin
    v_amount := round((p_entry ->> 'amount')::numeric, 2);
  exception when others then
    raise exception 'Enter a valid amount.' using errcode = 'P0001';
  end;
  if v_amount is null or v_amount <= 0 then
    raise exception 'The amount must be more than zero.' using errcode = 'P0001';
  end if;

  v_reason := trim(coalesce(p_entry ->> 'reason', ''));
  if v_reason = '' then
    raise exception 'Write a reason.' using errcode = 'P0001';
  end if;
  if length(v_reason) > 300 then
    raise exception 'The reason must be 300 characters or less.' using errcode = 'P0001';
  end if;

  v_paid_by := trim(coalesce(p_entry ->> 'paid_by', ''));
  if v_paid_by not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;

  -- The server records the time. Offline entries keep the time they were
  -- made (up to 30 days old). The business date follows Addis Ababa.
  begin
    v_at := coalesce(nullif(p_entry ->> 'recorded_at', '')::timestamptz, now());
  exception when others then
    v_at := now();
  end;
  if v_at > now() + interval '5 minutes' then
    v_at := now();
  end if;
  if v_at < now() - interval '30 days' then
    v_at := now();
  end if;
  v_date := (v_at at time zone 'Africa/Addis_Ababa')::date;

  insert into public.money_entries (
    id, shop_id, recorded_by, entry_type, amount, reason, paid_by,
    business_date, recorded_at
  ) values (
    v_id, v_shop_id, v_uid, v_type, v_amount, v_reason, v_paid_by,
    v_date, v_at
  )
  returning * into v_row;

  perform public.log_audit(
    'money.' || v_type,
    'money_entry',
    v_row.id::text,
    jsonb_build_object(
      'shop_id', v_shop_id, 'amount', v_amount, 'paid_by', v_paid_by,
      'reason', v_reason, 'recorded_at', v_at
    )
  );

  return to_jsonb(v_row) || jsonb_build_object('already_exists', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- void_money_entry: an admin voids a wrong entry with a reason.
-- The entry stays visible and is marked VOIDED.
-- ---------------------------------------------------------------------------
create or replace function public.void_money_entry(
  p_entry_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.money_entries%rowtype;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if not public.is_admin() then
    raise exception 'Only an admin can void a money entry.' using errcode = '42501';
  end if;
  if p_entry_id is null then
    raise exception 'The entry is missing.' using errcode = 'P0001';
  end if;

  select * into v_row from public.money_entries
    where id = p_entry_id for update;
  if not found then
    raise exception 'This entry was not found.' using errcode = 'P0001';
  end if;
  if v_row.status <> 'active' then
    raise exception 'This entry is already voided.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then
    raise exception 'Write a void reason with 3 to 300 characters.' using errcode = 'P0001';
  end if;

  perform set_config('alfiya.money_void', 'on', true);
  update public.money_entries
    set status = 'voided', voided_at = now(),
        voided_by = auth.uid(), void_reason = v_reason
    where id = v_row.id
    returning * into v_row;
  perform set_config('alfiya.money_void', '', true);

  perform public.log_audit(
    'money.voided',
    'money_entry',
    v_row.id::text,
    jsonb_build_object(
      'shop_id', v_row.shop_id, 'entry_type', v_row.entry_type,
      'amount', v_row.amount, 'reason', v_reason
    )
  );

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.record_money_entry(jsonb) from public, anon;
revoke all on function public.void_money_entry(uuid, text) from public, anon;
grant execute on function public.record_money_entry(jsonb) to authenticated, service_role;
grant execute on function public.void_money_entry(uuid, text) to authenticated, service_role;
