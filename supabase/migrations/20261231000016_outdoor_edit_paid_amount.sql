-- Edit the total paid amount of an outdoor shop.
--
-- 1. An admin sets the total paid amount for one outdoor shop in one action.
-- 2. A higher amount adds one payment for the difference.
-- 3. A lower amount corrects the newest payments: it lowers their amount, or
--    soft deletes the payment when the whole amount is removed. Each change
--    is saved in History.
-- 4. Overview, statement and period report read the payments table, so they
--    all show the new paid amount.

create or replace function public.admin_set_outdoor_paid(
  p_shop_id uuid,
  p_amount numeric,
  p_method text default 'cash',
  p_business_date date default null,
  p_reference text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := public.require_admin();
  v_shop public.outdoor_shops%rowtype;
  v_current numeric(14, 2) := 0;
  v_target numeric(14, 2);
  v_diff numeric(14, 2);
  v_left numeric(14, 2);
  v_date date := coalesce(
    p_business_date, (now() at time zone 'Africa/Addis_Ababa')::date
  );
  v_method text := coalesce(nullif(trim(coalesce(p_method, '')), ''), 'cash');
  v_ref text := nullif(trim(coalesce(p_reference, '')), '');
  v_pay public.outdoor_payments%rowtype;
  v_row public.outdoor_payments%rowtype;
  v_note text;
  v_changes integer := 0;
begin
  if p_shop_id is null then
    raise exception 'Choose an outdoor shop.' using errcode = 'P0001';
  end if;
  select * into v_shop from public.outdoor_shops
    where id = p_shop_id and deleted_at is null;
  if not found then
    raise exception 'This outdoor shop was not found.' using errcode = 'P0001';
  end if;
  begin
    v_target := round(p_amount::numeric, 2);
  exception when others then
    raise exception 'Enter a valid paid amount.' using errcode = 'P0001';
  end;
  if v_target is null then
    raise exception 'Enter the paid amount.' using errcode = 'P0001';
  end if;
  if v_target < 0 then
    raise exception 'The paid amount cannot be negative.' using errcode = 'P0001';
  end if;
  if v_target > 99999999 then
    raise exception 'The paid amount is too big.' using errcode = 'P0001';
  end if;
  if v_method not in ('cash', 'bank', 'telebirr') then
    raise exception 'Choose Cash, Bank or Telebirr.' using errcode = 'P0001';
  end if;
  if v_ref is not null and length(v_ref) > 200 then
    raise exception 'The reference or note is too long.' using errcode = 'P0001';
  end if;

  select coalesce(sum(amount), 0) into v_current
    from public.outdoor_payments
    where shop_id = p_shop_id and deleted_at is null;
  v_current := round(v_current, 2);
  v_diff := round(v_target - v_current, 2);
  if v_diff = 0 then
    return jsonb_build_object(
      'shop_id', p_shop_id, 'paid', v_current, 'changed', 0
    );
  end if;

  v_note := 'Paid amount changed from '
    || trim(to_char(v_current, 'FM999999990.00')) || ' to '
    || trim(to_char(v_target, 'FM999999990.00'));

  if v_diff > 0 then
    insert into public.outdoor_payments (
      id, shop_id, business_date, amount, method, reference, created_by
    ) values (
      gen_random_uuid(), p_shop_id, v_date, v_diff, v_method,
      coalesce(v_ref, 'Paid amount correction'), v_uid
    ) returning * into v_row;
    perform public.write_history(
      'outdoor_payment', v_row.id, 'edit', null, to_jsonb(v_row), v_note
    );
    v_changes := 1;
  else
    v_left := round(-v_diff, 2);
    while v_left > 0 loop
      select * into v_pay from public.outdoor_payments
        where shop_id = p_shop_id and deleted_at is null
        order by business_date desc, created_at desc, id desc
        limit 1
        for update;
      exit when not found;
      if v_pay.amount <= v_left then
        v_left := round(v_left - v_pay.amount, 2);
        update public.outdoor_payments set
          deleted_at = now(),
          deleted_by = v_uid,
          delete_reason = 'Paid amount corrected',
          updated_at = now()
        where id = v_pay.id
        returning * into v_row;
        perform public.write_history(
          'outdoor_payment', v_pay.id, 'delete',
          to_jsonb(v_pay), to_jsonb(v_row), v_note
        );
      else
        update public.outdoor_payments set
          amount = round(v_pay.amount - v_left, 2),
          updated_at = now()
        where id = v_pay.id
        returning * into v_row;
        v_left := 0;
        perform public.write_history(
          'outdoor_payment', v_pay.id, 'edit',
          to_jsonb(v_pay), to_jsonb(v_row), v_note
        );
      end if;
      v_changes := v_changes + 1;
    end loop;
  end if;

  if v_changes = 0 then
    raise exception 'The paid amount could not be changed.' using errcode = 'P0001';
  end if;

  perform public.log_audit(
    'outdoor.paid_amount_changed', 'outdoor_shop', p_shop_id::text,
    jsonb_build_object(
      'old_paid', v_current, 'new_paid', v_target, 'changes', v_changes
    )
  );
  select coalesce(sum(amount), 0) into v_current
    from public.outdoor_payments
    where shop_id = p_shop_id and deleted_at is null;
  return jsonb_build_object(
    'shop_id', p_shop_id, 'paid', round(v_current, 2), 'changed', v_changes
  );
end;
$$;

revoke all on function public.admin_set_outdoor_paid(uuid, numeric, text, date, text)
  from public, anon;
grant execute on function public.admin_set_outdoor_paid(uuid, numeric, text, date, text)
  to authenticated, service_role;
