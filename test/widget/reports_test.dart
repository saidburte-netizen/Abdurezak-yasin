import 'package:alfiya/core/theme/app_theme.dart';
import 'package:alfiya/features/admin_home/presentation/admin_home_screen.dart';
import 'package:alfiya/features/auth/domain/app_profile.dart';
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
import 'package:alfiya/features/shops/domain/shop.dart';
import 'package:alfiya/features/voids/data/void_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
    salesCount: 6,
    voidedCount: 1,
    voidedTotal: 15,
    subtotal: 400,
    discount: 5,
    tax: 2,
    total: 397,
    cashTotal: 250,
    bankTotal: 100,
    telebirrTotal: 47,
    transferTotal: 147,
    itemsSold: 20,
  ),
  byCashier: const [
    ReportGroup(
      id: 'cashier-1',
      name: 'Sara Bekele',
      salesCount: 4,
      total: 300,
      cashTotal: 200,
      bankTotal: 100,
      telebirrTotal: 0,
      transferTotal: 100,
      itemsSold: 15,
    ),
  ],
  byShop: const [
    ReportGroup(
      id: 'shop-1',
      name: 'Main shop',
      salesCount: 5,
      total: 350,
      cashTotal: 220,
      bankTotal: 100,
      telebirrTotal: 30,
      transferTotal: 130,
      itemsSold: 18,
    ),
  ],
  byDay: [
    ReportGroup(
      id: '2026-12-29',
      name: '2026-12-29',
      date: DateTime(2026, 12, 29),
      salesCount: 4,
      total: 247,
      cashTotal: 150,
      bankTotal: 50,
      telebirrTotal: 47,
      transferTotal: 97,
      itemsSold: 12,
    ),
  ],
  byPriceTag: const [
    ReportPriceTag(
      name: 'Bread 20 ETB',
      categoryName: 'Bread',
      unit: 'piece',
      quantity: 12,
      amount: 240,
    ),
  ],
);

final _snapshot = DashboardSnapshot(
  businessDate: DateTime(2026, 12, 29),
  today: const ReportTotals(
    salesCount: 4,
    voidedCount: 0,
    voidedTotal: 0,
    subtotal: 250,
    discount: 5,
    tax: 2,
    total: 247,
    cashTotal: 150,
    bankTotal: 50,
    telebirrTotal: 47,
    transferTotal: 97,
    itemsSold: 9,
  ),
  monthTotal: 1200,
  stockRemaining: 88,
  lowStockCount: 1,
  lowStockItems: const [
    LowStockItem(
      name: 'Cake 120 ETB',
      shopName: 'Main shop',
      remaining: 2,
      unit: 'piece',
      lowStockLevel: 3,
    ),
  ],
  perCashier: const [
    ReportGroup(
      id: 'cashier-1',
      name: 'Sara Bekele',
      salesCount: 4,
      total: 247,
      cashTotal: 150,
      bankTotal: 50,
      telebirrTotal: 47,
      transferTotal: 97,
      itemsSold: 9,
    ),
  ],
  trend: [
    ReportGroup(
      id: '2026-12-28',
      name: '2026-12-28',
      date: DateTime(2026, 12, 28),
      salesCount: 0,
      total: 0,
      cashTotal: 0,
      bankTotal: 0,
      telebirrTotal: 0,
      transferTotal: 0,
      itemsSold: 0,
    ),
    ReportGroup(
      id: '2026-12-29',
      name: '2026-12-29',
      date: DateTime(2026, 12, 29),
      salesCount: 4,
      total: 247,
      cashTotal: 150,
      bankTotal: 50,
      telebirrTotal: 47,
      transferTotal: 97,
      itemsSold: 9,
    ),
  ],
  recentReceipts: [
    DashboardReceipt(
      id: 'sale-1',
      receiptNumber: 'R-261229-AAAA-0004',
      total: 60,
      paymentMethod: 'telebirr',
      isVoided: false,
      createdAt: DateTime.utc(2026, 12, 29, 10),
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
  phone: '+251 911 000 000',
  tin: '0012345678',
  receiptFooter: 'Thank you for shopping with us!',
  currency: 'ETB',
  taxEnabled: true,
  taxRate: 15,
);

void main() {
  Future<void> setUpPhone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('cashier day report shows totals and counted cash difference', (
    tester,
  ) async {
    await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(_cashier),
          dayReportProvider.overrideWith((ref, query) async => _dayReport),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const DayReportScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Day report'), findsWidgets);
    expect(find.text('ETB 120.00'), findsWidgets); // cash
    expect(find.text('ETB 30.00'), findsWidgets); // bank
    expect(find.text('ETB 27.00'), findsWidgets); // Telebirr
    expect(find.text('4'), findsWidgets); // receipts
    expect(find.text('Bread 20 ETB  ·  Bread'), findsOneWidget);
    expect(find.text('--'), findsWidgets);

    await tester.enterText(find.byKey(const Key('day_counted_cash')), '100');
    await tester.pumpAndSettle();
    expect(find.text('-ETB 20.00'), findsWidgets);

    await tester.enterText(find.byKey(const Key('day_counted_cash')), '120');
    await tester.pumpAndSettle();
    expect(find.text('ETB 0.00'), findsWidgets);
  });

  testWidgets('admin reports show sections, switch period, export buttons', (
    tester,
  ) async {
    await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(_admin),
          adminReportProvider.overrideWith((ref, query) async => _adminReport),
          shopsProvider.overrideWith((ref) async => const [_shop]),
          cashiersProvider.overrideWith((ref) async => const [_cashier]),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const AdminReportsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reports'), findsWidgets);
    expect(find.text('ETB 397.00'), findsWidgets); // overall total
    expect(find.text('ETB 147.00'), findsWidgets); // transfer total
    expect(find.text('Sales by day'), findsOneWidget);
    expect(find.text('Per shop'), findsOneWidget);
    expect(find.text('Per cashier'), findsOneWidget);
    expect(find.text('Per price tag'), findsOneWidget);
    expect(find.text('Main shop'), findsWidgets);
    expect(find.text('Sara Bekele'), findsWidgets);
    expect(find.text('Bread 20 ETB'), findsOneWidget);
    expect(find.byKey(const Key('report_export_csv')), findsOneWidget);
    expect(find.byKey(const Key('report_export_pdf')), findsOneWidget);

    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yearly'));
    await tester.pumpAndSettle();
    expect(find.text('ETB 397.00'), findsWidgets);
  });

  testWidgets('admin dashboard shows live cards, low stock and receipts', (
    tester,
  ) async {
    await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(_admin),
          dashboardProvider.overrideWith((ref, shopId) async => _snapshot),
          shopsProvider.overrideWith((ref) async => const [_shop]),
          cashiersProvider.overrideWith((ref) async => const [_cashier]),
          voidRequestsProvider.overrideWith((ref) async => const []),
          syncConflictsProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const AdminHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sales today'), findsOneWidget);
    expect(find.text('ETB 247.00'), findsWidgets);
    expect(find.text('ETB 150.00'), findsWidgets); // cash
    expect(find.text('ETB 97.00'), findsWidgets); // transfer
    expect(find.text('Remaining stock'), findsOneWidget);
    expect(find.text('Low stock'), findsWidgets);
    expect(find.text('Cash vs transfer today'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Recent receipts'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Recent receipts'), findsOneWidget);
    expect(find.text('R-261229-AAAA-0004'), findsOneWidget);
    expect(find.text('Per cashier today'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Manage'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('admin settings form shows brand, receipt and tax fields', (
    tester,
  ) async {
    await setUpPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(_admin),
          shopSettingsProvider.overrideWith((ref) async => _settings),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsWidgets);
    final brand = tester.widget<TextField>(
      find.byKey(const Key('settings_brand')),
    );
    expect(brand.controller!.text, 'Alfiya Bread and Cake House');
    final tin = tester.widget<TextField>(find.byKey(const Key('settings_tin')));
    expect(tin.controller!.text, '0012345678');
    final rate = tester.widget<TextField>(
      find.byKey(const Key('settings_tax_rate')),
    );
    expect(rate.controller!.text, '15');
    expect(find.byKey(const Key('settings_tax_enabled')), findsOneWidget);
    expect(find.byKey(const Key('settings_logo_upload')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_save')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('settings_save')), findsOneWidget);
  });
}
