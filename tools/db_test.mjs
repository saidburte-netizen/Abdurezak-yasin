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
const userStack = [];
async function asUser(id, fn) {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${id}', false); select set_config('request.jwt.claim.role', 'authenticated', false); set role authenticated;`);
  userStack.push(id);
  try { return await fn(); } finally {
    userStack.pop();
    await db.exec('reset role;');
    const parent = userStack[userStack.length - 1];
    if (parent) {
      await db.exec(`select set_config('request.jwt.claim.sub', '${parent}', false); select set_config('request.jwt.claim.role', 'authenticated', false); set role authenticated;`);
    }
  }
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
ok((await db.query(`select count(*)::int as n from pg_policies where schemaname='storage'`)).rows[0].n === 7,
  'storage policies exist for product images, branding, payment proofs and photo delete');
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
// ---------------------------------------------------------------------------
// Phase 3: outdoor shops (admin only) and admin edit / delete / restore
// ---------------------------------------------------------------------------
const histId = async (entity, id, action = 'delete') =>
  (await db.query(`select id from public.record_history where entity_type='${entity}' and entity_id='${id}' and action='${action}' order by id desc limit 1`)).rows[0].id;
const histRow = async (id) =>
  (await db.query(`select * from public.record_history where id=${id}`)).rows[0];
const j = (v) => `'${JSON.stringify(v)}'::jsonb`;

const CAT_NEW = 'f1000000-0000-4000-8000-000000000001';
const TAG_NEW = 'f1000000-0000-4000-8000-000000000002';
const SHOP3 = 'f1000000-0000-4000-8000-000000000003';
const CASH3 = 'f1000000-0000-4000-8000-000000000004';
const OUT1 = 'f3000000-0000-4000-8000-000000000001';
const OUT_DEL1 = 'f3000000-0000-4000-8000-000000000002';
const OUT_DEL2 = 'f3000000-0000-4000-8000-000000000006';
const OUT_PAY1 = 'f3000000-0000-4000-8000-000000000003';
const OUT_PAY2 = 'f3000000-0000-4000-8000-000000000004';
const OUT_PAY3 = 'f3000000-0000-4000-8000-000000000005';
const SALE_TAG = 'f4000000-0000-4000-8000-000000000001';
const SALE_EDIT = 'f4000000-0000-4000-8000-000000000002';

// Outdoor shops ------------------------------------------------------------
const stockBeforeOutdoor = [await stockOf(SHOP1, PROD1), await stockOf(SHOP1, PROD2)];
const branchBeforeOutdoor = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);

const outItems = [
  { category_name: 'Bread', product_id: PROD1, price_tag: 'White bread', unit: 'loaf', quantity: '10', unit_price: '18.00' },
  { category_name: 'Cake', product_id: PROD2, price_tag: 'Chocolate cake', unit: 'piece', quantity: '5', unit_price: '50.00' },
];

await asUser(ADMIN, async () => {
  const shop = await rpc(`public.save_outdoor_shop(${j({ id: OUT1, name: 'Kera Mini Market', owner_contact: 'Abebe', phone: '0911223344', address: 'Kera', opening_balance: '100.00', notes: 'Pays weekly' })})`);
  ok(shop.id === OUT1 && shop.name === 'Kera Mini Market' && Number(shop.opening_balance) === 100 && shop.already_exists === false,
    'admin adds an outdoor shop with opening balance');
  const shopAgain = await rpc(`public.save_outdoor_shop(${j({ id: OUT1, name: 'Kera Mini Market', opening_balance: '999' })})`);
  ok(shopAgain.already_exists === true && Number(shopAgain.opening_balance) === 100,
    'offline retry of an outdoor shop makes no duplicate and keeps the first values');
  await expectError(`select public.save_outdoor_shop(${j({ id: 'f3000000-0000-4000-8000-000000000009', name: '  ' })})`,
    /shop name/i, 'outdoor shop needs a name');
  await expectError(`select public.save_outdoor_shop(${j({ id: 'f3000000-0000-4000-8000-000000000009', name: 'X', opening_balance: '-5' })})`,
    /cannot be negative/i, 'outdoor opening balance cannot be negative');

  const del = await rpc(`public.save_outdoor_delivery(${j({ id: OUT_DEL1, shop_id: OUT1, business_date: ADDIS_TODAY, note: 'Morning drop', items: outItems })})`);
  ok(Number(del.delivery.total) === 430 && del.already_exists === false,
    'outdoor delivery total is calculated from lines with an editable price');
  const delAgain = await rpc(`public.save_outdoor_delivery(${j({ id: OUT_DEL1, shop_id: OUT1, items: outItems })})`);
  ok(delAgain.already_exists === true &&
    (await db.query(`select count(*)::int n from public.outdoor_deliveries where shop_id='${OUT1}'`)).rows[0].n === 1,
    'offline retry of an outdoor delivery makes no duplicate');
  await expectError(`select public.save_outdoor_delivery(${j({ id: OUT_DEL2, shop_id: OUT1, items: [] })})`,
    /at least one/i, 'outdoor delivery needs at least one line');
  await expectError(`select public.save_outdoor_delivery(${j({ id: OUT_DEL2, shop_id: OUT1, items: [{ price_tag: 'No qty', quantity: '0', unit_price: '5' }] })})`,
    /more than zero/i, 'outdoor delivery line quantity must be more than zero');
  await expectError(`select public.save_outdoor_delivery(${j({ id: OUT_DEL2, shop_id: OUT1, items: [{ quantity: '1', unit_price: '5' }] })})`,
    /price tag/i, 'outdoor delivery line needs a price tag');

  const pay1 = await rpc(`public.save_outdoor_payment(${j({ id: OUT_PAY1, shop_id: OUT1, business_date: ADDIS_TODAY, amount: '150.00', method: 'cash', reference: 'First payment' })})`);
  ok(Number(pay1.amount) === 150 && pay1.method === 'cash' && pay1.already_exists === false,
    'admin records an outdoor cash payment');
  await rpc(`public.save_outdoor_payment(${j({ id: OUT_PAY2, shop_id: OUT1, business_date: ADDIS_TODAY, amount: '50.00', method: 'telebirr', reference: 'TB-7781' })})`);
  const payAgain = await rpc(`public.save_outdoor_payment(${j({ id: OUT_PAY1, shop_id: OUT1, amount: '150.00', method: 'cash' })})`);
  ok(payAgain.already_exists === true &&
    (await db.query(`select count(*)::int n from public.outdoor_payments where shop_id='${OUT1}'`)).rows[0].n === 2,
    'offline retry of an outdoor payment makes no duplicate');
  await expectError(`select public.save_outdoor_payment(${j({ id: 'f3000000-0000-4000-8000-000000000008', shop_id: OUT1, amount: '0', method: 'cash' })})`,
    /more than zero/i, 'outdoor payment amount must be more than zero');
  await expectError(`select public.save_outdoor_payment(${j({ id: 'f3000000-0000-4000-8000-000000000008', shop_id: OUT1, amount: '5', method: 'card' })})`,
    /Cash, Bank or Telebirr/i, 'outdoor payment method must be cash, bank or telebirr');

  let ov = await rpc('public.outdoor_overview()');
  ok(ov.length === 1 && Number(ov[0].delivered) === 430 && Number(ov[0].paid) === 200 &&
     Number(ov[0].balance) === 330 && Number(ov[0].balance_owed) === 330 && Number(ov[0].advance) === 0,
    'outdoor balance = opening + deliveries - payments');

  const st = await rpc(`public.outdoor_statement('${OUT1}')`);
  ok(st.entries.length === 3 && st.entries[0].kind === 'delivery' && Number(st.entries[0].running_balance) === 530 &&
     Number(st.entries[1].running_balance) === 380 && Number(st.entries[2].running_balance) === 330 && Number(st.balance) === 330,
    'statement lists each delivery and payment with a running balance');

  await rpc(`public.save_outdoor_payment(${j({ id: OUT_PAY3, shop_id: OUT1, business_date: ADDIS_TODAY, amount: '400.00', method: 'bank', reference: 'CBE transfer' })})`);
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 600 && Number(ov[0].balance) === -70 && Number(ov[0].balance_owed) === 0 && Number(ov[0].advance) === 70,
    'negative balance is shown as advance and owed balance is zero');
  const ov2 = await rpc('public.outdoor_overview()');
  ok(Number(ov2[0].balance_owed) === 0 && Number(ov2[0].advance) === 70,
    'overview keeps advance separate from balance owed');

  const rep = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(rep.summary.delivered) === 430 && Number(rep.summary.paid) === 600 &&
     Number(rep.summary.balance) === -70 && Number(rep.summary.advance) === 70 && Number(rep.summary.balance_owed) === 0,
    'outdoor report shows delivered, paid, balance owed and advance');
  ok(rep.by_shop.length === 1 && rep.by_shop[0].id === OUT1 && Number(rep.by_shop[0].delivered) === 430 &&
     Number(rep.by_shop[0].paid) === 600 && rep.entries.length === 4 && rep.by_day.length === 1,
    'outdoor report groups per shop, per day and lists entries');
  const repShop = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', '${OUT1}')`);
  ok(repShop.entries.length === 4 && Number(repShop.summary.delivered) === 430,
    'outdoor report filters by shop');
  const repOld = await rpc(`public.outdoor_report('2020-01-01', '2020-01-31')`);
  ok(Number(repOld.summary.delivered) === 0 && Number(repOld.summary.paid) === 0 && Number(repOld.summary.balance) === 100 && repOld.entries.length === 0,
    'outdoor report for another period has no entries and keeps opening balance');
  await expectError(`select public.outdoor_report('2026-12-31', '2026-12-01')`,
    /start date/i, 'outdoor report rejects a reversed range');
});

await asUser(CASH1, async () => {
  await expectError(`select public.save_outdoor_shop(${j({ id: 'f3000000-0000-4000-8000-000000000009', name: 'Hack' })})`,
    /Only an admin/i, 'cashier cannot add an outdoor shop');
  await expectError(`select public.outdoor_overview()`, /Only an admin/i, 'cashier cannot read outdoor overview');
  await expectError(`select public.outdoor_statement('${OUT1}')`, /Only an admin/i, 'cashier cannot read an outdoor statement');
  await expectError(`select public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`, /Only an admin/i, 'cashier cannot read the outdoor report');
  ok((await db.query(`select count(*)::int n from public.outdoor_shops`)).rows[0].n === 0 &&
     (await db.query(`select count(*)::int n from public.outdoor_deliveries`)).rows[0].n === 0 &&
     (await db.query(`select count(*)::int n from public.outdoor_payments`)).rows[0].n === 0,
    'cashier reads no outdoor tables (RLS admin only)');
  await expectError(`insert into public.outdoor_shops (name) values ('Direct')`,
    /row-level security|permission denied/i, 'cashier cannot insert outdoor shops directly');
});
await asUser(ADMIN, async () => {
  await expectError(`insert into public.outdoor_shops (name) values ('Direct')`,
    /row-level security|permission denied/i, 'outdoor shops are written only by the admin RPC');
});

// Branch data is untouched by outdoor records.
ok(await stockOf(SHOP1, PROD1) === stockBeforeOutdoor[0] && await stockOf(SHOP1, PROD2) === stockBeforeOutdoor[1],
  'outdoor deliveries do not change branch stock');
const branchAfterOutdoor = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
ok(JSON.stringify(branchAfterOutdoor.summary) === JSON.stringify(branchBeforeOutdoor.summary),
  'outdoor records do not change branch sales, cash or report totals');

// Outdoor edit / delete / restore + History --------------------------------
await asUser(ADMIN, async () => {
  const editedItems = [
    { category_name: 'Bread', product_id: PROD1, price_tag: 'White bread', unit: 'loaf', quantity: '8', unit_price: '18.00' },
    { category_name: 'Cake', product_id: PROD2, price_tag: 'Chocolate cake', unit: 'piece', quantity: '5', unit_price: '50.00' },
  ];
  const edited = await rpc(`public.admin_save_record('outdoor_delivery', ${j({ id: OUT_DEL1, business_date: ADDIS_TODAY, note: 'Edited drop', items: editedItems })})`);
  ok(Number(edited.total) === 394, 'editing an outdoor delivery recalculates its total');
  const editHist = await histRow(await histId('outdoor_delivery', OUT_DEL1, 'edit'));
  ok(Number(editHist.old_values.total) === 430 && Number(editHist.new_values.total) === 394 &&
     editHist.actor_id === ADMIN && editHist.actor_name === 'Alfiya Admin',
    'outdoor delivery edit saves old and new totals with who in History');
  let ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].delivered) === 394 && Number(ov[0].balance) === -106 && Number(ov[0].advance) === 106,
    'outdoor overview follows the edited delivery total');

  const shopEdit = await rpc(`public.admin_save_record('outdoor_shop', ${j({ id: OUT1, owner_contact: 'Abebe K.', phone: '0911223344', notes: 'Pays on Friday' })})`);
  ok(shopEdit.owner_contact === 'Abebe K.', 'admin edits an outdoor shop');
  const seHist = await histRow(await histId('outdoor_shop', OUT1, 'edit'));
  ok(seHist.old_values.owner_contact === 'Abebe' && seHist.new_values.owner_contact === 'Abebe K.',
    'outdoor shop edit saves old and new values in History');

  const pe = await rpc(`public.admin_save_record('outdoor_payment', ${j({ id: OUT_PAY2, amount: '80.00', method: 'telebirr', reference: 'TB-7781', business_date: ADDIS_TODAY })})`);
  ok(Number(pe.amount) === 80, 'admin edits an outdoor payment');
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 630 && Number(ov[0].balance) === -136,
    'outdoor overview follows the edited payment amount');
  await rpc(`public.admin_save_record('outdoor_payment', ${j({ id: OUT_PAY2, amount: '50.00', method: 'telebirr', reference: 'TB-7781' })})`);

  await expectError(`select public.admin_delete_record('outdoor_payment', '${OUT_PAY3}', 'x')`,
    /3 to 300/i, 'delete reason must have 3 to 300 characters');
  await rpc(`public.admin_delete_record('outdoor_payment', '${OUT_PAY3}', 'Wrong shop payment')`);
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 200 && Number(ov[0].balance) === 294 && Number(ov[0].advance) === 0,
    'deleted outdoor payment leaves overview totals');
  const stDel = await rpc(`public.outdoor_statement('${OUT1}')`);
  ok(stDel.entries.length === 3 && !stDel.entries.some((e) => e.id === OUT_PAY3),
    'deleted outdoor payment leaves the statement');
  const payHistId = await histId('outdoor_payment', OUT_PAY3, 'delete');
  const payHist = await histRow(payHistId);
  ok(Number(payHist.old_values.amount) === 400 && payHist.reason === 'Wrong shop payment' &&
     payHist.actor_id === ADMIN && payHist.actor_name === 'Alfiya Admin' && payHist.new_values.deleted_at !== null,
    'deleted outdoor payment stays in History with who, when and why');
  const restored = await rpc(`public.admin_restore_record(${payHistId})`);
  ok(restored.deleted_at === null && (await histRow(await histId('outdoor_payment', OUT_PAY3, 'restore'))).action === 'restore',
    'restoring an outdoor payment writes a restore row in History');
  await expectError(`select public.admin_restore_record(${payHistId})`,
    /not deleted/i, 'a record cannot be restored twice');
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 600 && Number(ov[0].advance) === 106,
    'restored outdoor payment counts again in overview');

  // Edit the total paid amount of the shop in one action.
  await expectError(`select public.admin_set_outdoor_paid('${OUT1}', -5)`,
    /cannot be negative/i, 'paid amount cannot be negative');
  await expectError(`select public.admin_set_outdoor_paid('${OUT1}', 100, 'card')`,
    /Cash, Bank or Telebirr/i, 'paid amount method must be cash, bank or telebirr');
  const paidUp = await rpc(`public.admin_set_outdoor_paid('${OUT1}', 700, 'cash', '${ADDIS_TODAY}', 'Correction')`);
  ok(Number(paidUp.paid) === 700 && Number(paidUp.changed) === 1,
    'admin raises the total paid amount with one new payment');
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 700 && Number(ov[0].balance) === -206,
    'overview follows the new paid amount');
  const stPaidUp = await rpc(`public.outdoor_statement('${OUT1}')`);
  ok(Number(stPaidUp.paid) === 700 &&
     stPaidUp.entries.some((e) => e.kind === 'payment' && Number(e.amount) === 100 && e.reference === 'Correction'),
    'statement shows the added payment for the paid amount');
  const repPaidUp = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repPaidUp.summary.paid) === 700,
    'report follows the new paid amount');
  const paidSame = await rpc(`public.admin_set_outdoor_paid('${OUT1}', 700)`);
  ok(Number(paidSame.changed) === 0,
    'setting the same paid amount changes nothing');
  const paidDown = await rpc(`public.admin_set_outdoor_paid('${OUT1}', 250)`);
  ok(Number(paidDown.paid) === 250 && Number(paidDown.changed) > 0,
    'admin lowers the total paid amount');
  ov = await rpc('public.outdoor_overview()');
  const corrDeletes = (await db.query(`select count(*)::int n from public.record_history where entity_type='outdoor_payment' and action='delete' and reason like 'Paid amount changed%'`)).rows[0].n;
  const corrEdits = (await db.query(`select count(*)::int n from public.record_history where entity_type='outdoor_payment' and action='edit' and reason like 'Paid amount changed%'`)).rows[0].n;
  ok(Number(ov[0].paid) === 250 && Number(ov[0].balance) === 244 && Number(ov[0].advance) === 0 &&
     corrDeletes >= 1 && corrEdits >= 1,
    'payments are corrected and History keeps the change');
  const repPaidDown = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repPaidDown.summary.paid) === 250,
    'report follows the lowered paid amount');
  await rpc(`public.admin_set_outdoor_paid('${OUT1}', 600)`);
  ov = await rpc('public.outdoor_overview()');
  ok(Number(ov[0].paid) === 600,
    'admin sets the paid amount back to the old total');

  await rpc(`public.admin_delete_record('outdoor_delivery', '${OUT_DEL1}', 'Entered in error')`);
  const repDel = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repDel.summary.delivered) === 0 && Number(repDel.summary.paid) === 600 && repDel.entries.length === 4,
    'deleted outdoor delivery leaves the report totals and entries');
  await rpc(`public.admin_restore_record(${await histId('outdoor_delivery', OUT_DEL1, 'delete')})`);
  const repRes = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repRes.summary.delivered) === 394, 'restored outdoor delivery counts again in the report');

  await rpc(`public.admin_delete_record('outdoor_shop', '${OUT1}', 'Closed account')`);
  ov = await rpc('public.outdoor_overview()');
  const repGone = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(ov.length === 0 && repGone.entries.length === 0 && Number(repGone.summary.delivered) === 0,
    'deleted outdoor shop leaves overview and report');
  await expectError(`select public.outdoor_statement('${OUT1}')`,
    /not found/i, 'statement of a deleted outdoor shop is not available');
  await rpc(`public.admin_restore_record(${await histId('outdoor_shop', OUT1, 'delete')})`);
  ov = await rpc('public.outdoor_overview()');
  ok(ov.length === 1 && Number(ov[0].balance) === -106,
    'restored outdoor shop comes back with its balance');
});

// Cashier cannot call any admin edit / delete / restore RPC, and History is
// admin only.
await asUser(CASH1, async () => {
  await expectError(`select public.admin_save_record('shop', ${j({ id: SHOP1, name: 'Hack' })})`, /Only an admin/i, 'cashier cannot edit a shop');
  await expectError(`select public.admin_delete_record('sale', '${SALE1}', 'Not allowed')`, /Only an admin/i, 'cashier cannot delete a sale');
  await expectError(`select public.admin_restore_record(1)`, /Only an admin/i, 'cashier cannot restore a record');
  await expectError(`select public.admin_edit_sale(${j({ id: SALE1, items: [] })})`, /Only an admin/i, 'cashier cannot edit a sale');
  await expectError(`select public.admin_edit_stock_delivery(${j({ id: SALE1 })})`, /Only an admin/i, 'cashier cannot edit a stock delivery');
  await expectError(`select public.admin_edit_stock_entry(${j({ id: SALE1 })})`, /Only an admin/i, 'cashier cannot edit a stock entry');
  await expectError(`select public.admin_set_outdoor_paid('${OUT1}', 100)`, /Only an admin/i, 'cashier cannot edit the outdoor paid amount');
  ok((await db.query(`select count(*)::int n from public.record_history`)).rows[0].n === 0,
    'History is read by the admin only (RLS)');
  await expectError(`insert into public.record_history (entity_type, entity_id, action) values ('shop', '${SHOP1}', 'edit')`,
    /row-level security|permission denied/i, 'cashier cannot write History directly');
});

// Seeded test records for category, price tag, shop and cashier -------------
await db.exec(`insert into auth.users (id, email) values ('${CASH3}', 'new@alfiya.et')`);
await db.exec(`insert into public.categories (id, name, sort_order) values ('${CAT_NEW}', 'TestCat', 9)`);
await db.exec(`insert into public.products (id, category_id, name, price, unit, is_active) values ('${TAG_NEW}', '${CAT_NEW}', 'TestTag', 30.00, 'piece', true)`);
await db.exec(`insert into public.shops (id, name) values ('${SHOP3}', 'Branch 3')`);
await db.exec(`set role service_role; update public.profiles set full_name='New Cashier', shop_id='${SHOP1}', can_fill_stock=false where id='${CASH3}'; insert into public.shop_stock (shop_id, product_id, quantity) values ('${SHOP1}', '${TAG_NEW}', 10); reset role;`);

await asUser(CASH1, async () => {
  const r = await rpc(`public.create_sale('${saleArgs(SALE_TAG, { cash_received: '100.00', items: [line(TAG_NEW, 1)] })}'::jsonb)`);
  ok(Number(r.sale.total) === 30, 'cashier can sell a new price tag');
});
await stockOf(SHOP1, TAG_NEW);

// Category -----------------------------------------------------------------
await asUser(ADMIN, async () => {
  const cat = await rpc(`public.admin_save_record('category', ${j({ id: CAT_NEW, name: 'TestCat 2', reason: 'Fix name' })})`);
  ok(cat.name === 'TestCat 2', 'admin edits a category');
  const ch = await histRow(await histId('category', CAT_NEW, 'edit'));
  ok(ch.old_values.name === 'TestCat' && ch.new_values.name === 'TestCat 2' && ch.reason === 'Fix name' && ch.actor_id === ADMIN,
    'category edit saves old and new values in History');
  await asUser(CASH1, async () => {
    const seen = (await db.query(`select name from public.categories where id='${CAT_NEW}'`)).rows;
    ok(seen.length === 1 && seen[0].name === 'TestCat 2', 'cashier sees the edited category name');
  });
  await rpc(`public.admin_delete_record('category', '${CAT_NEW}', 'Wrong category')`);
  const row = (await db.query(`select deleted_at, deleted_by, delete_reason, is_active from public.categories where id='${CAT_NEW}'`)).rows[0];
  ok(row.deleted_at !== null && row.deleted_by === ADMIN && row.delete_reason === 'Wrong category' && row.is_active === false,
    'deleting a category is a soft delete');
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.categories where id='${CAT_NEW}'`)).rows[0].n === 0,
      'deleted category leaves the cashier selection');
    const sold = (await db.query(`select category_name, product_name from public.sale_items where sale_id='${SALE_TAG}'`)).rows[0];
    ok(sold.category_name === 'TestCat' && sold.product_name === 'TestTag',
      'old sale lines keep the category and price tag names');
  });
  const chDel = await histRow(await histId('category', CAT_NEW, 'delete'));
  ok(chDel.reason === 'Wrong category' && chDel.old_values.deleted_at === null && chDel.new_values.deleted_at !== null,
    'category delete is kept in History with reason and who');
  await rpc(`public.admin_restore_record(${await histId('category', CAT_NEW, 'delete')})`);
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.categories where id='${CAT_NEW}'`)).rows[0].n === 1,
      'restored category comes back in the cashier selection');
  });
});

// Price tag ----------------------------------------------------------------
await asUser(CASH1, async () => {
  ok((await db.query(`select count(*)::int n from public.products where id='${TAG_NEW}'`)).rows[0].n === 1,
    'cashier sees the active price tag');
});
await asUser(ADMIN, async () => {
  const phBefore = (await db.query(`select count(*)::int n from public.price_history where product_id='${TAG_NEW}'`)).rows[0].n;
  const tag = await rpc(`public.admin_save_record('price_tag', ${j({ id: TAG_NEW, name: 'TestTag 2', price: '35.00', unit: 'piece', reason: 'Price up' })})`);
  ok(Number(tag.price) === 35 && tag.name === 'TestTag 2', 'admin edits a price tag');
  const ph = (await db.query(`select old_price, new_price, changed_by from public.price_history where product_id='${TAG_NEW}' order by id desc limit 1`)).rows[0];
  ok((await db.query(`select count(*)::int n from public.price_history where product_id='${TAG_NEW}'`)).rows[0].n === phBefore + 1 &&
     Number(ph.old_price) === 30 && Number(ph.new_price) === 35 && ph.changed_by === ADMIN,
    'price tag edit writes price history');
  const th = await histRow(await histId('price_tag', TAG_NEW, 'edit'));
  ok(Number(th.old_values.price) === 30 && Number(th.new_values.price) === 35 && th.actor_id === ADMIN,
    'price tag edit saves old and new values in History');
  await rpc(`public.admin_delete_record('price_tag', '${TAG_NEW}', 'No longer sold')`);
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.products where id='${TAG_NEW}'`)).rows[0].n === 0,
      'deleted price tag leaves the cashier selection');
    ok((await db.query(`select product_name from public.sale_items where sale_id='${SALE_TAG}'`)).rows[0].product_name === 'TestTag',
      'old sale lines keep the old price tag name');
  });
  await rpc(`public.admin_restore_record(${await histId('price_tag', TAG_NEW, 'delete')})`);
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.products where id='${TAG_NEW}'`)).rows[0].n === 1,
      'restored price tag comes back in the cashier selection');
  });
});

// Shop ---------------------------------------------------------------------
await asUser(ADMIN, async () => {
  const sh = await rpc(`public.admin_save_record('shop', ${j({ id: SHOP3, name: 'Branch Three', phone: '0900', reason: 'Rename' })})`);
  ok(sh.name === 'Branch Three' && sh.phone === '0900', 'admin edits a branch shop');
  const shHist = await histRow(await histId('shop', SHOP3, 'edit'));
  ok(shHist.old_values.name === 'Branch 3' && shHist.new_values.name === 'Branch Three',
    'shop edit saves old and new values in History');
  await rpc(`public.admin_delete_record('shop', '${SHOP3}', 'Closed branch')`);
  const row = (await db.query(`select name, is_active, deleted_at, delete_reason from public.shops where id='${SHOP3}'`)).rows[0];
  ok(row.deleted_at !== null && row.is_active === false && row.delete_reason === 'Closed branch' && row.name === 'Branch Three',
    'deleting a branch shop is a soft delete and keeps its name');
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.shops where id='${SHOP3}'`)).rows[0].n === 0,
      'deleted shop is not in the cashier shop list');
  });
  await rpc(`public.admin_restore_record(${await histId('shop', SHOP3, 'delete')})`);
  const back = (await db.query(`select is_active, deleted_at from public.shops where id='${SHOP3}'`)).rows[0];
  ok(back.deleted_at === null && back.is_active === true, 'restored branch shop is active again');
});

// Cashier ------------------------------------------------------------------
await asUser(CASH3, async () => {
  ok((await db.query(`select count(*)::int n from public.profiles where id='${CASH3}'`)).rows[0].n === 1,
    'new cashier can read their own profile');
});
await asUser(ADMIN, async () => {
  const c = await rpc(`public.admin_save_record('cashier', ${j({ id: CASH3, full_name: 'New Cashier 2', can_discount: true, reason: 'Give discount right' })})`);
  ok(c.full_name === 'New Cashier 2' && c.can_discount === true && c.can_fill_stock === false,
    'admin edits a cashier and keeps untouched rights');
  const cHist = await histRow(await histId('cashier', CASH3, 'edit'));
  ok(cHist.old_values.full_name === 'New Cashier' && cHist.new_values.full_name === 'New Cashier 2' && cHist.new_values.can_discount === true,
    'cashier edit saves old and new values in History');
  await expectError(`select public.admin_delete_record('cashier', '${ADMIN}', 'Delete myself')`,
    /own account/i, 'admin cannot delete their own account');
  await rpc(`public.admin_delete_record('cashier', '${CASH3}', 'Left the shop')`);
  const row = (await db.query(`select is_active, deleted_at, delete_reason from public.profiles where id='${CASH3}'`)).rows[0];
  ok(row.deleted_at !== null && row.is_active === false && row.delete_reason === 'Left the shop',
    'deleting a cashier disables the account and is a soft delete');
  await asUser(CASH3, async () => {
    ok((await db.query(`select count(*)::int n from public.profiles where id='${CASH3}'`)).rows[0].n === 0,
      'deleted cashier cannot read their profile or log in again');
  });
  await rpc(`public.admin_restore_record(${await histId('cashier', CASH3, 'delete')})`);
  await asUser(CASH3, async () => {
    ok((await db.query(`select count(*)::int n from public.profiles where id='${CASH3}'`)).rows[0].n === 1,
      'restored cashier can read their profile again');
  });
});

// Money entry --------------------------------------------------------------
await asUser(ADMIN, async () => {
  const m = await rpc(`public.admin_save_record('money_entry', ${j({ id: ME_INCOME_CASH, amount: '120.00', reason: 'Cake order deposit', entry_type: 'income', paid_by: 'cash', business_date: ADDIS_TODAY })})`);
  ok(Number(m.amount) === 120 && m.status === 'active', 'admin edits a money entry');
  const mh = await histRow(await histId('money_entry', ME_INCOME_CASH, 'edit'));
  ok(Number(mh.old_values.amount) === 80 && Number(mh.new_values.amount) === 120 && mh.actor_id === ADMIN,
    'money entry edit saves old and new values in History');
  let rep = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(rep.summary.income_total) === 330, 'report uses the edited money entry amount');
  await rpc(`public.admin_delete_record('money_entry', '${ME_INCOME_CASH}', 'Duplicate entry')`);
  rep = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(rep.summary.income_total) === 210 && rep.entries.length === 4 && !rep.entries.some((e) => e.id === ME_INCOME_CASH),
    'deleted money entry leaves report totals and list');
  await rpc(`public.admin_restore_record(${await histId('money_entry', ME_INCOME_CASH, 'delete')})`);
  rep = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(rep.summary.income_total) === 330 && rep.entries.length === 5 && rep.entries.some((e) => e.id === ME_INCOME_CASH),
    'restored money entry counts again in the report');
});
await expectError(`update public.money_entries set amount = 5 where id='${ME_INCOME_CASH}'`,
  /void a wrong entry|cannot be changed/i, 'restored money entry is still protected from direct edits');

// Sale edit -----------------------------------------------------------------
await asUser(CASH1, async () => {
  const r = await rpc(`public.create_sale('${saleArgs(SALE_EDIT, { cash_received: '350.00', items: [line(PROD1, 4), line(PROD2, 1)] })}'::jsonb)`);
  ok(Number(r.sale.total) === 330 && r.sale.receipt_edited === false, 'cashier saves a sale for edit tests');
});
const stockAfterSale = [await stockOf(SHOP1, PROD1), await stockOf(SHOP1, PROD2)];

await asUser(ADMIN, async () => {
  const repBefore = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  const before = Number(repBefore.summary.total);

  await expectError(`select public.admin_edit_sale(${j({ id: SALE_EDIT, items: [{ product_id: PROD2, quantity: '999' }], cash_received: '99999' })})`,
    /Not enough stock/i, 'sale edit fails when stock is not enough');
  ok(await stockOf(SHOP1, PROD2) === stockAfterSale[1] &&
     Number((await db.query(`select total from public.sales where id='${SALE_EDIT}'`)).rows[0].total) === 330,
    'failed sale edit changes nothing (stock and total stay)');

  const edit = await rpc(`public.admin_edit_sale(${j({ id: SALE_EDIT, items: [{ product_id: PROD1, quantity: '2', unit_price: '15.00' }, { product_id: PROD2, quantity: '1', unit_price: '250.00' }], discount_amount: '0', cash_received: '300.00', payment_method: 'cash', business_date: ADDIS_TODAY, reason: 'Customer changed order' })})`);
  const es = edit.sale;
  ok(Number(es.total) === 280 && es.receipt_edited === true && Number(es.change_amount) === 20,
    'sale edit recalculates total and change');
  ok(Number(es.receipt_snapshot.total) === 280 && es.receipt_snapshot.edited === true &&
     Number(es.original_receipt_snapshot.total) === 330 &&
     es.original_receipt_snapshot.lines.some((i) => i.product_id === PROD1 && Number(i.quantity) === 4),
    'edited receipt is marked EDITED and keeps the original snapshot');
  ok(await stockOf(SHOP1, PROD1) === stockAfterSale[0] + 2 && await stockOf(SHOP1, PROD2) === stockAfterSale[1],
    'sale edit returns the removed quantity to stock');
  const items = (await db.query(`select product_id, quantity, unit_price, line_total from public.sale_items where sale_id='${SALE_EDIT}' order by product_id`)).rows;
  ok(items.length === 2, 'sale edit replaces the sale lines');
  const mv = (await db.query(`select movement_type, quantity_change, reference_id from public.stock_movements where reference_id='${SALE_EDIT}' and movement_type='sale' order by id desc limit 1`)).rows[0];
  ok(Number(mv.quantity_change) === 2 && mv.reference_id === SALE_EDIT, 'sale edit writes a stock correction row');
  const repEdited = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repEdited.summary.total) === before - 50, 'admin report total follows the edited sale');
  const sh = await histRow(await histId('sale', SALE_EDIT, 'edit'));
  ok(Number(sh.old_values.total) === 330 && sh.new_values.receipt_edited === true && sh.reason === 'Customer changed order' && sh.actor_id === ADMIN,
    'sale edit saves old values and actor in History');
  ok(Number(sh.new_values.total) === 280 && sh.new_values.original_receipt_snapshot !== null,
    'sale edit History keeps the original snapshot');

  const del = await rpc(`public.admin_delete_record('sale', '${SALE_EDIT}', 'Wrong order')`);
  ok(del.deleted_at !== null && del.delete_reason === 'Wrong order', 'deleting a receipt is a soft delete');
  ok(await stockOf(SHOP1, PROD1) === stockAfterSale[0] + 4 && await stockOf(SHOP1, PROD2) === stockAfterSale[1] + 1,
    'deleting a sale returns all its stock in the same step');
  const repDeleted = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repDeleted.summary.total) === before - 330 &&
     !repDeleted.entries.some((e) => e.id === SALE_EDIT) &&
     repDeleted.by_price_tag.every((t) => Number(t.quantity) >= 0),
    'deleted sale leaves report totals, entries and price tag totals');
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.sales where id='${SALE_EDIT}'`)).rows[0].n === 0,
      'deleted sale is hidden from the cashier');
  });
  const delHistId = await histId('sale', SALE_EDIT, 'delete');
  const dh = await histRow(delHistId);
  ok(dh.reason === 'Wrong order' && dh.actor_id === ADMIN && dh.actor_name === 'Alfiya Admin' && dh.old_values.receipt_edited === true,
    'deleted receipt stays in History with who, when and why');
  await rpc(`public.admin_restore_record(${delHistId})`);
  ok(await stockOf(SHOP1, PROD1) === stockAfterSale[0] + 2 && await stockOf(SHOP1, PROD2) === stockAfterSale[1],
    'restoring a sale takes its stock again');
  const repRestored = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repRestored.summary.total) === before - 50,
    'restored sale counts again in the report');
  await asUser(CASH1, async () => {
    ok((await db.query(`select count(*)::int n from public.sales where id='${SALE_EDIT}'`)).rows[0].n === 1,
      'restored sale is visible to the cashier again');
  });
  await expectError(`select public.admin_restore_record(${delHistId})`,
    /not deleted/i, 'a restored sale cannot be restored twice');
});

// Stock delivery edit / delete / restore ------------------------------------
const sdRow = (await db.query(`select id, shop_id from public.stock_deliveries where shop_id='${SHOP1}' and deleted_at is null order by created_at desc limit 1`)).rows[0];
await asUser(ADMIN, async () => {
  const item = (await db.query(`select product_id, quantity from public.stock_delivery_items where delivery_id='${sdRow.id}'`)).rows[0];
  const prod = item.product_id;
  const qty0 = Number(item.quantity);
  const s0 = await stockOf(SHOP1, prod);
  const rep0 = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  const updated = await rpc(`public.admin_edit_stock_delivery(${j({ id: sdRow.id, business_date: ADDIS_TODAY, note: 'Counted again', items: [{ product_id: prod, quantity: String(qty0 - 4) }], reason: 'Miscount' })})`);
  ok(updated.delivery.id === sdRow.id, 'admin edits a stock delivery');
  ok(await stockOf(SHOP1, prod) === s0 - 4, 'editing a stock delivery corrects stock by the difference');
  const h = await histRow(await histId('stock_delivery', sdRow.id, 'edit'));
  ok(h.reason === 'Miscount' && h.actor_id === ADMIN && h.new_values.note === 'Counted again',
    'stock delivery edit saves old and new values in History');
  const del = await rpc(`public.admin_delete_record('stock_delivery', '${sdRow.id}', 'Wrong branch')`);
  ok(del.deleted_at !== null && await stockOf(SHOP1, prod) === s0 - 4 - (qty0 - 4),
    'deleting a stock delivery removes its quantity from stock');
  ok((await db.query(`select count(*)::int n from public.stock_deliveries where id='${sdRow.id}' and deleted_at is null`)).rows[0].n === 0,
    'deleted stock delivery leaves the list');
  const repDel = await rpc(`public.admin_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Number(repDel.summary.total) === Number(rep0.summary.total), 'stock delivery delete does not change sales totals');
  await rpc(`public.admin_restore_record(${await histId('stock_delivery', sdRow.id, 'delete')})`);
  ok(await stockOf(SHOP1, prod) === s0 - 4, 'restoring a stock delivery adds its quantity back to stock');
});

// Stock entry edit / delete / restore ---------------------------------------
const seRow = (await db.query(`select id, shop_id, product_id, movement_type, quantity_change from public.stock_entries where shop_id='${SHOP1}' and deleted_at is null and movement_type='damage' order by created_at desc limit 1`)).rows[0];
await asUser(ADMIN, async () => {
  const prod = seRow.product_id;
  const q0 = Number(seRow.quantity_change);
  const s0 = await stockOf(SHOP1, prod);
  const updated = await rpc(`public.admin_edit_stock_entry(${j({ id: seRow.id, movement_type: 'damage', quantity: String(Math.abs(q0) + 1), note: 'More damaged', reason: 'Recount' })})`);
  ok(Number(updated.quantity_change) === -(Math.abs(q0) + 1) && await stockOf(SHOP1, prod) === s0 - 1,
    'editing a stock entry corrects stock by the difference');
  const h = await histRow(await histId('stock_entry', seRow.id, 'edit'));
  ok(Number(h.old_values.quantity_change) === q0 && Number(h.new_values.quantity_change) === -(Math.abs(q0) + 1) && h.actor_id === ADMIN,
    'stock entry edit saves old and new values in History');
  await rpc(`public.admin_delete_record('stock_entry', '${seRow.id}', 'Entered twice')`);
  ok(await stockOf(SHOP1, prod) === s0 - 1 + Math.abs(q0) + 1,
    'deleting a stock entry reverses its stock effect');
  await rpc(`public.admin_restore_record(${await histId('stock_entry', seRow.id, 'delete')})`);
  ok(await stockOf(SHOP1, prod) === s0 - 1, 'restoring a stock entry applies its effect again');
});

// Delete and recreate the same name, delete forever, outdoor details, photo delete.
const CAT_REUSE_DEL = 'f1000000-0000-4000-8000-000000000091';
const CAT_REUSE_NEW = 'f1000000-0000-4000-8000-000000000092';
const OUT_DEL3 = 'f3000000-0000-4000-8000-000000000093';
await asUser(ADMIN, async () => {
  await db.exec(`insert into public.categories (id, name, sort_order) values ('${CAT_REUSE_DEL}', 'ReuseCat', 90)`);
  await rpc(`public.admin_delete_record('category', '${CAT_REUSE_DEL}', 'Wrong name')`);
  await db.exec(`insert into public.categories (id, name, sort_order) values ('${CAT_REUSE_NEW}', 'ReuseCat', 90)`);
  ok((await db.query(`select count(*)::int n from public.categories where id='${CAT_REUSE_NEW}'`)).rows[0].n === 1,
    'a deleted category name can be used again');
  const catHist = await histId('category', CAT_REUSE_DEL, 'delete');
  const purged = await rpc(`public.admin_purge_record(${catHist})`);
  ok(purged.permanently_removed === true &&
     (await db.query(`select count(*)::int n from public.record_history where entity_type='category' and entity_id='${CAT_REUSE_DEL}'`)).rows[0].n === 0 &&
     (await db.query(`select count(*)::int n from public.categories where id='${CAT_REUSE_DEL}'`)).rows[0].n === 0,
    'delete forever removes a deleted category and its History rows');

  await rpc(`public.save_outdoor_delivery(${j({ id: OUT_DEL3, shop_id: OUT1, business_date: ADDIS_TODAY, place: 'Kera shop', note: 'With place', items: [{ category_name: 'Bread', product_id: PROD1, price_tag: 'White bread', unit: 'loaf', quantity: '2', unit_price: '18.00' }] })})`);
  const st = await rpc(`public.outdoor_statement('${OUT1}')`);
  const row = st.entries.find((e) => e.id === OUT_DEL3);
  ok(row && row.place === 'Kera shop' && row.items.length === 1 && row.items[0].price_tag === 'White bread' && Number(row.items[0].unit_price) === 18,
    'outdoor statement keeps place and product details');
  const rep = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', '${OUT1}')`);
  const rrow = rep.entries.find((e) => e.id === OUT_DEL3);
  ok(rrow && rrow.place === 'Kera shop' && rrow.items.length === 1 && Number(rrow.items[0].line_total) === 36 && /18\.00/.test(rrow.description),
    'outdoor report entries keep place and product details');
  const edit = await rpc(`public.admin_save_record('outdoor_delivery', ${j({ id: OUT_DEL3, business_date: ADDIS_TODAY, place: 'New place', note: 'Edited', items: [{ category_name: 'Bread', product_id: PROD1, price_tag: 'White bread', unit: 'loaf', quantity: '2', unit_price: '18.00' }] })})`);
  ok(edit.place === 'New place', 'outdoor delivery edit keeps the place');
  await rpc(`public.admin_delete_record('outdoor_delivery', '${OUT_DEL3}', 'Entered by mistake')`);
  const delHist = await histId('outdoor_delivery', OUT_DEL3, 'delete');
  await rpc(`public.admin_purge_record(${delHist})`);
  ok((await db.query(`select count(*)::int n from public.outdoor_deliveries where id='${OUT_DEL3}'`)).rows[0].n === 0 &&
     (await db.query(`select count(*)::int n from public.record_history where entity_id='${OUT_DEL3}'`)).rows[0].n === 0,
    'delete forever removes an outdoor delivery and its History rows');

  const photoDel = await rpc(`public.admin_delete_sale_payment_photo('${SALE_PHOTO}')`);
  ok(photoDel.payment_photo_path === null &&
     (photoDel.receipt_snapshot === null || photoDel.receipt_snapshot.payment_photo_path === null),
    'admin removes the transfer photo from the receipt and snapshot');
  const storageDel = await db.query(`delete from storage.objects where bucket_id='payment-proofs' and name='${CASH1}/proof.jpg' returning id`);
  ok(storageDel.rows.length === 1, 'admin can delete the transfer photo file');
});
await asUser(CASH1, async () => {
  await expectError(`select public.admin_delete_sale_payment_photo('${SALE_PHOTO}')`,
    /Only an admin/i, 'cashier cannot delete a transfer photo');
  await db.exec(`insert into storage.objects (bucket_id, name) values ('payment-proofs', '${CASH1}/changed-photo.jpg')`);
  const own = await db.query(`delete from storage.objects where bucket_id='payment-proofs' and name='${CASH1}/changed-photo.jpg' returning id`);
  ok(own.rows.length === 1, 'cashier can remove a photo upload from the own folder');
});
await asUser(CASH2, async () => {
  await db.exec(`insert into storage.objects (bucket_id, name) values ('payment-proofs', '${CASH2}/kept.jpg')`);
});
await asUser(CASH1, async () => {
  const other = await db.query(`delete from storage.objects where bucket_id='payment-proofs' and name='${CASH2}/kept.jpg' returning id`);
  ok(other.rows.length === 0, 'cashier cannot delete a photo in another folder');
});
await asUser(ADMIN, async () => {
  const adminDel = await db.query(`delete from storage.objects where bucket_id='payment-proofs' and name='${CASH2}/kept.jpg' returning id`);
  ok(adminDel.rows.length === 1, 'admin can delete a payment photo file');
});

// Sales person role: outdoor interface and receipts only ---------------------
const SP1 = 'f5000000-0000-4000-8000-000000000001';
const OUT_DEL_SP = 'f5000000-0000-4000-8000-000000000002';
const OUT_PAY_SP = 'f5000000-0000-4000-8000-000000000003';
await db.exec(`insert into auth.users (id, email) values ('${SP1}', 'dawit@alfiya.et')`);
await db.exec(`reset role; select set_config('request.jwt.claim.sub', '', false); select set_config('request.jwt.claim.role', '', false); set role service_role; update public.profiles set role='sales_person', full_name='Dawit Sales' where id='${SP1}'; reset role;`);
await asUser(SP1, async () => {
  ok((await db.query(`select count(*)::int n from public.outdoor_shops`)).rows[0].n >= 1,
    'sales person reads outdoor shops');
  ok((await db.query(`select count(*)::int n from public.outdoor_deliveries`)).rows[0].n >= 1,
    'sales person reads outdoor deliveries');
  ok((await db.query(`select count(*)::int n from public.outdoor_payments`)).rows[0].n >= 1,
    'sales person reads outdoor payments');
  ok((await db.query(`select count(*)::int n from public.sales`)).rows[0].n >= 1,
    'sales person reads branch receipts');
  ok((await db.query(`select count(*)::int n from public.sale_items`)).rows[0].n >= 1,
    'sales person reads receipt lines');
  ok((await db.query(`select count(*)::int n from public.categories`)).rows[0].n >= 1,
    'sales person reads active categories for outdoor deliveries');
  ok((await db.query(`select count(*)::int n from public.products`)).rows[0].n >= 1,
    'sales person reads active price tags for outdoor deliveries');
  ok((await db.query(`select id from public.profiles`)).rows.length === 1,
    'sales person reads only own profile');
  ok((await db.query(`select * from public.money_entries`)).rows.length === 0,
    'sales person cannot read money entries');
  ok((await db.query(`select * from public.audit_log`)).rows.length === 0,
    'sales person cannot read the audit log');
  ok((await db.query(`select * from public.record_history`)).rows.length === 0,
    'sales person cannot read History');
  await expectError(`insert into public.outdoor_deliveries (id, shop_id, business_date, total) values (gen_random_uuid(), '${OUT1}', current_date, 5)`,
    /row-level security|permission denied/i, 'sales person cannot write outdoor tables directly');
  await expectError(`select public.save_outdoor_shop(${j({ id: 'f5000000-0000-4000-8000-000000000009', name: 'Hack' })})`,
    /Only an admin/i, 'sales person cannot add an outdoor shop');
  await expectError(`select public.admin_save_record('outdoor_payment', ${j({ id: OUT_PAY1, amount: '1.00' })})`,
    /Only an admin/i, 'sales person cannot edit an outdoor record');
  await expectError(`select public.admin_delete_record('outdoor_payment', '${OUT_PAY1}', 'Not allowed')`,
    /Only an admin/i, 'sales person cannot delete an outdoor record');
  await expectError(`select public.admin_set_outdoor_paid('${OUT1}', 100)`,
    /Only an admin/i, 'sales person cannot edit the paid amount');
  await expectError(`select public.sales_person_activity('${SP1}')`,
    /Only an admin/i, 'sales person cannot read the activity report');

  const ov = await rpc('public.outdoor_overview()');
  ok(ov.length >= 1, 'sales person can open the outdoor overview');
  const st = await rpc(`public.outdoor_statement('${OUT1}')`);
  ok(st.entries.length >= 1, 'sales person can open an outdoor statement');
  const rep = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}')`);
  ok(Array.isArray(rep.entries), 'sales person can open the outdoor report');

  const del = await rpc(`public.save_outdoor_delivery(${j({ id: OUT_DEL_SP, shop_id: OUT1, business_date: ADDIS_TODAY, place: 'Sales place', note: 'By sales person', items: [{ category_name: 'Bread', product_id: PROD1, price_tag: 'White bread', unit: 'loaf', quantity: '3', unit_price: '18.00' }] })})`);
  ok(del.already_exists === false && Number(del.delivery.total) === 54 && del.delivery.created_by === SP1,
    'sales person adds an outdoor delivery and it keeps their id');
  const pay = await rpc(`public.save_outdoor_payment(${j({ id: OUT_PAY_SP, shop_id: OUT1, business_date: ADDIS_TODAY, amount: '40.00', method: 'cash', reference: 'Collected' })})`);
  ok(pay.already_exists === false && Number(pay.amount) === 40 && pay.created_by === SP1,
    'sales person adds an outdoor payment and it keeps their id');
  const st2 = await rpc(`public.outdoor_statement('${OUT1}')`);
  const stEntry = st2.entries.find((e) => e.id === OUT_DEL_SP);
  ok(stEntry && stEntry.created_by === SP1 && stEntry.created_by_name === 'Dawit Sales' && stEntry.place === 'Sales place',
    'outdoor statement shows who added the delivery');
  const rep2 = await rpc(`public.outdoor_report('${ADDIS_TODAY}', '${ADDIS_TODAY}', '${OUT1}')`);
  const repEntry = rep2.entries.find((e) => e.id === OUT_PAY_SP);
  ok(repEntry && repEntry.created_by === SP1 && repEntry.created_by_name === 'Dawit Sales',
    'outdoor report shows who added the payment');

  await db.query(`select public.log_login()`);
  ok(true, 'sales person login is recorded');
});
await asUser(ADMIN, async () => {
  const act = await rpc(`public.sales_person_activity('${SP1}')`);
  ok(act.profile.full_name === 'Dawit Sales' && act.profile.role === 'sales_person',
    'admin activity report returns the sales person profile');
  ok(Number(act.summary.delivered) === 54 && Number(act.summary.paid) === 40 &&
     Number(act.summary.delivery_count) === 1 && Number(act.summary.payment_count) === 1,
    'admin sees the sales person delivery and payment totals');
  ok(act.deliveries.length === 1 && act.deliveries[0].shop_name === 'Kera Mini Market' &&
     act.deliveries[0].items.length === 1 && act.deliveries[0].items[0].price_tag === 'White bread' && act.deliveries[0].place === 'Sales place',
    'admin activity report keeps delivery shop, place and product lines');
  ok(act.payments.length === 1 && act.payments[0].method === 'cash' && act.payments[0].reference === 'Collected',
    'admin activity report lists payments');
  ok(Number(act.summary.logins_count) >= 1 && act.logins.length >= 1,
    'admin sees when the sales person signed in');
  ok(act.actions.some((a) => a.action === 'outdoor.delivery_created') &&
     act.actions.some((a) => a.action === 'outdoor.payment_created'),
    'admin sees the outdoor actions of the sales person');

  await expectError(`select public.admin_delete_sales_person('${SP1}', 'x')`,
    /3 to 300/i, 'sales person delete needs a reason');
  await rpc(`public.admin_delete_sales_person('${SP1}', 'Left the company')`);
  const row = (await db.query(`select is_active, deleted_at, delete_reason from public.profiles where id='${SP1}'`)).rows[0];
  ok(row.deleted_at !== null && row.is_active === false && row.delete_reason === 'Left the company',
    'deleting a sales person disables the account and is a soft delete');
  const delHistId = await histId('cashier', SP1, 'delete');
  const spHist = await histRow(delHistId);
  ok(spHist.old_values.role === 'sales_person' && spHist.actor_id === ADMIN,
    'deleted sales person stays in History with role and who');
  await asUser(SP1, async () => {
    ok((await db.query(`select count(*)::int n from public.profiles where id='${SP1}'`)).rows[0].n === 0,
      'deleted sales person cannot read their profile');
    await expectError(`select public.outdoor_overview()`, /Only an admin/i,
      'deleted sales person cannot use the outdoor interface');
    ok((await db.query(`select count(*)::int n from public.sales`)).rows[0].n === 0,
      'deleted sales person cannot read receipts');
  });
  await rpc(`public.admin_restore_record(${delHistId})`);
  await asUser(SP1, async () => {
    ok((await db.query(`select count(*)::int n from public.profiles where id='${SP1}'`)).rows[0].n === 1,
      'restored sales person can use their account again');
  });
});

// History is admin-read and RLS is on for every table.
await asUser(ADMIN, async () => {
  const rows = await db.query(`select entity_type, action from public.record_history`);
  ok(rows.rows.length > 15 && rows.rows.some((r) => r.action === 'restore') && rows.rows.some((r) => r.action === 'edit'),
    'History holds edit, delete and restore rows');
});
ok((await db.query(`select count(*)::int as n from pg_tables where schemaname='public' and rowsecurity = false`)).rows[0].n === 0,
  'RLS is on for the outdoor and history tables too');

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
