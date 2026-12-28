# Alfiya Bread and Cake House

Sales, stock and receipt system for Alfiya. One Flutter codebase for Android
phones and Windows desktop. Backend is Supabase (Postgres, Auth, Row Level
Security, Storage, Edge Functions).

**Status: Phase 1 of 3 is done.** Phase 2 adds sales, stock ledger, printing
and offline sync. Phase 3 adds the dashboard, reports, daily closing and
settings screens.

## What works now (Phase 1)

- CI workflow: database migration and RLS checks, format check, code
  generation, `flutter analyze`, `flutter test`, Android release APK and AAB,
  Windows release zip. Both builds upload as artifacts.
- Blue and white Alfiya theme, responsive layout (navigation rail on desktop,
  bottom bar on phones), loading / empty / error / offline states.
- Sign in with email and password. Public sign up is off.
- Role guard: admin and cashier see different screens.
- Admin creates a cashier (name, email, password, shop, permissions) through
  the `admin-create-cashier` Edge Function. The function checks that the caller
  is an active admin.
- Admin edits a cashier, changes permissions, reassigns the shop, resets the
  password, and disables or enables the account through the
  `admin-manage-cashier` Edge Function.
- A disabled cashier is blocked right away: the account is banned in Auth, RLS
  stops all reads and writes, and the open app signs out through Realtime.
- Shops, categories and products: add, edit, enable or disable. Product images
  go to the `product-images` Storage bucket. Price history is recorded by a
  database trigger.
- Database schema, Row Level Security on every table, storage rules, audit log,
  triggers and seed data are versioned in `supabase/migrations/`.
- Local SQLite cache tables (Drift) are ready for the offline queue in Phase 2.
- 53 unit and widget tests cover validators, money formatting, Addis Ababa
  business dates, error mapping, model parsing and core widgets.

## Requirements

- Flutter stable (built with Flutter 3.50.4, Dart 3.14)
- A Supabase project
- Supabase CLI (optional, for CLI deploy)
- GitHub repository with Actions enabled
- Java 17 only for Android release builds

## Supabase setup

### 1. Create the project

Create a project at supabase.com. Keep the database password safe.

### 2. Run the database migrations

Option A, with the Supabase CLI:

```bash
supabase link --project-ref <your-project-ref>
supabase db push
```

Option B, in the Supabase dashboard SQL Editor: run the three files in
`supabase/migrations/` in order:

1. `20261228000001_schema.sql`
2. `20261228000002_rls.sql`
3. `20261228000003_storage.sql`

The migrations create the tables, enums, indexes, helper functions, RLS
policies, triggers, the `product-images` and `branding` Storage buckets, and
seed two categories (Bread, Cake) and the settings row.

### 3. Deploy the Edge Functions

```bash
supabase functions deploy admin-create-cashier
supabase functions deploy admin-manage-cashier
```

Both functions use the project's built-in secrets: `SUPABASE_URL`,
`SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY`. Do not add the service role
key to the app.

### 4. Disable public sign up

In the dashboard: Authentication → Sign In / Providers → Email. Turn off
"Allow new users to sign up". Cashier accounts are created only by the admin
Edge Function.

### 5. Create the first admin (one time)

1. Dashboard → Authentication → Users → **Add user** → **Create new user**.
   Enter the admin email and a strong password. Confirm the user (auto confirm).
2. Open the SQL Editor and run:

```sql
update public.profiles
set role = 'admin', full_name = 'Alfiya Admin'
where email = 'admin@example.com';
```

3. Check the result:

```sql
select id, email, full_name, role, is_active from public.profiles;
```

The new user exists, so you can now sign in as admin. All other accounts are
created from the app.

## GitHub secrets

Add these in GitHub: Settings → Secrets and variables → Actions.

| Secret | Needed for | Notes |
| --- | --- | --- |
| `SUPABASE_URL` | All builds | Project URL, for example `https://abcd.supabase.co` |
| `SUPABASE_ANON_KEY` | All builds | The anon (publishable) key. Safe for the app. |
| `ANDROID_KEYSTORE_BASE64` | Signed Android release | Base64 of your upload keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Signed Android release | Keystore password |
| `ANDROID_KEY_PASSWORD` | Signed Android release | Key password |
| `ANDROID_KEY_ALIAS` | Signed Android release | For example `upload` |

If the Android keystore secrets are missing, CI still builds the APK and AAB
with debug signing, so the pipeline stays green. Add the secrets for a
store-ready release.

Create a keystore and its base64 text:

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA \
  -keysize 2048 -validity 10000 -alias upload
base64 -w 0 upload-keystore.jks > keystore.b64   # macOS: base64 -i upload-keystore.jks
```

Paste the text of `keystore.b64` into `ANDROID_KEYSTORE_BASE64`. Never commit
the keystore or `key.properties`; both are in `.gitignore`.

**Never add the `service_role` key as a GitHub secret or to the app.** It is
used only inside the Edge Functions, where Supabase provides it.

## Run the app locally

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs

flutter run -d windows \
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR-ANON-KEY

flutter run -d <android-device-id> \
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR-ANON-KEY
```

Without the two `--dart-define` values the app shows a "Setup needed" screen.

## Checks

App checks:

```bash
dart run build_runner build --delete-conflicting-outputs
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

Database check (needs Node.js 22 or newer):

```bash
npm ci --prefix tools
node tools/db_test.mjs
```

`tools/db_test.mjs` runs all files in `supabase/migrations/` in order on
PGlite (Postgres in WebAssembly) with small Supabase stubs. It then runs 51
checks: profile trigger, seed rows, admin access, cashier isolation, disabled
cashier blocking, blocked direct writes, price history trigger, append-only
stock ledger, anon access, storage policies and RLS on every table. It exits
with code 0 only when every check passes. It does not touch a live Supabase
project.

## CI

`.github/workflows/ci.yml` runs on every push and pull request:

1. **database**: Node 22, `npm ci --prefix tools`, `node tools/db_test.mjs`
   (migration and RLS check).
2. **quality**: Java 17, Android SDK, stable Flutter with cache, pub and Gradle
   cache, `flutter pub get`, code generation, format check, analyze, test.
3. **android** (needs quality): release APK and AAB with the Supabase values
   from secrets and optional release signing. Artifact: `alfiya-android`.
4. **windows** (needs quality): release build zipped. Artifact:
   `alfiya-windows`.

Download the artifacts from the workflow run page in GitHub Actions.

## Security model

- Public sign up is off. Cashiers are created only by an active admin through
  an Edge Function that checks the caller.
- RLS is on for every table. Cashiers read only their own profile, their own
  shop, active products and stock of their own shop, and their own sales.
- Stock, sales and the stock ledger have no direct client write policies.
  They are written only by security definer functions (Phase 2).
- Disabling a cashier bans the Auth user, sets `profiles.is_active = false`
  and the App signs out through Realtime. RLS checks `is_active` on every
  request, so a disabled user gets no data even with an old token.
- A trigger blocks role, id and email changes on `profiles` from app users.
- Stock ledger rows cannot be updated or deleted by app users.
- Admin actions in the Edge Functions write to `audit_log`.
- The service role key exists only inside Supabase Edge Functions.

## Project layout

```
lib/
  main.dart, app.dart          Start-up, Supabase init, router
  core/
    config/                    SUPABASE_URL and SUPABASE_ANON_KEY from dart-define
    theme/                     Alfiya colours and component theme
    errors/                    AppFailure types and mapError
    validation/                Form validators and exact decimal helpers
    formatting/                Money, quantity and Addis Ababa dates
    router/                    go_router with role guards
    supabase/                  Supabase client provider
    local/                     Drift SQLite cache (ready for offline queue)
    widgets/                   Shared shell, states, dialogs, header
  features/
    auth/                      Session, login, setup screen, cashier home
    admin_home/                Admin home with live counts
    shops/                     Shops list and form
    categories/                Categories list and form
    products/                  Products list, form, image upload, price history
    cashiers/                  Cashier list, create, detail, reset, disable
supabase/
  migrations/                  Versioned SQL schema, RLS, storage
  functions/
    _shared/http.ts            CORS, auth check, validation helpers
    admin-create-cashier/      Create a cashier account
    admin-manage-cashier/      Edit, reassign, disable/enable, reset password
test/                          Unit and widget tests
tools/                         Database check script (db_test.mjs) and its package files
docs/USER_GUIDE.md             Short guide for admin and cashier
```

Each feature has `data`, `domain` and `presentation` folders.

## Phase plan

| Phase | Scope | Status |
| --- | --- | --- |
| 1 | CI, architecture, theme, schema, RLS, auth, cashier creation, shops, categories, products | Done |
| 2 | Deliveries and stock ledger, sale RPC, cashier sale screen, receipts, printing, offline queue, voids | Next |
| 3 | Dashboard, reports and export, daily closing, settings, full testing, release polish | Later |

See [docs/USER_GUIDE.md](docs/USER_GUIDE.md) for daily use.
