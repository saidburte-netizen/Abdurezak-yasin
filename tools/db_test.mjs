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

// Supabase gives service_role full table access by default.
await db.exec(`grant all on all tables in schema public to service_role; grant all on all sequences in schema public to service_role;`);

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

ok((await db.query(`select id from storage.buckets order by id`)).rows.length === 2,
  'product-images and branding buckets exist');
ok((await db.query(`select count(*)::int as n from pg_policies where schemaname='storage'`)).rows[0].n === 3,
  'three storage write policies exist');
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

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
