-- ---------------------------------------------------------------------------
-- review_void_request
-- ---------------------------------------------------------------------------
create or replace function public.review_void_request(
  p_request_id uuid,
  p_approve boolean,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_req public.void_requests%rowtype;
  v_sale public.sales%rowtype;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_item public.sale_items%rowtype;
  v_before numeric(14, 3);
  v_after numeric(14, 3);
begin
  if not public.is_admin() then
    raise exception 'Only an admin can approve or reject a void.' using errcode = '42501';
  end if;

  select * into v_req from public.void_requests
    where id = p_request_id for update;
  if not found then
    raise exception 'This void request was not found.' using errcode = 'P0001';
  end if;
  if v_req.status <> 'pending' then
    raise exception 'This void request was already reviewed.' using errcode = 'P0001';
  end if;

  select * into v_sale from public.sales where id = v_req.sale_id for update;

  if coalesce(p_approve, false) then
    if v_sale.status <> 'completed' then
      raise exception 'This sale is already voided.' using errcode = 'P0001';
    end if;

    -- Restore stock in product order. Each restore is a ledger row.
    for v_item in
      select * from public.sale_items
      where sale_id = v_sale.id
      order by product_id
    loop
      insert into public.shop_stock (shop_id, product_id, quantity)
      values (v_sale.shop_id, v_item.product_id, 0)
      on conflict (shop_id, product_id) do nothing;

      select quantity into v_before from public.shop_stock
        where shop_id = v_sale.shop_id and product_id = v_item.product_id
        for update;
      v_after := v_before + v_item.quantity;

      update public.shop_stock
        set quantity = v_after, updated_at = now()
        where shop_id = v_sale.shop_id and product_id = v_item.product_id;

      insert into public.stock_movements (
        shop_id, product_id, movement_type, quantity_change,
        quantity_before, quantity_after, reference_type, reference_id,
        note, created_by
      ) values (
        v_sale.shop_id, v_item.product_id, 'void', v_item.quantity,
        v_before, v_after, 'sale', v_sale.id,
        'Void ' || v_sale.receipt_number, v_uid
      );
    end loop;

    update public.sales
      set status = 'voided', voided_at = now(),
          voided_by = v_uid, void_reason = v_req.reason
      where id = v_sale.id
      returning * into v_sale;

    update public.void_requests
      set status = 'approved', reviewed_by = v_uid,
          reviewed_at = now(), review_note = v_note
      where id = v_req.id
      returning * into v_req;

    perform public.log_audit(
      'void.approved',
      'sale',
      v_sale.id::text,
      jsonb_build_object(
        'receipt', v_sale.receipt_number, 'reason', v_req.reason,
        'note', v_note, 'total', v_sale.total
      )
    );
  else
    update public.void_requests
      set status = 'rejected', reviewed_by = v_uid,
          reviewed_at = now(), review_note = v_note
      where id = v_req.id
      returning * into v_req;

    perform public.log_audit(
      'void.rejected',
      'sale',
      v_sale.id::text,
      jsonb_build_object(
        'receipt', v_sale.receipt_number, 'reason', v_req.reason,
        'note', v_note
      )
    );
  end if;

  return jsonb_build_object('request', to_jsonb(v_req), 'sale', to_jsonb(v_sale));
end;
$$;

-- ---------------------------------------------------------------------------
-- Offline sync conflicts
-- ---------------------------------------------------------------------------
create or replace function public.report_sync_conflict(
  p_sale_id uuid,
  p_shop_id uuid,
  p_payload jsonb,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles%rowtype;
  v_row public.sync_conflicts%rowtype;
  v_reason text := left(coalesce(nullif(trim(coalesce(p_reason, '')), ''), 'Sync failed.'), 500);
begin
  select * into v_profile from public.profiles where id = v_uid and is_active;
  if not found then
    raise exception 'Your account is not active. Sign in again.' using errcode = 'P0001';
  end if;

  if v_profile.role = 'cashier' and v_profile.shop_id is distinct from p_shop_id then
    raise exception 'You can report only for your own shop.' using errcode = '42501';
  end if;

  if not exists (select 1 from public.shops where id = p_shop_id) then
    raise exception 'This shop was not found.' using errcode = 'P0001';
  end if;

  select * into v_row from public.sync_conflicts where sale_id = p_sale_id;
  if found then
    return to_jsonb(v_row);
  end if;

  insert into public.sync_conflicts (sale_id, shop_id, cashier_id, payload, reason)
  values (p_sale_id, p_shop_id, v_uid, coalesce(p_payload, '{}'::jsonb), v_reason)
  returning * into v_row;

  perform public.log_audit(
    'sync.conflict',
    'sale',
    p_sale_id::text,
    jsonb_build_object('reason', v_reason, 'shop_id', p_shop_id)
  );

  return to_jsonb(v_row);
end;
$$;

create or replace function public.resolve_sync_conflict(
  p_conflict_id uuid,
  p_dismiss boolean default false,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.sync_conflicts%rowtype;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  if not public.is_admin() then
    raise exception 'Only an admin can resolve a sync conflict.' using errcode = '42501';
  end if;

  select * into v_row from public.sync_conflicts
    where id = p_conflict_id for update;
  if not found then
    raise exception 'This conflict was not found.' using errcode = 'P0001';
  end if;
  if v_row.status <> 'open' then
    raise exception 'This conflict is already closed.' using errcode = 'P0001';
  end if;

  update public.sync_conflicts
    set status = case when coalesce(p_dismiss, false) then 'dismissed' else 'resolved' end,
        resolved_by = auth.uid(),
        resolved_at = now(),
        resolution_note = v_note
    where id = v_row.id
    returning * into v_row;

  perform public.log_audit(
    'sync.' || v_row.status,
    'sale',
    v_row.sale_id::text,
    jsonb_build_object('note', v_note, 'conflict_id', v_row.id)
  );

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.create_sale(jsonb) from public, anon;

revoke all on function public.request_void(uuid, text) from public, anon;

revoke all on function public.review_void_request(uuid, boolean, text) from public, anon;
