import 'package:alfiya/core/connectivity/connectivity_providers.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/features/admin_home/presentation/admin_home_screen.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/cashiers/data/cashier_repository.dart';
import 'package:alfiya/features/receipts/presentation/admin_receipts_screen.dart';
import 'package:alfiya/features/receipts/presentation/receipts_screen.dart';
import 'package:alfiya/features/reports/data/reports_repository.dart';
import 'package:alfiya/features/reports/domain/admin_report.dart';
import 'package:alfiya/features/reports/domain/dashboard_snapshot.dart';
import 'package:alfiya/features/sales/data/offline_sales_store.dart';
import 'package:alfiya/features/sales/data/sales_repository.dart';
import 'package:alfiya/features/sales/data/sync_controller.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
import 'package:alfiya/features/stock/data/stock_repository.dart';
import 'package:alfiya/features/stock/presentation/deliveries_screen.dart';
import 'package:alfiya/features/voids/data/void_repository.dart';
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

final _snapshot = DashboardSnapshot(
  businessDate: DateTime(2026, 12, 29),
  today: const ReportTotals(
    salesCount: 4,
    voidedCount: 0,
    voidedTotal: 0,
    subtotal: 380,
    discount: 0,
    tax: 0,
    total: 380,
    cashTotal: 260,
    bankTotal: 70,
    telebirrTotal: 50,
    transferTotal: 120,
    itemsSold: 12,
  ),
  monthTotal: 8450,
  stockRemaining: 73,
  lowStockCount: 2,
  trend: [
    for (var i = 13; i >= 1; i--)
      ReportGroup(
        id: '2026-12-${29 - i}',
        name: '${29 - i}/12',
        date: DateTime(2026, 12, 29 - i),
        salesCount: 1,
        total: 300 + (i * 37) % 400,
        cashTotal: 200,
        bankTotal: 60,
        telebirrTotal: 40,
        transferTotal: 100,
        itemsSold: 5,
      ),
    ReportGroup(
      id: '2026-12-29',
      name: '29/12',
      date: DateTime(2026, 12, 29),
      salesCount: 4,
      total: 380,
      cashTotal: 260,
      bankTotal: 70,
      telebirrTotal: 50,
      transferTotal: 120,
      itemsSold: 12,
    ),
  ],
  perCashier: const [
    ReportGroup(
      id: 'cashier-1',
      name: 'Sara Bekele',
      salesCount: 4,
      total: 380,
      cashTotal: 260,
      bankTotal: 70,
      telebirrTotal: 50,
      transferTotal: 120,
      itemsSold: 12,
    ),
  ],
  lowStockItems: const [
    LowStockItem(
      name: 'Bread 35 ETB',
      shopName: 'Main shop',
      unit: 'piece',
      remaining: 4,
      lowStockLevel: 5,
    ),
    LowStockItem(
      name: 'Cake 250 ETB',
      shopName: 'Main shop',
      unit: 'piece',
      remaining: 0,
      lowStockLevel: 2,
    ),
  ],
  recentReceipts: [
    DashboardReceipt(
      id: 'sale-3',
      receiptNumber: 'R-261229-AAAA-0012',
      total: 140,
      paymentMethod: 'cash',
      isVoided: false,
      createdAt: DateTime.utc(2026, 12, 29, 9, 10),
      cashierName: 'Sara Bekele',
      shopName: 'Main shop',
      itemsCount: 2,
    ),
    DashboardReceipt(
      id: 'sale-2',
      receiptNumber: 'R-261229-AAAA-0011',
      total: 420,
      paymentMethod: 'bank_transfer',
      isVoided: false,
      createdAt: DateTime.utc(2026, 12, 29, 8, 30),
      cashierName: 'Sara Bekele',
      shopName: 'Main shop',
      itemsCount: 3,
    ),
  ],
);

void main() {
  setUpAll(loadScreenshotFonts);

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  dynamic dashboardOverrides() => [
    currentProfileProvider.overrideWithValue(adminProfile),
    dashboardProvider.overrideWith((ref, shopId) async => _snapshot),
    shopsProvider.overrideWith((ref) async => shopsFixture),
    cashiersProvider.overrideWith((ref) async => [cashierProfile]),
    voidRequestsProvider.overrideWith((ref) async => const []),
    syncConflictsProvider.overrideWith((ref) async => const []),
  ];

  testWidgets('dashboard new sale button', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push4/01_dashboard_new_sale.png',
      screen: ProviderScope(
        overrides: dashboardOverrides(),
        child: const AdminHomeScreen(),
      ),
    );
  });

  testWidgets('dashboard create and add actions', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push4/02_dashboard_quick_actions.png',
      screen: ProviderScope(
        overrides: dashboardOverrides(),
        child: const AdminHomeScreen(),
      ),
      afterPump: (tester) async {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -1500),
        );
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('admin receipts new sale', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push4/03_admin_receipts_new_sale.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          cashiersProvider.overrideWith((ref) async => [cashierProfile]),
          allSalesProvider.overrideWith(
            (ref, filter) async => [
              saleFixture(),
              saleFixture(
                id: 'sale-2',
                receipt: 'R-261229-5H0P-0008',
                method: PaymentMethod.telebirr,
                total: 420,
                createdAt: DateTime.utc(2026, 12, 29, 8, 30),
              ),
            ],
          ),
        ],
        child: const AdminReceiptsScreen(),
      ),
    );
  });

  testWidgets('cashier receipts new sale', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push4/04_cashier_receipts_new_sale.png',
      screen: ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          offlineSalesStoreProvider.overrideWithValue(OfflineSalesStore(db)),
          syncControllerProvider.overrideWith(_IdleSync.new),
          currentProfileProvider.overrideWithValue(cashierProfile),
          isOnlineProvider.overrideWith((ref) => Stream.value(true)),
          ownSalesProvider.overrideWith((ref) async => [saleFixture()]),
        ],
        child: const ReceiptsScreen(),
      ),
    );
  });

  testWidgets('day stock add stock', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push4/05_day_stock_add_stock.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          dayStockProvider.overrideWith((ref, key) async => dayStockFixture),
          stockMovementsProvider.overrideWith((ref, shopId) async => const []),
        ],
        child: const DeliveriesScreen(),
      ),
    );
  });
}
