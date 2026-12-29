import 'package:alfiya/core/connectivity/connectivity_providers.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/categories/data/category_repository.dart';
import 'package:alfiya/features/categories/presentation/categories_screen.dart';
import 'package:alfiya/features/products/data/product_repository.dart';
import 'package:alfiya/features/sales/data/offline_sales_store.dart';
import 'package:alfiya/features/sales/data/sale_catalog_repository.dart';
import 'package:alfiya/features/sales/data/sync_controller.dart';
import 'package:alfiya/features/sales/presentation/sale_screen.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
import 'package:alfiya/features/stock/data/stock_repository.dart';
import 'package:alfiya/features/stock/presentation/stock_fill_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';
import 'screenshot_utils.dart';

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

void main() {
  setUpAll(loadScreenshotFonts);

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('categories with price tags', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/01_categories_price_tags.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(adminProfile),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
        ],
        child: const CategoriesScreen(),
      ),
    );
  });

  testWidgets('add stock cashier', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/02_add_stock_cashier.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(cashierProfile),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
          shopStockProvider.overrideWith((ref, shopId) async => stockFixture),
        ],
        child: const StockFillScreen(),
      ),
    );
  });

  testWidgets('add stock with editable lines', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/03_add_stock_lines.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(cashierProfile),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
          shopStockProvider.overrideWith((ref, shopId) async => stockFixture),
        ],
        child: const StockFillScreen(),
      ),
      afterPump: (tester) async {
        await tester.tap(find.text('Bread 20 ETB'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bread 50 ETB'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('stock_qty_0')), '60');
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('add stock admin', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/04_add_stock_admin.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(adminProfile),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          categoriesProvider.overrideWith((ref) async => categoriesFixture),
          productsProvider.overrideWith((ref) async => priceTagsFixture),
          shopStockProvider.overrideWith((ref, shopId) async => stockFixture),
        ],
        child: const StockFillScreen(adminMode: true),
      ),
    );
  });

  testWidgets('sale by category', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/05_sale_by_category.png',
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

  testWidgets('sale by price', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/06_sale_by_price.png',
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
      afterPump: (tester) async {
        await tester.tap(find.text('By price'));
        await tester.pumpAndSettle();
      },
    );
  });

  Future<void> addLineAndOpenCart(WidgetTester tester) async {
    await tester.tap(find.text('Bread 20 ETB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sale_qty_input')), '3');
    await tester.tap(find.byKey(const Key('sale_qty_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sale_open_cart_button')));
    await tester.pumpAndSettle();
  }

  testWidgets('sale cart with transfer payment', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/07_sale_cart_transfer.png',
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
      afterPump: (tester) async {
        await addLineAndOpenCart(tester);
        await tester.tap(find.text('Transfer'));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('receipt preview before saving', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push2/08_receipt_preview.png',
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
      afterPump: (tester) async {
        await addLineAndOpenCart(tester);
        await tester.tap(find.text('Exact'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sale_preview_button')));
        await tester.pumpAndSettle();
      },
    );
  });
}
