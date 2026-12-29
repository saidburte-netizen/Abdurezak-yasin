import 'package:alfiya/core/connectivity/connectivity_providers.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/sales/data/offline_sales_store.dart';
import 'package:alfiya/features/sales/data/sale_catalog_repository.dart';
import 'package:alfiya/features/sales/data/sales_repository.dart';
import 'package:alfiya/features/sales/data/sync_controller.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/sales/presentation/sale_screen.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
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

/// Saves the sale and returns the real receipt with both combined lines.
class _FakeSalesRepository implements SalesRepository {
  @override
  Future<SaleWithItems> createSale(Map<String, dynamic> payload) async {
    return SaleWithItems(
      sale: Sale(
        id: payload['id'] as String,
        receiptNumber: 'R-261229-5H0P-0008',
        shopId: 'shop-1',
        cashierId: 'admin-1',
        isVoided: false,
        subtotal: 160,
        discountAmount: 0,
        taxAmount: 0,
        total: 160,
        paymentMethod: PaymentMethod.cash,
        paymentReference: null,
        cashReceived: 160,
        changeAmount: 0,
        businessDate: DateTime(2026, 12, 29),
        createdAt: DateTime.utc(2026, 12, 29, 8, 30),
        voidedAt: null,
        voidReason: null,
        cashierName: 'Alfiya Admin',
        shopName: 'Main shop',
      ),
      items: const [
        SaleItem(
          productId: 'pt-bread-20',
          productName: 'Bread 20 ETB',
          categoryName: 'Bread',
          unit: 'piece',
          quantity: 2,
          unitPrice: 20,
          lineTotal: 40,
        ),
        SaleItem(
          productId: 'pt-cake-120',
          productName: 'Cake 120 ETB',
          categoryName: 'Cake',
          unit: 'piece',
          quantity: 1,
          unitPrice: 120,
          lineTotal: 120,
        ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadScreenshotFonts);

  late AppDatabase db;

  ProviderScope adminSale({SalesRepository? repo}) => ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
      syncControllerProvider.overrideWith(_IdleSync.new),
      currentProfileProvider.overrideWithValue(adminProfile),
      isOnlineProvider.overrideWith((ref) => Stream.value(true)),
      shopsProvider.overrideWith((ref) async => shopsFixture),
      saleCatalogForShopProvider.overrideWith(
        (ref, shopId) async => catalogFixture,
      ),
      if (repo != null) salesRepositoryProvider.overrideWithValue(repo),
    ],
    child: const SaleScreen(adminMode: true),
  );

  testWidgets('admin new sale: all categories', (tester) async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await captureScreen(
      tester,
      path: 'docs/screenshots/push5/01_admin_new_sale_all_categories.png',
      screen: adminSale(),
    );
  });

  Future<void> addCombinedLines(WidgetTester tester) async {
    await tester.tap(find.text('Bread 20 ETB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sale_qty_input')), '2');
    await tester.tap(find.byKey(const Key('sale_qty_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cake 120 ETB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sale_qty_input')), '1');
    await tester.tap(find.byKey(const Key('sale_qty_add')));
    await tester.pumpAndSettle();
  }

  testWidgets('record sale: combined categories and record button', (
    tester,
  ) async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await captureScreen(
      tester,
      path: 'docs/screenshots/push5/02_record_sale_combined_categories.png',
      screen: adminSale(),
      afterPump: (tester) async {
        await addCombinedLines(tester);
        await tester.tap(find.byKey(const Key('sale_open_cart_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Exact'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('sale_record_button')));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('record sale: receipt shows at once', (tester) async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await captureScreen(
      tester,
      path: 'docs/screenshots/push5/03_sale_recorded_receipt.png',
      screen: adminSale(repo: _FakeSalesRepository()),
      afterPump: (tester) async {
        await addCombinedLines(tester);
        await tester.tap(find.byKey(const Key('sale_open_cart_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Exact'));
        await tester.pumpAndSettle();
        final button = find.byKey(const Key('sale_record_button'));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      },
    );
  });
}
