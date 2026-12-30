// Database check for the Alfiya migrations.
// Runs on PGlite (Postgres in WebAssembly) with small Supabase stubs.
// Usage: npm ci --prefix tools && node tools/db_test.mjs
import { PGlite } from '@electric-sql/pglite';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const DIR = fileURLToPath(new URL('../supabase/migrations/', import.meta.url));
const db = new PGlite();
let passed = 0;
let failed = 0;

function ok(cond, name) {
  if (cond) { passed++; console.log('ok -', name); }
  else { failed++; console.log('FAIL -', name); }
}
async function expectError(sql, pattern, name) {
  try {
    await db.exec(sql);
    failed++; console.log('FAIL -', name, '(no error)');
  } catch (e) {
    if (pattern.test(String(e.message))) { passed++; console.log('ok -', name); }
    else { failed++; console.log('FAIL -', name, '->', e.message); }
  }
}
async function asUser(id, fn) {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${id}', false); select set_config('request.jwt.claim.role', 'authenticated', false); set role authenticated;`);
  try { return await fn(); } finally { await db.exec('reset role;'); }
}

await db.exec(`
  create role anon nologin;
  create role authenticated nologin;
  create role service_role nologin bypassrls;
  create schema auth;
  create table auth.users (
    id uuid primary key default gen_random_uuid(),
    email text unique not null,
    raw_user_meta_data jsonb not null default '{}'::jsonb
  );
  create function auth.uid() returns uuid language sql stable as $$
    select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
  $$;
  create function auth.role() returns text language sql stable as $$
    select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), current_user)
  $$;
  grant usage on schema auth to anon, authenticated, service_role;
  grant execute on function auth.uid(), auth.role() to anon, authenticated, service_role;
  create publication supabase_realtime;
  create schema storage;
  create table storage.buckets (
    id text primary key, name text, public boolean,
    file_size_limit bigint, allowed_mime_types text[]
  );
  create table storage.objects (id bigserial primary key, bucket_id text, name text);
  alter table storage.objects enable row level security;
  grant usage on schema storage to authenticated;
  grant select, insert, update, delete on storage.objects to authenticated;
  grant usage, select on all sequences in schema storage to authenticated;
  grant select on storage.buckets to authenticated;
`);

const files = fs.readdirSync(DIR).sort();
for (const f of files) {
  let sql = fs.readFileSync(DIR + f, 'utf8');
  sql = sql.replace('create extension if not exists pgcrypto;', '-- pgcrypto skipped in PGlite');
  try {
    await db.exec(sql);
    console.log('migration applied:', f);
  } catch (e) {
    console.log('MIGRATION FAILED:', f, '\n', e.message);
    process.exit(1);
  }
}


const ADMIN = '11111111-1111-4111-8111-111111111111';
const CASH1 = '22222222-2222-4222-8222-222222222222';
const CASH2 = '33333333-3333-4333-8333-333333333333';
const SHOP1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const SHOP2 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const PROD1 = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const PROD2 = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';

await db.exec(`
  insert into auth.users (id, email, raw_user_meta_data) values
    ('${ADMIN}', 'admin@alfiya.et', '{"full_name":"Alfiya Admin"}'),
    ('${CASH1}', 'sara@alfiya.et', '{"full_name":"Sara"}'),
    ('${CASH2}', 'hanna@alfiya.et', '{"full_name":"Hanna"}');
`);
ok((await db.query(`select count(*)::int as n from public.profiles`)).rows[0].n === 3,
  'auth trigger creates a profile for each user');
ok((await db.query(`select role from public.profiles where id='${CASH1}'`)).rows[0].role === 'cashier',
  'new profiles default to cashier');

await db.exec(`update public.profiles set role='admin' where id='${ADMIN}';`);
ok((await db.query(`select count(*)::int as n from public.categories`)).rows[0].n === 2,
  'Bread and Cake categories are seeded');
ok((await db.query(`select count(*)::int as n from public.settings`)).rows[0].n === 1,
  'settings row seeded');

await db.exec(`set role service_role;`);
await db.exec(`
  insert into public.shops (id, name, address, phone) values
    ('${SHOP1}', 'Main shop', 'Merkato', '0911000000'),
    ('${SHOP2}', 'Branch 2', 'Bole', '0911000001');
  update public.profiles set shop_id='${SHOP1}', can_reprint=true where id='${CASH1}';
  update public.profiles set shop_id='${SHOP2}' where id='${CASH2}';
  insert into public.products (id, category_id, name, price, unit, low_stock_level)
    select '${PROD1}', id, 'White bread', 12.50, 'loaf', 5 from public.categories where name='Bread';
  insert into public.products (id, category_id, name, price, unit, low_stock_level)
    select '${PROD2}', id, 'Chocolate cake', 250.00, 'piece', 2 from public.categories where name='Cake';
  insert into public.shop_stock (shop_id, product_id, quantity) values
    ('${SHOP1}', '${PROD1}', 40), ('${SHOP1}', '${PROD2}', 3), ('${SHOP2}', '${PROD1}', 20);
`);
await db.exec(`reset role;`);

await asUser(ADMIN, async () => {
  ok((await db.query(`select count(*)::int as n from public.shops`)).rows[0].n === 2,
    'admin reads all shops');
  ok((await db.query(`select count(*)::int as n from public.profiles`)).rows[0].n === 3,
    'admin reads all profiles');
  await db.exec(`insert into public.categories (name, sort_order) values ('Pastry', 3)`);
  ok(true, 'admin can add a category');
  await db.exec(`update public.products set price = 15.00 where id='${PROD1}'`);
  const hist = await db.query(`select old_price, new_price from public.price_history where product_id='${PROD1}'`);
  ok(hist.rows.length === 1 && Number(hist.rows[0].old_price) === 12.5 && Number(hist.rows[0].new_price) === 15,
    'price change writes price history automatically');
  await db.exec(`insert into public.audit_log (actor_id, action, entity_type, entity_id) values ('${ADMIN}', 'test', 'test', 'x')`);
  ok(true, 'admin can write audit log as self');
  await expectError(
    `insert into public.audit_log (actor_id, action, entity_type, entity_id) values ('${CASH1}', 'fake', 'test', 'x')`,
    /row-level security/i,
    'admin cannot write audit rows as another user');
  const roleChange = await db.query(`update public.profiles set role='admin' where id='${CASH1}' returning id`);
  ok(roleChange.rows.length === 0, 'admin app user cannot change roles directly');
  const after = await db.query(`select role from public.profiles where id='${CASH1}'`);
  ok(after.rows[0].role === 'cashier', 'role stays cashier after blocked attempt');
});

await asUser(CASH1, async () => {
  const profiles = await db.query(`select id from public.profiles`);
  ok(profiles.rows.length === 1 && profiles.rows[0].id === CASH1, 'cashier reads only own profile');
  const shops = await db.query(`select id from public.shops`);
  ok(shops.rows.length === 1 && shops.rows[0].id === SHOP1, 'cashier reads only own shop');
  const stock = await db.query(`select shop_id from public.shop_stock order by shop_id`);
  ok(stock.rows.length === 2 && stock.rows.every((r) => r.shop_id === SHOP1),
    'cashier reads only own shop stock');
  const products = await db.query(`select id from public.products order by name`);
  ok(products.rows.length === 2, 'cashier sees products stocked in own shop');
  const other = await db.query(`select id from public.profiles where id='${CASH2}'`);
  ok(other.rows.length === 0, 'cashier cannot read another cashier profile');

  await expectError(`insert into public.products (category_id, name, price, unit) select id, 'Hack', 1, 'x' from public.categories limit 1`,
    /row-level security/i, 'cashier cannot insert products');
  const updProduct = await db.query(`update public.products set price = 0 returning id`);
  ok(updProduct.rows.length === 0, 'cashier cannot update products');
  ok(Number((await db.query(`select price from public.products where id='${PROD1}'`)).rows[0].price) === 15,
    'product price unchanged after cashier update attempt');
  const updStock = await db.query(`update public.shop_stock set quantity = 9999 returning shop_id`);
  ok(updStock.rows.length === 0, 'cashier cannot update stock directly');
  ok(Number((await db.query(`select quantity from public.shop_stock where shop_id='${SHOP1}' and product_id='${PROD1}'`)).rows[0].quantity) === 40,
    'stock quantity unchanged after cashier update attempt');
  await expectError(`insert into public.shop_stock (shop_id, product_id, quantity) values ('${SHOP1}', '${PROD1}', 9999)`,
    /row-level security/i, 'cashier cannot insert stock directly');
  await expectError(`insert into public.sales (id, receipt_number, shop_id, cashier_id, subtotal, total, payment_method, business_date)
      values (gen_random_uuid(), 'R-1', '${SHOP1}', '${CASH1}', 10, 10, 'cash', current_date)`,
    /row-level security/i, 'cashier cannot insert sales directly (RPC only)');
  ok((await db.query(`select * from public.audit_log`)).rows.length === 0,
    'cashier cannot read audit log');
  ok((await db.query(`select * from public.price_history`)).rows.length === 0,
    'cashier cannot read price history');
  ok((await db.query(`update public.profiles set role='admin' where id='${CASH1}' returning id`)).rows.length === 0,
    'cashier cannot promote self');
  ok((await db.query(`update public.profiles set full_name='X' where id='${CASH1}' returning id`)).rows.length === 0,
    'cashier cannot update own profile directly');
  ok((await db.query(`select full_name from public.profiles where id='${CASH1}'`)).rows[0].full_name === 'Sara',
    'cashier name unchanged after blocked update');
});

await db.exec(`insert into public.shop_stock (shop_id, product_id, quantity) values ('${SHOP2}', '${PROD2}', 5) on conflict do nothing;`);
await asUser(CASH2, async () => {
  const stock = await db.query(`select shop_id from public.shop_stock`);
  ok(stock.rows.every((r) => r.shop_id === SHOP2), 'second cashier sees only shop 2 stock');
  const prod = await db.query(`select id from public.products where id='${PROD2}'`);
  ok(prod.rows.length === 1, 'shop 2 cashier sees the product stocked in shop 2');
});

await db.exec(`set role service_role; update public.profiles set is_active=false where id='${CASH1}'; reset role;`);
await asUser(CASH1, async () => {
  ok((await db.query(`select id from public.profiles`)).rows.length === 0,
    'disabled cashier cannot read own profile');
  ok((await db.query(`select id from public.shops`)).rows.length === 0,
    'disabled cashier cannot read shop');
  ok((await db.query(`select id from public.products`)).rows.length === 0,
    'disabled cashier cannot read products');
  ok((await db.query(`select * from public.shop_stock`)).rows.length === 0,
    'disabled cashier cannot read stock');
});
ok((await db.query(`select count(*)::int as n from public.sales`)).rows[0].n === 0, 'no sales exist yet');
await db.exec(`set role service_role; update public.profiles set is_active=true where id='${CASH1}'; reset role;`);

await db.exec(`set role service_role;
  insert into public.stock_movements (shop_id, product_id, movement_type, quantity_change, quantity_before, quantity_after)
    values ('${SHOP1}', '${PROD1}', 'delivery', 40, 0, 40);
  reset role;`);
await asUser(ADMIN, async () => {
  // No update or delete policy for authenticated: rows are invisible to writes.
  ok((await db.query(`update public.stock_movements set quantity_change = 0 returning id`)).rows.length === 0,
    'stock ledger rows cannot be updated');
  ok((await db.query(`delete from public.stock_movements returning id`)).rows.length === 0,
    'stock ledger rows cannot be deleted');
  ok((await db.query(`select quantity_change from public.stock_movements`)).rows.length === 1,
    'stock ledger row still exists');
});
// The append-only trigger also blocks changes from SQL editor users.
await expectError(`update public.stock_movements set quantity_change = 0`,
  /cannot be changed/i, 'ledger trigger blocks update from any role');
await expectError(`delete from public.stock_movements`, /cannot be changed/i,
  'ledger trigger blocks delete from any role');
await asUser(CASH1, async () => {
  ok((await db.query(`select id from public.stock_movements`)).rows.length === 1,
    'cashier reads own shop stock ledger');
});

await db.exec(`reset role; select set_config('request.jwt.claim.sub', '', false); select set_config('request.jwt.claim.role', 'anon', false); set role anon;`);
await expectError(`select * from public.shops`, /permission denied/i, 'anon has no access to shops');
await expectError(`select * from public.settings`, /permission denied/i, 'anon has no access to settings');
await db.exec('reset role;');

ok((await db.query(`select id from storage.buckets order by id`)).rows.length === 3,
  'product-images, branding and payment-proofs buckets exist');
ok((await db.query(`select public from storage.buckets where id='payment-proofs'`)).rows[0].public === false,
  'payment-proofs bucket is private');
ok((await db.query(`select count(*)::int as n from pg_policies where schemaname='storage'`)).rows[0].n === 5,
  'storage policies exist for product images, branding and payment proofs');
ok((await db.query(`select count(*)::int as n from pg_tables where schemaname='public' and rowsecurity = false`)).rows[0].n === 0,
  'RLS is enabled on every public table');

await asUser(ADMIN, async () => {
  await db.exec(`update public.settings set brand_name='Alfiya', tax_rate=0 where id=1`);
  ok(true, 'admin can update settings');
  await expectError(`insert into public.shops (name) values ('Main shop')`, /duplicate key|already exists/i,
    'duplicate shop name is rejected');
});
await asUser(CASH1, async () => {
  ok((await db.query(`update public.settings set tax_rate = 5 where id=1 returning id`)).rows.length === 0,
    'cashier cannot update settings');
  ok(Number((await db.query(`select tax_rate from public.settings where id=1`)).rows[0].tax_rate) === 0,
    'settings unchanged after cashier update attempt');
});

// ---------------------------------------------------------------------------
// Phase 2: deliveries, stock ledger, sale RPC, voids, sync conflicts
// ---------------------------------------------------------------------------
const asJson = (v) => (typeof v === 'string' ? JSON.parse(v) : v);
async function rpc(sql) {
  const res = await db.query(`select ${sql} as r`);
  return asJson(res.rows[0].r);
}
const stockOf = async (shop, prod) =>
  Number((await db.query(`select quantity from public.shop_stock where shop_id='${shop}' and product_id='${prod}'`)).rows[0].quantity);
const saleCount = async () =>
  (await db.query(`select count(*)::int as n from public.sales`)).rows[0].n;
const ledgerCount = async () =>
  (await db.query(`select count(*)::int as n from public.stock_movements`)).rows[0].n;
const line = (product, quantity) => ({ product_id: product, quantity });
const saleArgs = (id, extra = {}) => JSON.stringify({
  id, shop_id: SHOP1, payment_method: 'cash', cash_received: '0',
  discount_amount: '0', items: [], ...extra,
});
const SALE1 = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1';
const SALE_DISC = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2';
const SALE_TB = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee3';
const SALE_TAX = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee4';
const SALE_SYNC = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee9';

// Deliveries ---------------------------------------------------------------
await db.exec(`set role service_role; update public.profiles set can_fill_stock=false where id='${CASH1}'; reset role;`);
await asUser(CASH1, async () => {
  await expectError(
    `select public.record_delivery('${SHOP1}', '[{"product_id":"${PROD1}","quantity":5}]'::jsonb)`,
    /permission to fill stock/i, 'cashier without fill-stock permission cannot add a delivery');
});
await db.exec(`set role service_role; update public.profiles set can_fill_stock=true where id='${CASH1}'; reset role;`);

await asUser(CASH1, async () => {
  const before = await ledgerCount();
  const r = await rpc(`public.record_delivery('${SHOP1}', '[{"product_id":"${PROD1}","quantity":10}]'::jsonb, 'Morning tray')`);
  ok(r.lines === 1, 'cashier with permission records a delivery');
  ok(await stockOf(SHOP1, PROD1) === 50, 'delivery adds the exact quantity to stock');
  const mv = (await db.query(`select movement_type, quantity_change, quantity_before, quantity_after, created_by, note from public.stock_movements order by id desc limit 1`)).rows[0];
  ok(mv.movement_type === 'delivery' && Number(mv.quantity_change) === 10 && Number(mv.quantity_before) === 40 && Number(mv.quantity_after) === 50,
    'delivery writes a ledger row with before and after');
  ok(mv.created_by === CASH1 && mv.note === 'Morning tray', 'ledger row keeps user and note');
  ok(await ledgerCount() === before + 1, 'one delivery line writes one ledger row');
  await expectError(
    `select public.record_delivery('${SHOP2}', '[{"product_id":"${PROD2}","quantity":2}]'::jsonb)`,
    /own shop/i, 'cashier cannot deliver to another shop');
  await expectError(
    `select public.record_delivery('${SHOP1}', '[{"product_id":"${PROD1}","quantity":0}]'::jsonb)`,
    /more than zero/i, 'delivery with zero quantity is rejected');
  await expectError(
    `select public.record_delivery('${SHOP1}', '[{"product_id":"${PROD1}","quantity":1},{"product_id":"${PROD1}","quantity":2}]'::jsonb)`,
    /only once/i, 'a product cannot repeat in one delivery');
});

await asUser(ADMIN, async () => {
  await rpc(`public.record_delivery('${SHOP2}', '[{"product_id":"${PROD2}","quantity":4}]'::jsonb)`);
  ok(await stockOf(SHOP2, PROD2) === 9, 'admin can deliver to any shop');
});

// create_sale --------------------------------------------------------------
await asUser(CASH1, async () => {
  const items = [line(PROD1, 4), line(PROD2, 1)];
  await expectError(
    `select public.create_sale('${saleArgs(SALE1, { cash_received: '100.00', items })}'::jsonb)`,
    /Cash received is less/i, 'sale fails when cash received is less than the total');
  ok(await saleCount() === 0, 'failed sale saves nothing');
  ok(await stockOf(SHOP1, PROD1) === 50 && await stockOf(SHOP1, PROD2) === 3,
    'failed sale does not change stock');

  const r = await rpc(`public.create_sale('${saleArgs(SALE1, { cash_received: '350.00', items })}'::jsonb)`);
  ok(r.already_exists === false && r.sale.id === SALE1, 'sale is saved with the client UUID');
  ok(/^R-\d{6}-AAAA-0001$/.test(r.sale.receipt_number), 'receipt number is assigned by the server');
  ok(Number(r.sale.subtotal) === 310 && Number(r.sale.total) === 310 && Number(r.sale.tax_amount) === 0,
    'server computes subtotal and total from its own prices');
  ok(Number(r.sale.cash_received) === 350 && Number(r.sale.change_amount) === 40,
    'change is computed on the server');
  ok(r.sale.cashier_id === CASH1 && r.sale.business_date === new Date(Date.now() + 3 * 3600 * 1000).toISOString().slice(0, 10),
    'sale stores cashier and Addis Ababa business date');
  ok(await stockOf(SHOP1, PROD1) === 46 && await stockOf(SHOP1, PROD2) === 2,
    'sale reduces stock by the exact amount');
  const rows = (await db.query(`select product_id, product_name, category_name, unit, quantity, unit_price, line_total from public.sale_items where sale_id='${SALE1}' order by product_name`)).rows;
  ok(rows.length === 2 && rows[0].product_name === 'Chocolate cake' && rows[0].category_name === 'Cake' && Number(rows[0].unit_price) === 250 && Number(rows[0].line_total) === 250,
    'sale item stores name, category and price at time of sale');
  ok(rows[1].product_name === 'White bread' && rows[1].category_name === 'Bread' && rows[1].unit === 'loaf' && Number(rows[1].quantity) === 4 && Number(rows[1].line_total) === 60,
    'bread line keeps unit and exact quantity');
  const mv = (await db.query(`select product_id, movement_type, quantity_change, quantity_before, quantity_after, reference_id from public.stock_movements where reference_id='${SALE1}' order by product_id`)).rows;
  ok(mv.length === 2 && mv.every((x) => x.movement_type === 'sale') && mv.every((x) => Number(x.quantity_change) < 0 && x.reference_id === SALE1),
    'sale writes one negative ledger row per item');

  // Retry with the same id: never a duplicate.
  const beforeSales = await saleCount();
  const beforeLedger = await ledgerCount();
  const retry = await rpc(`public.create_sale('${saleArgs(SALE1, { cash_received: '350.00', items })}'::jsonb)`);
  ok(retry.already_exists === true && retry.sale.receipt_number === r.sale.receipt_number,
    'retry with the same sale id returns the first sale');
  ok(await saleCount() === beforeSales && await ledgerCount() === beforeLedger,
    'retry writes no second sale, ledger row or stock change');
  ok(await stockOf(SHOP1, PROD1) === 46, 'retry does not deduct stock twice');

  // Discount permission.
  await expectError(
    `select public.create_sale('${saleArgs(SALE_DISC, { cash_received: '20.00', discount_amount: '2.50', items: [line(PROD1, 1)] })}'::jsonb)`,
    /permission to give a discount/i, 'cashier without discount permission cannot discount');
});

await db.exec(`set role service_role; update public.profiles set can_discount=true where id='${CASH1}'; reset role;`);

await asUser(CASH1, async () => {
  const r = await rpc(`public.create_sale('${saleArgs(SALE_DISC, { cash_received: '20.00', discount_amount: '2.50', items: [line(PROD1, 1)] })}'::jsonb)`);
  ok(Number(r.sale.subtotal) === 15 && Number(r.sale.discount_amount) === 2.5 && Number(r.sale.total) === 12.5 && Number(r.sale.change_amount) === 7.5,
    'discount lowers the total when the cashier has permission');
  ok(r.sale.receipt_number.endsWith('-0002'), 'receipt counter goes up per shop and day');

  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { payment_method: 'telebirr', cash_received: '0', items: [line(PROD1, 1)] })}'::jsonb)`,
    /reference/i, 'non-cash payment needs a reference number');
  const tb = await rpc(`public.create_sale('${saleArgs(SALE_TB, { payment_method: 'telebirr', payment_reference: 'TB-778812', cash_received: '0', items: [line(PROD1, 1)] })}'::jsonb)`);
  ok(tb.sale.payment_method === 'telebirr' && tb.sale.payment_reference === 'TB-778812' && Number(tb.sale.total) === 15 && Number(tb.sale.cash_received) === 0,
    'Telebirr sale stores method and reference with no cash change');

  // Stock check.
  const before = await saleCount();
  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { cash_received: '99999.00', items: [line(PROD2, 99)] })}'::jsonb)`,
    /Not enough stock for Chocolate cake/i, 'sale fails with a clear message when stock is too low');
  ok(await saleCount() === before && await stockOf(SHOP1, PROD2) === 2,
    'failed stock check saves nothing and keeps stock');
  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { cash_received: '50.00', items: [line(PROD1, 1), line(PROD1, 1)] })}'::jsonb)`,
    /only once/i, 'duplicate product lines are rejected');
  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { items: [] })}'::jsonb)`,
    /at least one price tag/i, 'empty sale is rejected');
});

await asUser(CASH2, async () => {
  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { cash_received: '100.00', items: [line(PROD1, 1)] })}'::jsonb)`,
    /own shop/i, 'cashier cannot sell in another shop');
  ok((await db.query(`select id from public.sales`)).rows.length === 0,
    'cashier cannot read another cashier sales');
  ok((await db.query(`select id from public.sale_items`)).rows.length === 0,
    'cashier cannot read another cashier sale items');
  ok((await db.query(`select id from public.void_requests`)).rows.length === 0,
    'cashier cannot read another cashier void requests');
});

// Tax from settings.
await asUser(ADMIN, async () => {
  await db.exec(`update public.settings set tax_enabled=true, tax_rate=15 where id=1`);
});
await asUser(CASH1, async () => {
  const r = await rpc(`public.create_sale('${saleArgs(SALE_TAX, { cash_received: '50.00', items: [line(PROD1, 2)] })}'::jsonb)`);
  ok(Number(r.sale.subtotal) === 30 && Number(r.sale.tax_amount) === 4.5 && Number(r.sale.total) === 34.5 && Number(r.sale.change_amount) === 15.5,
    'tax is added from settings when tax is on');
});
await asUser(ADMIN, async () => {
  await db.exec(`update public.settings set tax_enabled=false, tax_rate=0 where id=1`);
});

// Price snapshot stays after a later price change.
await asUser(ADMIN, async () => {
  await db.exec(`update public.products set price = 20.00 where id='${PROD1}'`);
  const price = Number((await db.query(`select unit_price from public.sale_items where sale_id='${SALE1}' and product_id='${PROD1}'`)).rows[0].unit_price);
  ok(price === 15, 'old sale keeps the price from the time of sale');
});

// Admin stock corrections.
await asUser(CASH1, async () => {
  await expectError(`select public.adjust_stock('${SHOP1}', '${PROD2}', 'damage', 1, 'Fell')`,
    /Only an admin/i, 'cashier cannot adjust stock by hand');
});
await asUser(ADMIN, async () => {
  await rpc(`public.adjust_stock('${SHOP1}', '${PROD2}', 'damage', 1, 'Dropped tray')`);
  ok(await stockOf(SHOP1, PROD2) === 1, 'damage reduces stock');
  await expectError(`select public.adjust_stock('${SHOP1}', '${PROD2}', 'damage', 5, 'Too much')`,
    /negative/i, 'stock can never go negative');
  await expectError(`select public.adjust_stock('${SHOP1}', '${PROD2}', 'adjustment', 1, '')`,
    /note/i, 'adjustment needs a note');
  await expectError(`select public.adjust_stock('${SHOP1}', '${PROD2}', 'sale', 1, 'No')`,
    /return, damage or adjustment/i, 'sale type is not allowed for manual stock changes');
});

// Voids ---------------------------------------------------------------------
let sale1ReqId;
await asUser(CASH1, async () => {
  await expectError(`select public.request_void('${SALE1}', 'x')`, /3 to 500/i,
    'void request needs a clear reason');
  const req = await rpc(`public.request_void('${SALE1}', 'Customer changed mind')`);
  sale1ReqId = req.id;
  ok(req.status === 'pending' && req.sale_id === SALE1, 'cashier creates a pending void request');
  await expectError(`select public.request_void('${SALE1}', 'Again please')`, /already waiting/i,
    'only one pending void request per sale');
  await expectError(`select public.review_void_request('${sale1ReqId}', true, null)`, /Only an admin/i,
    'cashier cannot approve a void');
});
await asUser(CASH2, async () => {
  await expectError(`select public.request_void('${SALE1}', 'Not mine')`, /own receipt/i,
    'cashier cannot request a void for another cashier sale');
});
await asUser(ADMIN, async () => {
  const r = await rpc(`public.review_void_request('${sale1ReqId}', true, 'OK')`);
  ok(r.request.status === 'approved' && r.sale.status === 'voided' && r.sale.voided_by === ADMIN && r.sale.voided_at !== null,
    'admin approval marks the sale voided');
  ok(await stockOf(SHOP1, PROD1) === 46 && await stockOf(SHOP1, PROD2) === 2,
    'void approval restores stock');
  const voids = (await db.query(`select product_id, quantity_change from public.stock_movements where reference_id='${SALE1}' and movement_type='void' order by product_id`)).rows;
  ok(voids.length === 2 && voids.every((v) => Number(v.quantity_change) > 0), 'void writes positive ledger rows');
  ok((await db.query(`select count(*)::int as n from public.audit_log where action='void.approved' and entity_id='${SALE1}'`)).rows[0].n === 1,
    'void approval is written to the audit log');
  await expectError(`select public.review_void_request('${sale1ReqId}', true, null)`, /already reviewed/i,
    'a void request cannot be reviewed twice');
});
let tbReqId;
await asUser(CASH1, async () => {
  const req = await rpc(`public.request_void('${SALE_TB}', 'Wrong payment method')`);
  tbReqId = req.id;
  ok(await stockOf(SHOP1, PROD1) === 46, 'stock unchanged while a void waits for review');
});
await asUser(ADMIN, async () => {
  const rej = await rpc(`public.review_void_request('${tbReqId}', false, 'Payment was correct')`);
  ok(rej.request.status === 'rejected' && rej.sale.status === 'completed', 'admin rejection keeps the sale completed');
  ok(await stockOf(SHOP1, PROD1) === 46, 'rejection does not change stock');
});

// Stock summary -------------------------------------------------------------
await asUser(ADMIN, async () => {
  const rows = (await db.query(`select * from public.stock_summary('${SHOP1}')`)).rows;
  const bread = rows.find((r) => r.product_id === PROD1);
  ok(bread && Number(bread.carried_over) === 0 && Number(bread.delivered) === 50 && Number(bread.sold) === 8 && Number(bread.voided) === 4 && Number(bread.remaining) === 46,
    'stock summary shows carried over, delivered, sold, voided and remaining');
  ok(bread && typeof bread.filled_by === 'string' && bread.filled_by.includes('Sara'),
    'stock summary shows who filled the stock for the day');
  const cake = rows.find((r) => r.product_id === PROD2);
  ok(cake && Number(cake.sold) === 1 && Number(cake.voided) === 1 && Number(cake.damaged) === 1, 'stock summary shows sold, voided and damaged separately');
  ok(cake && cake.filled_by === '', 'stock summary has no filler when nobody delivered that price tag');
  ok(bread && bread.category_name === 'Bread' && cake && cake.category_name === 'Cake',
    'stock summary returns the category of each price tag');
  const old = (await db.query(`select * from public.stock_summary('${SHOP1}', current_date - 1)`)).rows;
  ok(old.length === 0, 'stock summary for a day with no movements is empty');
});
await asUser(CASH1, async () => {
  const rows = (await db.query(`select * from public.stock_summary('${SHOP1}')`)).rows;
  ok(rows.length === 2, 'cashier reads stock summary of own shop');
  const bread = rows.find((r) => r.product_id === PROD1);
  ok(bread && bread.filled_by && bread.filled_by.includes('Sara'),
    'cashier sees who filled stock and the received and sold numbers');
  await expectError(`select * from public.stock_summary('${SHOP2}')`, /own shop/i,
    'cashier cannot read stock summary of another shop');
});

// Price tags, payment photo and reference (push 2) -------------------------
const SALE_PHOTO = '33333333-3333-4333-8333-333333333333';
await asUser(CASH1, async () => {
  await expectError(
    `select public.create_sale('${saleArgs(SALE_PHOTO, { payment_method: 'bank_transfer', payment_photo_path: `${CASH2}/proof.jpg`, cash_received: '0', items: [line(PROD1, 1)] })}'::jsonb)`,
    /not valid/i, 'a payment photo outside the cashier folder is rejected');
  await expectError(
    `select public.create_sale('${saleArgs(SALE_PHOTO, { payment_method: 'bank_transfer', cash_received: '0', items: [line(PROD1, 1)] })}'::jsonb)`,
    /reference|photo/i, 'a transfer needs a reference number or a photo');
  const photoSale = await rpc(`public.create_sale('${saleArgs(SALE_PHOTO, { payment_method: 'bank_transfer', payment_photo_path: `${CASH1}/proof.jpg`, cash_received: '0', items: [line(PROD1, 1)] })}'::jsonb)`);
  ok(photoSale.sale.payment_method === 'bank_transfer' && photoSale.sale.payment_photo_path === `${CASH1}/proof.jpg` && photoSale.sale.payment_reference === null,
    'a transfer sale can keep a payment photo instead of a reference');

  // Private bucket: own folder is allowed, another folder is not.
  await db.exec(`insert into storage.objects (bucket_id, name) values ('payment-proofs', '${CASH1}/proof.jpg')`);
  ok((await db.query(`select count(*)::int as n from storage.objects where bucket_id='payment-proofs'`)).rows[0].n === 1,
    'cashier uploads a payment photo into the private bucket');
  await expectError(
    `insert into storage.objects (bucket_id, name) values ('payment-proofs', '${CASH2}/proof.jpg')`,
    /row-level security/i, 'cashier cannot upload a payment photo into another folder');
});
await asUser(CASH2, async () => {
  ok((await db.query(`select count(*)::int as n from storage.objects where bucket_id='payment-proofs'`)).rows[0].n === 0,
    'another cashier cannot read the payment photo');
});
await asUser(ADMIN, async () => {
  ok((await db.query(`select count(*)::int as n from storage.objects where bucket_id='payment-proofs'`)).rows[0].n === 1,
    'admin can read payment photos for review');
});

// Sync conflicts ------------------------------------------------------------
let conflictId;
await asUser(CASH1, async () => {
  const r = await rpc(`public.report_sync_conflict('${SALE_SYNC}', '${SHOP1}', '{"total":"12.50"}'::jsonb, 'Not enough stock for White bread')`);
  conflictId = r.id;
  ok(r.status === 'open' && r.cashier_id === CASH1, 'offline sale conflict is saved for review');
  ok((await db.query(`select id from public.sync_conflicts`)).rows.length === 0, 'cashier cannot read sync conflicts');
  const again = await rpc(`public.report_sync_conflict('${SALE_SYNC}', '${SHOP1}', '{}'::jsonb, 'Again')`);
  ok(again.id === conflictId, 'the same conflict is reported only once');
});
await asUser(CASH2, async () => {
  await expectError(`select public.report_sync_conflict('${SALE_DISC}', '${SHOP1}', '{}'::jsonb, 'Wrong shop')`,
    /own shop/i, 'cashier cannot report a conflict for another shop');
});
await asUser(ADMIN, async () => {
  ok((await db.query(`select id from public.sync_conflicts where status='open'`)).rows.length === 1,
    'admin sees the open sync conflict');
  const r = await rpc(`public.resolve_sync_conflict('${conflictId}', false, 'Sale entered again')`);
  ok(r.status === 'resolved' && r.resolved_by === ADMIN, 'admin can resolve a sync conflict');
  await expectError(`select public.resolve_sync_conflict('${conflictId}', false, null)`, /already closed/i,
    'a closed sync conflict cannot be closed twice');
});

// Disabled cashier cannot sell or deliver.
await db.exec(`set role service_role; update public.profiles set is_active=false where id='${CASH1}'; reset role;`);
await asUser(CASH1, async () => {
  await expectError(
    `select public.create_sale('${saleArgs(SALE_SYNC, { cash_received: '100.00', items: [line(PROD1, 1)] })}'::jsonb)`,
    /not active/i, 'disabled cashier cannot create a sale');
  await expectError(
    `select public.record_delivery('${SHOP1}', '[{"product_id":"${PROD1}","quantity":1}]'::jsonb)`,
    /not active/i, 'disabled cashier cannot add a delivery');
});
await db.exec(`set role service_role; update public.profiles set is_active=true where id='${CASH1}'; reset role;`);

// Phase 2 hardening: log_audit is not callable by clients ---------------
await asUser(CASH1, async () => {
  await expectError(
    `select public.log_audit('x', 'y', 'z', '{}'::jsonb)`,
    /permission denied/i,
    'authenticated cannot call log_audit directly');
});

// log_login records a login row ----------------------------------------
await asUser(CASH1, async () => {
  await db.query(`select public.log_login()`);
  ok(true, 'active cashier can record a login');
});
ok((await db.query(`select count(*)::int as n from public.audit_log where action='login' and actor_id='${CASH1}'`)).rows[0].n === 1,
  'log_login writes a login row to the audit log');
await asUser(ADMIN, async () => {
  ok((await db.query(`select count(*)::int as n from public.audit_log where action='login' and actor_id='${CASH1}'`)).rows[0].n === 1,
    'admin can read the recorded login row');
});

await db.exec(`set role service_role; update public.profiles set is_active=false where id='${CASH1}'; reset role;`);
await asUser(CASH1, async () => {
  await expectError(`select public.log_login()`, /not active/i,
    'disabled cashier cannot record a login');
});
await db.exec(`set role service_role; update public.profiles set is_active=true where id='${CASH1}'; reset role;`);

await db.exec(`reset role; select set_config('request.jwt.claim.sub', '', false); select set_config('request.jwt.claim.role', 'anon', false); set role anon;`);
await expectError(`select public.log_login()`, /permission denied|must be signed in/i,
  'anon cannot call log_login');
await db.exec('reset role;');

// Cashier can read active products even without a stock row.
await db.exec(`set role service_role; insert into public.products (category_id, name, price, unit, is_active) select id, 'Unstocked item', 5.00, 'piece', true from public.categories where name='Bread'; reset role;`);
await asUser(CASH1, async () => {
  ok((await db.query(`select id from public.products where name='Unstocked item'`)).rows.length === 1,
    'cashier reads an active product with no stock row');
});


// Phase 3: day report, admin reports, dashboard and day closing ------------
const ADDIS_TODAY = new Date(Date.now() + 3 * 3600 * 1000).toISOString().slice(0, 10);
await asUser(ADMIN, async () => {
  const cash1 = Number((await db.query(
    `select coalesce(sum(total),0) as t from public.sales where shop_id='${SHOP1}' and business_date='${ADDIS_TODAY}' and status='completed' and cashier_id='${CASH1}' and payment_method='cash'`)).rows[0].t);
  const count1 = Number((await db.query(
    `select count(*)::int as n from public.sales where shop_id='${SHOP1}' and business_date='${ADDIS_TODAY}' and status='completed' and cashier_id='${CASH1}'`)).rows[0].n);
  const rep = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}', '${CASH1}')`);
  ok(rep.cashier_name === 'Sara' && Number(rep.sales_count) === count1,
    'day report returns the cashier and receipt count for the day');
  ok(Number(rep.cash_total) === cash1,
    'day report cash equals completed cash sales');
  ok(Number(rep.transfer_total) === Number(rep.bank_total) + Number(rep.telebirr_total),
    'day report transfer total is bank plus Telebirr');
  ok(Array.isArray(rep.items) && rep.items.length > 0,
    'day report lists price tags with received, sold and remaining');
  const soldBread = rep.items.find((i) => i.product_id === PROD1);
  ok(soldBread && Number(soldBread.sold) > 0 && Number(soldBread.remaining) > 0,
    'day report shows sold and remaining for a price tag');

  const tb = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}')`);
  ok(Number(tb.cash_total) >= cash1 && Number(tb.sales_count) >= count1,
    'admin day report without a cashier covers the whole shop');

  const closing = await rpc(`public.save_day_report('${SHOP1}', '${ADDIS_TODAY}', 100.00, 'evening count', '${CASH1}')`);
  ok(Number(closing.expected_cash) === cash1 && Number(closing.counted_cash) === 100,
    'save_day_report stores expected and counted cash');
  ok(Number(closing.difference) === 100 - cash1,
    'save_day_report computes the cash difference');
  const rep2 = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}', '${CASH1}')`);
  ok(Number(rep2.counted_cash) === 100 && rep2.note === 'evening count',
    'day report returns the saved counted cash and note');
  await expectError(`select public.save_day_report('${SHOP1}', '${ADDIS_TODAY}', -5)`,
    /cannot be negative/i, 'counted cash cannot be negative');

  const overallTotal = Number((await db.query(
    `select coalesce(sum(total),0) as t from public.sales where business_date='${ADDIS_TODAY}' and status='completed'`)).rows[0].t);
  const ar = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(ar.summary.total) === overallTotal,
    'admin report overall total matches completed sales');
  ok(ar.by_shop.length >= 1 && ar.by_cashier.length >= 1 && ar.by_day.length === 1,
    'admin report groups by shop, by cashier and by day');
  ok(Array.isArray(ar.by_price_tag) && ar.by_price_tag.length >= 1,
    'admin report lists sold price tags');
  const onlyShop = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', '${SHOP1}')`);
  ok(onlyShop.by_shop.length === 1 && onlyShop.by_shop[0].id === SHOP1 && onlyShop.by_cashier.length === 1,
    'admin report filtered by shop shows only that shop and its cashiers');
  const onlyCashier = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', null, '${CASH1}')`);
  ok(onlyCashier.by_cashier.length === 1 && onlyCashier.by_cashier[0].id === CASH1,
    'admin report filtered by cashier shows only that cashier');
  await expectError(`select public.admin_report('${ADDIS_TODAY}', '2000-01-01')`,
    /start date/i, 'admin report rejects a reversed date range');

  const dash = await rpc(`public.dashboard_snapshot(null)`);
  ok(dash.business_date === ADDIS_TODAY && dash.trend.length === 14,
    'dashboard snapshot has today and a 14 day trend');
  ok(Number(dash.total) === overallTotal,
    'dashboard sales total matches today completed sales');
  ok(Number(dash.cash_total) === Number((await db.query(
    `select coalesce(sum(total),0) as t from public.sales where business_date='${ADDIS_TODAY}' and status='completed' and payment_method='cash'`)).rows[0].t),
    'dashboard cash matches today cash sales');
  const remaining = Number((await db.query(
    `select coalesce(sum(ss.quantity),0) as q from public.shop_stock ss join public.products p on p.id = ss.product_id where p.is_active`)).rows[0].q);
  ok(Number(dash.stock_remaining) === remaining,
    'dashboard remaining stock matches shop stock');
  ok(Number(dash.low_stock_count) >= 1 && Array.isArray(dash.low_stock_items),
    'dashboard lists low stock price tags');
  ok(Array.isArray(dash.per_cashier) && dash.per_cashier.length >= 1 && Array.isArray(dash.recent_receipts),
    'dashboard has per cashier totals and recent receipts');
  const dashShop = await rpc(`public.dashboard_snapshot('${SHOP2}')`);
  ok(Number(dashShop.total) === 0 && dashShop.recent_receipts.length === 0,
    'dashboard shop filter limits sales to that shop');
});

await asUser(CASH1, async () => {
  const own = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}')`);
  ok(own.cashier_id === CASH1 && own.cashier_name === 'Sara',
    'cashier day report always covers the signed-in cashier');
  const ownSave = await rpc(`public.save_day_report('${SHOP1}', '${ADDIS_TODAY}', 75.50, 'from cashier', '${CASH2}')`);
  ok(ownSave.cashier_id === CASH1,
    'cashier cash count is saved under the cashier account');
  await expectError(`select public.day_report('${SHOP2}', '${ADDIS_TODAY}')`,
    /own shop/i, 'cashier cannot read another shop day report');
  await expectError(`select public.save_day_report('${SHOP2}', '${ADDIS_TODAY}', 10)`,
    /own shop/i, 'cashier cannot save a cash count for another shop');
  await expectError(`select public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`,
    /Only an admin/i, 'cashier cannot read the admin report');
  await expectError(`select public.dashboard_snapshot(null)`,
    /Only an admin/i, 'cashier cannot read the admin dashboard');
});

// Phase 4: receipt snapshot, money entries, cash calculation and RLS ------
const SALE_SNAP = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeee10';
const ME_INCOME_CASH = '99999999-9999-4999-8999-999999999901';
const ME_EXPENSE_CASH = '99999999-9999-4999-8999-999999999902';
const ME_INCOME_BANK = '99999999-9999-4999-8999-999999999903';
const ME_EXPENSE_TB = '99999999-9999-4999-8999-999999999904';
const ME_CASH2 = '99999999-9999-4999-8999-999999999905';
const moneyArgs = (id, extra = {}) => JSON.stringify({
  id, shop_id: SHOP1, entry_type: 'expense', amount: '25.00',
  reason: 'Ice', paid_by: 'cash', ...extra,
});

await asUser(ADMIN, async () => {
  await db.exec(`update public.settings set brand_name='Alfiya Test', receipt_footer='Old footer', tax_enabled=true, tax_rate=5 where id=1`);
});
let snapSale;
await asUser(CASH1, async () => {
  snapSale = await rpc(`public.create_sale('${saleArgs(SALE_SNAP, { cash_received: '50.00', items: [line(PROD1, 1)] })}'::jsonb)`);
  const snap = snapSale.sale.receipt_snapshot;
  ok(snap && snap.brand_name === 'Alfiya Test' && snap.cashier_name === 'Sara' &&
     snap.shop_name === 'Main shop' && snap.shop_address === 'Merkato' &&
     snap.shop_phone === '0911000000' && snap.receipt_footer === 'Old footer' &&
     Number(snap.total) === Number(snapSale.sale.total) && snap.lines.length === 1 &&
     Number(snap.lines[0].quantity) === 1,
    'sale saves a complete receipt snapshot with brand, shop, cashier and lines');
});
await asUser(ADMIN, async () => {
  await db.exec(`update public.settings set brand_name='Changed Brand', receipt_footer='New footer', address='New address', phone='000', tin='999', tax_enabled=false, tax_rate=0 where id=1`);
  await db.exec(`update public.shops set name='Renamed shop', address='New place', phone='111' where id='${SHOP1}'`);
  await db.exec(`update public.products set price = 99.00 where id='${PROD1}'`);
  const row = (await db.query(`select receipt_snapshot from public.sales where id='${SALE_SNAP}'`)).rows[0];
  const snap = asJson(row.receipt_snapshot);
  ok(snap.brand_name === 'Alfiya Test' && snap.receipt_footer === 'Old footer' &&
     snap.shop_name === 'Main shop' && snap.shop_address === 'Merkato' &&
     snap.shop_phone === '0911000000' && snap.tin === null,
    'old receipt snapshot is unchanged after settings, shop and price changes');
  const itemPrice = Number((await db.query(`select unit_price from public.sale_items where sale_id='${SALE_SNAP}'`)).rows[0].unit_price);
  ok(itemPrice === Number(snap.lines[0].unit_price),
    'sale item price stays the same as the snapshot after a price change');
  // Restore the shop name and product price for the remaining checks.
  await db.exec(`update public.shops set name='Main shop', address='Merkato', phone='0911000000' where id='${SHOP1}'`);
  await db.exec(`update public.products set price = 20.00 where id='${PROD1}'`);
  await db.exec(`update public.settings set brand_name='Alfiya', receipt_footer='Thank you for shopping with us!', address=null, phone=null, tin=null where id=1`);
});

const saleCashTotal = async (cashier) => Number((await db.query(
  `select coalesce(sum(total),0) as t from public.sales where shop_id='${SHOP1}' and cashier_id='${cashier}' and business_date='${ADDIS_TODAY}' and status='completed' and payment_method='cash'`)).rows[0].t);

await asUser(CASH1, async () => {
  const inc = await rpc(`public.record_money_entry('${moneyArgs(ME_INCOME_CASH, { entry_type: 'income', amount: '80.00', reason: 'Cake order deposit', paid_by: 'cash' })}'::jsonb)`);
  ok(inc.entry_type === 'income' && inc.status === 'active' && inc.recorded_by === CASH1 &&
     inc.shop_id === SHOP1 && inc.business_date === ADDIS_TODAY,
    'cashier records an extra income entry with server date and owner');
  const again = await rpc(`public.record_money_entry('${moneyArgs(ME_INCOME_CASH, { entry_type: 'income', amount: '80.00', reason: 'Cake order deposit', paid_by: 'cash' })}'::jsonb)`);
  ok(again.id === ME_INCOME_CASH && again.already_exists === true,
    'a retry with the same entry id does not duplicate');
  ok((await db.query(`select count(*)::int n from public.money_entries where id='${ME_INCOME_CASH}'`)).rows[0].n === 1,
    'one row only after a retry');
  const clamped = await rpc(`public.record_money_entry('${moneyArgs(ME_EXPENSE_CASH, { amount: '30.00', reason: 'Gas', paid_by: 'cash', recorded_at: '2020-01-01T10:00:00Z' })}'::jsonb)`);
  ok(clamped.business_date === ADDIS_TODAY,
    'an old offline time is clamped and the business date follows Addis Ababa');
  await rpc(`public.record_money_entry('${moneyArgs(ME_INCOME_BANK, { entry_type: 'income', amount: '200.00', reason: 'Bank transfer extra', paid_by: 'bank' })}'::jsonb)`);
  await rpc(`public.record_money_entry('${moneyArgs(ME_EXPENSE_TB, { amount: '40.00', reason: 'Telebirr fee', paid_by: 'telebirr' })}'::jsonb)`);
  await expectError(`select public.record_money_entry('${moneyArgs('99999999-9999-4999-8999-999999999909', { amount: '0', reason: 'Zero' })}'::jsonb)`,
    /more than zero/i, 'money amount must be more than zero');
  await expectError(`select public.record_money_entry('${moneyArgs('99999999-9999-4999-8999-999999999908', { reason: '  ' })}'::jsonb)`,
    /reason/i, 'money entry needs a reason');
  await expectError(`select public.record_money_entry('${moneyArgs('99999999-9999-4999-8999-999999999907', { paid_by: 'cheque' })}'::jsonb)`,
    /Cash, Bank or Telebirr/i, 'paid by must be cash, bank or telebirr');
  await expectError(`select public.record_money_entry('${moneyArgs('99999999-9999-4999-8999-999999999906', { shop_id: SHOP2 })}'::jsonb)`,
    /own shop/i, 'cashier cannot record money for another shop');
  ok((await db.query(`select id from public.money_entries`)).rows.length === 4,
    'cashier reads only own money entries');
  await expectError(`insert into public.money_entries (id, shop_id, recorded_by, entry_type, amount, reason, paid_by, business_date) values (gen_random_uuid(), '${SHOP1}', '${CASH1}', 'income', 5, 'direct', 'cash', current_date)`,
    /row-level security|permission/i, 'cashier cannot insert money entries directly');
  await expectError(`update public.money_entries set amount = 1 where id='${ME_INCOME_CASH}'`,
    /permission denied|row-level security/i, 'cashier cannot update a money entry');
  await expectError(`delete from public.money_entries where id='${ME_INCOME_CASH}'`,
    /permission denied|row-level security/i, 'cashier cannot delete a money entry');
  await expectError(`select public.void_money_entry('${ME_INCOME_CASH}', 'not allowed')`,
    /Only an admin/i, 'cashier cannot void a money entry');
});
await asUser(CASH2, async () => {
  ok((await db.query(`select id from public.money_entries`)).rows.length === 0,
    'another cashier cannot read money entries');
  const own = await rpc(`public.record_money_entry('${moneyArgs(ME_CASH2, { shop_id: SHOP2, entry_type: 'income', amount: '10.00', reason: 'Other shop income', paid_by: 'cash' })}'::jsonb)`);
  ok(own.shop_id === SHOP2 && own.recorded_by === CASH2,
    'second cashier records an entry for own shop');
});

await asUser(ADMIN, async () => {
  ok((await db.query(`select id from public.money_entries`)).rows.length === 5,
    'admin reads all money entries');
  const cashSales = await saleCashTotal(CASH1);
  const rep = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}', '${CASH1}')`);
  ok(Number(rep.income_total) === 280 && Number(rep.expense_total) === 70,
    'day report adds extra income and expenses');
  ok(Number(rep.net_result) === Number(rep.total) + 280 - 70,
    'day report net result = sales + extra income - expenses');
  ok(Number(rep.expected_cash) === cashSales + 80 - 30,
    'expected cash = cash sales + cash income - cash expenses; bank and telebirr do not change it');
  ok(rep.entries.length === 4 && rep.entries.every((e) => e.recorded_by_name === 'Sara' && e.reason && e.recorded_at && Number(e.amount) > 0),
    'day report lists every entry with time, reason, amount and who recorded it');
  const closing = await rpc(`public.save_day_report('${SHOP1}', '${ADDIS_TODAY}', 100.00, 'with money', '${CASH1}')`);
  ok(Number(closing.expected_cash) === cashSales + 80 - 30,
    'save_day_report uses cash sales + cash income - cash expenses');
  const ar = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(ar.summary.income_total) === 290 && Number(ar.summary.expense_total) === 70,
    'admin report totals extra income and expenses');
  ok(Number(ar.summary.net_result) === Number(ar.summary.total) + 290 - 70,
    'admin report shows the net result');
  ok(ar.entries.length === 5 && ar.entries.some((e) => e.reason === 'Other shop income' && e.shop_name === 'Branch 2'),
    'admin report lists all entries with shop and recorder');
  const arShop2 = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', '${SHOP2}')`);
  ok(arShop2.entries.length === 1 && Number(arShop2.summary.income_total) === 10,
    'admin report filters money entries by shop');
  const arCash1 = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', null, '${CASH1}')`);
  ok(arCash1.entries.length === 4 && Number(arCash1.summary.income_total) === 280,
    'admin report filters money entries by cashier');
  const dash = await rpc(`public.dashboard_snapshot(null)`);
  ok(Number(dash.income_total) === 290 && Number(dash.expense_total) === 70,
    'dashboard shows today extra income and expenses');
  ok(Number(dash.net_result) === Number(dash.total) + 290 - 70,
    'dashboard net result = sales + extra income - expenses');
  ok(Number(dash.expected_cash) === Number(dash.cash_total) + 90 - 30,
    'dashboard expected cash uses cash income and cash expenses only');
  ok(dash.money_entries.length === 5,
    'dashboard lists today money entries');
  const dash2 = await rpc(`public.dashboard_snapshot('${SHOP2}')`);
  ok(Number(dash2.income_total) === 10 && Number(dash2.expense_total) === 0 && dash2.money_entries.length === 1,
    'dashboard shop filter limits money entries and totals to that shop');

  await expectError(`select public.void_money_entry('${ME_EXPENSE_TB}', 'x')`,
    /3 to 300/i, 'void needs a clear reason');
  const voided = await rpc(`public.void_money_entry('${ME_EXPENSE_TB}', 'Entered by mistake')`);
  ok(voided.status === 'voided' && voided.void_reason === 'Entered by mistake' &&
     voided.voided_by === ADMIN && voided.voided_at !== null,
    'admin voids a wrong entry with a reason');
  await expectError(`select public.void_money_entry('${ME_EXPENSE_TB}', 'Again')`,
    /already voided/i, 'a voided entry cannot be voided again');
  const after = await rpc(`public.day_report('${SHOP1}', '${ADDIS_TODAY}', '${CASH1}')`);
  ok(Number(after.expense_total) === 30,
    'voided entry no longer counts in totals');
  ok(after.entries.length === 4 && after.entries.some((e) => e.id === ME_EXPENSE_TB && e.status === 'voided' && e.void_reason === 'Entered by mistake'),
    'voided entry stays visible in the list marked voided');
});

// The guard trigger blocks edits and deletes from any role without the flag.
await expectError(`update public.money_entries set amount = 999 where id='${ME_INCOME_CASH}'`,
  /void a wrong entry|cannot be changed/i, 'money entries cannot be edited');
await expectError(`delete from public.money_entries where id='${ME_INCOME_CASH}'`,
  /cannot be deleted/i, 'money entries cannot be deleted');

// New tables keep RLS on.
ok((await db.query(`select count(*)::int as n from pg_tables where schemaname='public' and rowsecurity = false`)).rows[0].n === 0,
  'RLS is on for the Phase 2 tables too');

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
