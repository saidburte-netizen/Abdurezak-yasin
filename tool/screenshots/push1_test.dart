import 'package:alfiya/core/connectivity/connectivity_providers.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/features/admin_home/presentation/admin_home_screen.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/auth/presentation/login_screen.dart';
import 'package:alfiya/features/cashiers/data/cashier_repository.dart';
import 'package:alfiya/features/categories/data/category_repository.dart';
import 'package:alfiya/features/printing/data/printer_settings_repository.dart';
import 'package:alfiya/features/printing/domain/printer_settings.dart';
import 'package:alfiya/features/printing/presentation/printer_setup_screen.dart';
import 'package:alfiya/features/products/data/product_repository.dart';
import 'package:alfiya/features/sales/data/offline_sales_store.dart';
import 'package:alfiya/features/sales/data/sale_catalog_repository.dart';
import 'package:alfiya/features/sales/data/sync_controller.dart';
import 'package:alfiya/features/sales/presentation/sale_screen.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
import 'package:alfiya/features/stock/data/stock_repository.dart';
import 'package:alfiya/features/stock/presentation/stock_fill_screen.dart';
import 'package:alfiya/features/voids/data/void_repository.dart';
import 'package:alfiya/features/voids/domain/void_request.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'screenshot_utils.dart';

class _SignedOutAuth extends AuthController {
  @override
  AppAuthState build() => const AuthSignedOut();
}

class _IdleSync extends SyncController {
  @override
  SyncState build() => const SyncState();

  @override
  void start() {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> syncNow() async {}
}

class _StaticPrinterSettings extends PrinterSettingsController {
  @override
  Future<PrinterSettings> build() async => PrinterSettings.defaults;
}

void main() {
  setUpAll(loadScreenshotFonts);

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('login phone with version', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/01_login_version.png',
      screen: ProviderScope(
        overrides: [authControllerProvider.overrideWith(_SignedOutAuth.new)],
        child: const LoginScreen(),
      ),
    );
  });

  testWidgets('cashier sell phone', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/02_cashier_sell.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(cashierProfile),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
          saleCatalogProvider.overrideWith((ref) async => catalogFixture),
        ],
        child: const SaleScreen(),
      ),
    );
  });

  testWidgets('cashier add stock phone', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/03_cashier_add_stock.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(cashierProfile),
          shopStockProvider.overrideWith((ref, shopId) async => stockFixture),
        ],
        child: const StockFillScreen(),
      ),
    );
  });

  testWidgets('cashier more sheet phone', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/04_cashier_more.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(cashierProfile),
          shopStockProvider.overrideWith((ref, shopId) async => stockFixture),
        ],
        child: const StockFillScreen(),
      ),
      afterPump: (tester) async {
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('printer setup phone with back button', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/05_printer_back.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(cashierProfile),
          printerSettingsProvider.overrideWith(_StaticPrinterSettings.new),
        ],
        child: const PrinterSetupScreen(),
      ),
    );
  });

  testWidgets('admin home phone', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/06_admin_home.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(adminProfile),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
          cashiersProvider.overrideWith((ref) async => cashiersFixture),
          voidRequestsProvider.overrideWith((ref) async => <VoidRequest>[]),
          syncConflictsProvider.overrideWith((ref) async => <SyncConflict>[]),
        ],
        child: const AdminHomeScreen(),
      ),
    );
  });

  testWidgets('admin more sheet phone', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push1/07_admin_more.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(adminProfile),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
          cashiersProvider.overrideWith((ref) async => cashiersFixture),
          voidRequestsProvider.overrideWith((ref) async => <VoidRequest>[]),
          syncConflictsProvider.overrideWith((ref) async => <SyncConflict>[]),
        ],
        child: const AdminHomeScreen(),
      ),
      afterPump: (tester) async {
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
      },
    );
  });
}
