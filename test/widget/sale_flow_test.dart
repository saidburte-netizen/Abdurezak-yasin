import 'package:alfiya/core/connectivity/connectivity_providers.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/core/theme/app_theme.dart';
import 'package:alfiya/features/auth/domain/app_profile.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/categories/data/category_repository.dart';
import 'package:alfiya/features/categories/domain/category.dart';
import 'package:alfiya/features/products/data/product_repository.dart';
import 'package:alfiya/features/products/domain/product.dart';
import 'package:alfiya/features/sales/data/offline_sales_store.dart';
import 'package:alfiya/features/sales/data/sale_catalog_repository.dart';
import 'package:alfiya/features/sales/data/sales_repository.dart';
import 'package:alfiya/features/sales/data/sync_controller.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/sales/presentation/sale_screen.dart';
import 'package:alfiya/features/settings/domain/shop_settings.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
import 'package:alfiya/features/shops/domain/shop.dart';
import 'package:alfiya/features/stock/data/stock_repository.dart';
import 'package:alfiya/features/stock/domain/stock.dart';
import 'package:alfiya/features/stock/presentation/stock_fill_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Returns a saved sale with a real receipt number, like `create_sale` does.
class _FakeSalesRepository implements SalesRepository {
  int calls = 0;
  Map<String, dynamic>? lastPayload;

  @override
  Future<SaleWithItems> createSale(Map<String, dynamic> payload) async {
    calls++;
    lastPayload = payload;
    return SaleWithItems(
      sale: Sale(
        id: payload['id'] as String,
        receiptNumber: 'R-261229-TEST-0001',
        shopId: 'shop-1',
        cashierId: 'cashier-1',
        isVoided: false,
        subtotal: 60,
        discountAmount: 0,
        taxAmount: 0,
        total: 60,
        paymentMethod: PaymentMethod.cash,
        paymentReference: null,
        cashReceived: 60,
        changeAmount: 0,
        businessDate: DateTime(2026, 12, 29),
        createdAt: DateTime.utc(2026, 12, 29, 8),
        voidedAt: null,
        voidReason: null,
        cashierName: 'Sara Bekele',
        shopName: 'Main shop',
      ),
      items: const [
        SaleItem(
          productId: 'pt-20',
          productName: 'Bread 20 ETB',
          categoryName: 'Bread',
          unit: 'piece',
          quantity: 3,
          unitPrice: 20,
          lineTotal: 60,
        ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

const _cashier = AppProfile(
  id: 'cashier-1',
  email: 'sara@alfiya.et',
  fullName: 'Sara Bekele',
  role: UserRole.cashier,
  shopId: 'shop-1',
  shopName: 'Main shop',
  canDiscount: true,
  canReprint: true,
  canFillStock: true,
  isActive: true,
);

const _admin = AppProfile(
  id: 'admin-1',
  email: 'admin@alfiya.et',
  fullName: 'Alfiya Admin',
  role: UserRole.admin,
  shopId: null,
  shopName: null,
  canDiscount: true,
  canReprint: true,
  canFillStock: true,
  isActive: true,
);

const _shop = Shop(
  id: 'shop-1',
  name: 'Main shop',
  address: null,
  phone: null,
  isActive: true,
);

const _bread = Category(
  id: 'cat-bread',
  name: 'Bread',
  sortOrder: 1,
  isActive: true,
);
const _cake = Category(
  id: 'cat-cake',
  name: 'Cake',
  sortOrder: 2,
  isActive: true,
);

const _tags = [
  Product(
    id: 'pt-20',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    name: 'Bread 20 ETB',
    price: 20,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 2,
    isActive: true,
  ),
  Product(
    id: 'pt-50',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    name: 'Bread 50 ETB',
    price: 50,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 2,
    isActive: true,
  ),
  Product(
    id: 'pt-cake',
    categoryId: 'cat-cake',
    categoryName: 'Cake',
    name: 'Cake 120 ETB',
    price: 120,
    unit: 'piece',
    imageUrl: null,
    lowStockLevel: 2,
    isActive: true,
  ),
];

final _catalog = SaleCatalog(
  shopId: 'shop-1',
  shop: _shop,
  products: _tags,
  categories: const [_bread, _cake],
  stock: const {'pt-20': 40, 'pt-50': 10, 'pt-cake': 3},
  settings: ShopSettings.defaults,
  fromCache: false,
);

const _stock = [
  StockLine(
    productId: 'pt-20',
    name: 'Bread 20 ETB',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    unit: 'piece',
    price: 20,
    imageUrl: null,
    lowStockLevel: 2,
    remaining: 40,
  ),
  StockLine(
    productId: 'pt-50',
    name: 'Bread 50 ETB',
    categoryId: 'cat-bread',
    categoryName: 'Bread',
    unit: 'piece',
    price: 50,
    imageUrl: null,
    lowStockLevel: 2,
    remaining: 10,
  ),
];

void main() {
  Future<AppDatabase> setUpPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    return db;
  }

  testWidgets(
    'sale: pick a price tag, price fills in, qty, edit, payment and preview',
    (tester) async {
      final db = await setUpPhone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
            syncControllerProvider.overrideWith(_IdleSync.new),
            currentProfileProvider.overrideWithValue(_cashier),
            isOnlineProvider.overrideWith((ref) => Stream.value(true)),
            saleCatalogProvider.overrideWith((ref) async => _catalog),
          ],
          child: MaterialApp(theme: buildAppTheme(), home: const SaleScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Price tags: all categories by default, then filter by one category.
      expect(find.text('Bread 20 ETB'), findsOneWidget);
      expect(find.text('Cake 120 ETB'), findsOneWidget);
      await tester.tap(find.text('Cake'));
      await tester.pumpAndSettle();
      expect(find.text('Cake 120 ETB'), findsOneWidget);
      expect(find.text('Bread 20 ETB'), findsNothing);
      await tester.tap(find.text('Bread'));
      await tester.pumpAndSettle();
      expect(find.text('Bread 20 ETB'), findsOneWidget);
      expect(find.text('Cake 120 ETB'), findsNothing);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Cake 120 ETB'), findsOneWidget);

      // Tap a price tag: it is added to the sale; type the quantity.
      await tester.tap(find.text('Bread 20 ETB'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sale_line_qty_pt-20')), '3');
      await tester.pumpAndSettle();
      expect(find.textContaining('Bread  ·  ETB 20.00'), findsOneWidget);

      // By price view.
      await tester.tap(find.text('By price'));
      await tester.pumpAndSettle();
      expect(find.text('20 ETB'), findsWidgets);

      // Cart is on the front screen: choose Transfer: Bank / Telebirr + reference.
      expect(find.text('Sale lines'), findsOneWidget);
      expect(find.text('Bread 20 ETB'), findsWidgets);
      expect(find.textContaining('Bread  ·  ETB 20.00'), findsOneWidget);
      await tester.ensureVisible(find.text('Transfer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transfer'));
      await tester.pumpAndSettle();
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('Telebirr'), findsOneWidget);
      expect(find.text('Reference number'), findsOneWidget);
      expect(find.text('Attach payment photo'), findsOneWidget);

      // Back to cash: enter exact cash and preview the receipt.
      await tester.ensureVisible(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Exact'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exact'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('sale_preview_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sale_preview_button')));
      await tester.pumpAndSettle();

      // Preview before saving: Edit, Confirm, Print.
      expect(find.text('Receipt preview'), findsOneWidget);
      expect(find.textContaining('PREVIEW - NOT SAVED YET'), findsOneWidget);
      expect(find.byKey(const Key('preview_edit')), findsOneWidget);
      expect(find.byKey(const Key('preview_confirm')), findsOneWidget);
      expect(find.byKey(const Key('preview_print')), findsOneWidget);

      await tester.tap(find.byKey(const Key('preview_edit')));
      await tester.pumpAndSettle();
      expect(find.text('Receipt preview'), findsNothing);
      expect(find.text('Sale lines'), findsOneWidget);
    },
  );

  testWidgets('sale: confirm saves the sale and shows the receipt', (
    tester,
  ) async {
    final db = await setUpPhone(tester);
    final repo = _FakeSalesRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(_cashier),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
          saleCatalogProvider.overrideWith((ref) async => _catalog),
          salesRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(theme: buildAppTheme(), home: const SaleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bread 20 ETB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sale_line_qty_pt-20')), '3');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Exact'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exact'));
    await tester.pumpAndSettle();

    // Preview then confirm: the sale is saved and the real receipt shows.
    await tester.ensureVisible(find.byKey(const Key('sale_preview_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sale_preview_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview_confirm')));
    await tester.pumpAndSettle();
    expect(repo.calls, 1);
    final items = repo.lastPayload!['items'] as List;
    expect(items.first, {'product_id': 'pt-20', 'quantity': '3.000'});
    expect(find.text('Sale saved'), findsOneWidget);
    expect(find.textContaining('R-261229-TEST-0001'), findsWidgets);
    expect(find.text('New sale'), findsOneWidget);
  });

  testWidgets('admin sale: combine categories and record a sale receipt', (
    tester,
  ) async {
    final db = await setUpPhone(tester);
    final repo = _FakeSalesRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(_admin),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
          shopsProvider.overrideWith((ref) async => const [_shop]),
          saleCatalogForShopProvider.overrideWith(
            (ref, shopId) async => _catalog,
          ),
          salesRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const SaleScreen(adminMode: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // All categories are visible at once: take bread and cake.
    await tester.tap(find.text('Bread 20 ETB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sale_line_qty_pt-20')), '2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cake 120 ETB'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bread  ·  ETB 20.00'), findsOneWidget);
    expect(find.textContaining('Cake  ·  ETB 120.00'), findsOneWidget);

    expect(find.text('Bread 20 ETB'), findsWidgets);
    expect(find.text('Cake 120 ETB'), findsWidgets);
    await tester.ensureVisible(find.text('Exact'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exact'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sale_preview_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sale_preview_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('preview_confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preview_confirm')));
    await tester.pumpAndSettle();

    expect(repo.calls, 1);
    expect(repo.lastPayload!['shop_id'], 'shop-1');
    final items = repo.lastPayload!['items'] as List;
    expect(items, hasLength(2));
    expect(find.text('Sale saved'), findsOneWidget);
    expect(find.textContaining('R-261229-TEST-0001'), findsWidgets);
  });

  testWidgets('admin sale picks a shop and can switch to by price', (
    tester,
  ) async {
    final db = await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(_admin),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
          shopsProvider.overrideWith((ref) async => const [_shop]),
          saleCatalogForShopProvider.overrideWith(
            (ref, shopId) async => _catalog,
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const SaleScreen(adminMode: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shop for this sale'), findsOneWidget);
    expect(find.text('Main shop'), findsWidgets);
    expect(find.text('Bread 20 ETB'), findsOneWidget);
    await tester.tap(find.text('By price'));
    await tester.pumpAndSettle();
    expect(find.text('20 ETB'), findsWidgets);
  });

  testWidgets('add stock: category, price tag, editable lines', (tester) async {
    final db = await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(_cashier),
          categoriesProvider.overrideWith((ref) async => const [_bread, _cake]),
          productsProvider.overrideWith((ref) async => _tags),
          shopStockProvider.overrideWith((ref, shopId) async => _stock),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StockFillScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add stock'), findsWidgets);
    expect(find.text('Bread'), findsWidgets);
    expect(find.text('Bread 20 ETB'), findsOneWidget);

    await tester.tap(find.text('Bread 20 ETB'));
    await tester.pumpAndSettle();
    expect(find.text('Received lines (1)'), findsOneWidget);
    expect(find.byKey(const Key('stock_qty_0')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('stock_qty_0')), '12');

    await tester.tap(find.text('Bread 50 ETB'));
    await tester.pumpAndSettle();
    expect(find.text('Received lines (2)'), findsOneWidget);
    expect(find.textContaining('Save received stock (2)'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove line').last);
    await tester.pumpAndSettle();
    expect(find.text('Received lines (1)'), findsOneWidget);

    final qty = tester.widget<TextField>(find.byKey(const Key('stock_qty_0')));
    expect(qty.controller!.text, '12');
  });
}
