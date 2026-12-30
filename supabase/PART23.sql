-- ---------------------------------------------------------------------------
-- Backfill old sales: build the receipt snapshot from the stored data.
-- Settings, shop name/address/phone and cashier name are taken as they are
-- now, because the old values at the time of sale are not stored.
-- ---------------------------------------------------------------------------
update public.sales s
set receipt_snapshot = jsonb_build_object(
  'brand_name', coalesce(nullif(trim(st.brand_name), ''), 'Alfiya'),
  'logo_url', st.logo_url,
  'address', st.address,
  'phone', st.phone,
  'tin', st.tin,
  'receipt_footer', st.receipt_footer,
  'currency', st.currency,
  'tax_enabled', st.tax_enabled,
  'tax_rate', st.tax_rate,
  'shop_name', sh.name,
  'shop_address', sh.address,
  'shop_phone', sh.phone,
  'cashier_name', coalesce(pr.full_name, ''),
  'receipt_number', s.receipt_number,
  'created_at', s.created_at,
  'business_date', s.business_date,
  'payment_method', s.payment_method,
  'payment_reference', s.payment_reference,
  'payment_photo_path', s.payment_photo_path,
  'subtotal', s.subtotal,
  'discount_amount', s.discount_amount,
  'tax_amount', s.tax_amount,
  'total', s.total,
  'cash_received', s.cash_received,
  'change_amount', s.change_amount,
  'lines', coalesce((
    select jsonb_agg(jsonb_build_object(
      'product_id', si.product_id,
      'name', si.product_name,
      'category_name', si.category_name,
      'unit', si.unit,
      'quantity', si.quantity,
      'unit_price', si.unit_price,
      'line_total', si.line_total
    ) order by si.created_at, si.id)
    from public.sale_items si
    where si.sale_id = s.id
  ), '[]'::jsonb),
  'backfilled', true
)
from public.settings st, public.shops sh, public.profiles pr
where s.receipt_snapshot is null
  and st.id = 1
  and sh.id = s.shop_id
  and pr.id = s.cashier_id;
