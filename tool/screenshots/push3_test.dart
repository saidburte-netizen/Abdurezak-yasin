import 'package:alfiya/features/admin_home/presentation/admin_home_screen.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/cashiers/data/cashier_repository.dart';
import 'package:alfiya/features/reports/data/reports_repository.dart';
import 'package:alfiya/features/reports/domain/admin_report.dart';
import 'package:alfiya/features/reports/domain/dashboard_snapshot.dart';
import 'package:alfiya/features/reports/domain/day_report.dart';
import 'package:alfiya/features/reports/presentation/admin_reports_screen.dart';
import 'package:alfiya/features/reports/presentation/day_report_screen.dart';
import 'package:alfiya/features/settings/data/settings_repository.dart';
import 'package:alfiya/features/settings/domain/shop_settings.dart';
import 'package:alfiya/features/settings/presentation/settings_screen.dart';
import 'package:alfiya/features/shops/data/shop_repository.dart';
import 'package:alfiya/features/voids/data/void_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';
import 'screenshot_utils.dart';

final _dayReport = DayReport(
  shopId: 'shop-1',
  shopName: 'Main shop',
  businessDate: DateTime(2026, 12, 29),
  cashierId: 'cashier-1',
  cashierName: 'Sara Bekele',
  salesCount: 4,
  voidedCount: 0,
  voidedTotal: 0,
  subtotal: 180,
  discount: 5,
  tax: 2,
  total: 177,
  cashTotal: 120,
  bankTotal: 30,
  telebirrTotal: 27,
  transferTotal: 57,
  itemsSold: 9,
  items: const [
    DayReportItem(
      productId: 'pt-20',
      name: 'Bread 20 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      price: 20,
      sold: 5,
      soldAmount: 100,
      received: 40,
      remaining: 35,
    ),
    DayReportItem(
      productId: 'pt-50',
      name: 'Bread 50 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      price: 50,
      sold: 1,
      soldAmount: 50,
      received: 20,
      remaining: 19,
    ),
    DayReportItem(
      productId: 'pt-cake',
      name: 'Cake 120 ETB',
      categoryName: 'Cake',
      unit: 'piece',
      price: 120,
      sold: 1,
      soldAmount: 120,
      received: 6,
      remaining: 5,
    ),
  ],
  countedCash: 0,
  difference: 0,
  closedAt: null,
  note: null,
);

final _adminReport = AdminReport(
  from: DateTime(2026, 12, 29),
  to: DateTime(2026, 12, 29),
  summary: const ReportTotals(
    salesCount: 12,
    voidedCount: 1,
    voidedTotal: 15,
    subtotal: 3840,
    discount: 40,
    tax: 0,
    total: 3800,
    cashTotal: 2410,
    bankTotal: 820,
    telebirrTotal: 570,
    transferTotal: 1390,
    itemsSold: 41,
  ),
  byCashier: const [
    ReportGroup(
      id: 'cashier-1',
      name: 'Sara Bekele',
      salesCount: 7,
      total: 2330,
      cashTotal: 1510,
      bankTotal: 500,
      telebirrTotal: 320,
      transferTotal: 820,
      itemsSold: 25,
    ),
    ReportGroup(
      id: 'cashier-2',
      name: 'Hanna Tesfaye',
      salesCount: 5,
      total: 1470,
      cashTotal: 900,
      bankTotal: 320,
      telebirrTotal: 250,
      transferTotal: 570,
      itemsSold: 16,
    ),
  ],
  byShop: const [
    ReportGroup(
      id: 'shop-1',
      name: 'Main shop',
      salesCount: 7,
      total: 2330,
      cashTotal: 1510,
      bankTotal: 500,
      telebirrTotal: 320,
      transferTotal: 820,
      itemsSold: 25,
    ),
    ReportGroup(
      id: 'shop-2',
      name: 'Branch shop',
      salesCount: 5,
      total: 1470,
      cashTotal: 900,
      bankTotal: 320,
      telebirrTotal: 250,
      transferTotal: 570,
      itemsSold: 16,
    ),
  ],
  byDay: [
    ReportGroup(
      id: '2026-12-23',
      name: '2026-12-23',
      date: DateTime(2026, 12, 23),
      salesCount: 2,
      total: 380,
      cashTotal: 280,
      bankTotal: 100,
      telebirrTotal: 0,
      transferTotal: 100,
      itemsSold: 6,
    ),
    ReportGroup(
      id: '2026-12-24',
      name: '2026-12-24',
      date: DateTime(2026, 12, 24),
      salesCount: 3,
      total: 610,
      cashTotal: 410,
      bankTotal: 120,
      telebirrTotal: 80,
      transferTotal: 200,
      itemsSold: 9,
    ),
    ReportGroup(
      id: '2026-12-25',
      name: '2026-12-25',
      date: DateTime(2026, 12, 25),
      salesCount: 2,
      total: 540,
      cashTotal: 340,
      bankTotal: 100,
      telebirrTotal: 100,
      transferTotal: 200,
      itemsSold: 7,
    ),
    ReportGroup(
      id: '2026-12-26',
      name: '2026-12-26',
      date: DateTime(2026, 12, 26),
      salesCount: 1,
      total: 300,
      cashTotal: 200,
      bankTotal: 100,
      telebirrTotal: 0,
      transferTotal: 100,
      itemsSold: 4,
    ),
    ReportGroup(
      id: '2026-12-27',
      name: '2026-12-27',
      date: DateTime(2026, 12, 27),
      salesCount: 0,
      total: 0,
      cashTotal: 0,
      bankTotal: 0,
      telebirrTotal: 0,
      transferTotal: 0,
      itemsSold: 0,
    ),
    ReportGroup(
      id: '2026-12-28',
      name: '2026-12-28',
      date: DateTime(2026, 12, 28),
      salesCount: 2,
      total: 690,
      cashTotal: 430,
      bankTotal: 130,
      telebirrTotal: 130,
      transferTotal: 260,
      itemsSold: 6,
    ),
    ReportGroup(
      id: '2026-12-29',
      name: '2026-12-29',
      date: DateTime(2026, 12, 29),
      salesCount: 2,
      total: 1280,
      cashTotal: 750,
      bankTotal: 270,
      telebirrTotal: 260,
      transferTotal: 530,
      itemsSold: 9,
    ),
  ],
  byPriceTag: const [
    ReportPriceTag(
      name: 'Bread 20 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      quantity: 18,
      amount: 360,
    ),
    ReportPriceTag(
      name: 'Bread 50 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      quantity: 11,
      amount: 550,
    ),
    ReportPriceTag(
      name: 'Cake 120 ETB',
      categoryName: 'Cake',
      unit: 'piece',
      quantity: 7,
      amount: 840,
    ),
  ],
);

final _snapshot = DashboardSnapshot(
  businessDate: DateTime(2026, 12, 29),
  today: const ReportTotals(
    salesCount: 12,
    voidedCount: 1,
    voidedTotal: 15,
    subtotal: 3840,
    discount: 40,
    tax: 0,
    total: 3800,
    cashTotal: 2410,
    bankTotal: 820,
    telebirrTotal: 570,
    transferTotal: 1390,
    itemsSold: 41,
  ),
  monthTotal: 42850,
  stockRemaining: 138,
  lowStockCount: 2,
  lowStockItems: const [
    LowStockItem(
      name: 'Bread 35 ETB',
      shopName: 'Main shop',
      remaining: 4,
      unit: 'piece',
      lowStockLevel: 5,
    ),
    LowStockItem(
      name: 'Cake 250 ETB',
      shopName: 'Branch shop',
      remaining: 1,
      unit: 'piece',
      lowStockLevel: 2,
    ),
  ],
  perCashier: const [
    ReportGroup(
      id: 'cashier-1',
      name: 'Sara Bekele',
      salesCount: 7,
      total: 2330,
      cashTotal: 1510,
      bankTotal: 500,
      telebirrTotal: 320,
      transferTotal: 820,
      itemsSold: 25,
    ),
    ReportGroup(
      id: 'cashier-2',
      name: 'Hanna Tesfaye',
      salesCount: 5,
      total: 1470,
      cashTotal: 900,
      bankTotal: 320,
      telebirrTotal: 250,
      transferTotal: 570,
      itemsSold: 16,
    ),
  ],
  trend: [
    for (var i = 0; i < 14; i++)
      ReportGroup(
        id: '2026-12-${16 + i}',
        name: '2026-12-${16 + i}',
        date: DateTime(2026, 12, 16 + i),
        salesCount: i == 12 ? 0 : 4 + (i % 4),
        total: [
          1820,
          2140,
          2610,
          2380,
          2950,
          3410,
          3880,
          4620,
          4100,
          3650,
          4290,
          4710,
          0,
          3800,
        ][i],
        cashTotal: 0,
        bankTotal: 0,
        telebirrTotal: 0,
        transferTotal: 0,
        itemsSold: 0,
      ),
  ],
  recentReceipts: [
    DashboardReceipt(
      id: 'sale-4',
      receiptNumber: 'R-261229-AAAA-0012',
      total: 530,
      paymentMethod: 'telebirr',
      isVoided: false,
      createdAt: DateTime.utc(2026, 12, 29, 10, 42),
      cashierName: 'Sara Bekele',
      shopName: 'Main shop',
      itemsCount: 4,
    ),
    DashboardReceipt(
      id: 'sale-3',
      receiptNumber: 'R-261229-BBBB-0005',
      total: 750,
      paymentMethod: 'cash',
      isVoided: false,
      createdAt: DateTime.utc(2026, 12, 29, 9, 55),
      cashierName: 'Hanna Tesfaye',
      shopName: 'Branch shop',
      itemsCount: 5,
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
    DashboardReceipt(
      id: 'sale-1',
      receiptNumber: 'R-261229-AAAA-0010',
      total: 60,
      paymentMethod: 'cash',
      isVoided: true,
      createdAt: DateTime.utc(2026, 12, 29, 7, 45),
      cashierName: 'Sara Bekele',
      shopName: 'Main shop',
      itemsCount: 2,
    ),
  ],
);

const _settings = ShopSettings(
  brandName: 'Alfiya Bread and Cake House',
  logoUrl: null,
  address: 'Merkato, Addis Ababa',
  phone: '+251 911 234 567',
  tin: '0012345678',
  receiptFooter: 'Thank you for shopping with us!',
  currency: 'ETB',
  taxEnabled: true,
  taxRate: 15,
);

void main() {
  setUpAll(loadScreenshotFonts);

  testWidgets('cashier day report', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/01_day_report.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(cashierProfile),
          dayReportProvider.overrideWith((ref, query) async => _dayReport),
        ],
        child: const DayReportScreen(),
      ),
    );
  });

  testWidgets('cashier day report with counted cash', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/02_day_report_counted.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(cashierProfile),
          dayReportProvider.overrideWith((ref, query) async => _dayReport),
        ],
        child: const DayReportScreen(),
      ),
      afterPump: (tester) async {
        await tester.enterText(
          find.byKey(const Key('day_counted_cash')),
          '100',
        );
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -330));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('admin reports daily', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/03_admin_reports_daily.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          adminReportProvider.overrideWith((ref, query) async => _adminReport),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          cashiersProvider.overrideWith((ref) async => [cashierProfile]),
        ],
        child: const AdminReportsScreen(),
      ),
    );
  });

  testWidgets('admin reports monthly scrolled', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/04_admin_reports_monthly.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          adminReportProvider.overrideWith((ref, query) async => _adminReport),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          cashiersProvider.overrideWith((ref) async => [cashierProfile]),
        ],
        child: const AdminReportsScreen(),
      ),
      afterPump: (tester) async {
        await tester.tap(find.text('Monthly'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -360));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('admin dashboard', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/05_dashboard.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          dashboardProvider.overrideWith((ref, shopId) async => _snapshot),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          cashiersProvider.overrideWith((ref) async => [cashierProfile]),
          voidRequestsProvider.overrideWith((ref) async => const []),
          syncConflictsProvider.overrideWith((ref) async => const []),
        ],
        child: const AdminHomeScreen(),
      ),
    );
  });

  testWidgets('admin dashboard stock and receipts', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/06_dashboard_stock_receipts.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          dashboardProvider.overrideWith((ref, shopId) async => _snapshot),
          shopsProvider.overrideWith((ref) async => shopsFixture),
          cashiersProvider.overrideWith((ref) async => [cashierProfile]),
          voidRequestsProvider.overrideWith((ref) async => const []),
          syncConflictsProvider.overrideWith((ref) async => const []),
        ],
        child: const AdminHomeScreen(),
      ),
      afterPump: (tester) async {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -620));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -380));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('admin settings', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/07_settings.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          shopSettingsProvider.overrideWith((ref) async => _settings),
        ],
        child: const SettingsScreen(),
      ),
    );
  });

  testWidgets('admin settings receipt and tax', (tester) async {
    await captureScreen(
      tester,
      path: 'docs/screenshots/push3/08_settings_tax.png',
      screen: ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(adminProfile),
          shopSettingsProvider.overrideWith((ref) async => _settings),
        ],
        child: const SettingsScreen(),
      ),
      afterPump: (tester) async {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -560));
        await tester.pumpAndSettle();
      },
    );
  });
}
