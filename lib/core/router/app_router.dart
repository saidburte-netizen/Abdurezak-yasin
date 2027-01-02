import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/admin_home/presentation/admin_home_screen.dart';
import '../../features/auth/presentation/auth_controller.dart';
import '../../features/auth/presentation/connection_error_screen.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/cashiers/presentation/cashier_detail_screen.dart';
import '../../features/cashiers/presentation/cashier_form_screen.dart';
import '../../features/cashiers/presentation/cashiers_screen.dart';
import '../../features/categories/presentation/categories_screen.dart';
import '../../features/history/presentation/history_screen.dart';
import '../../features/money/presentation/money_screen.dart';
import '../../features/outdoor/presentation/outdoor_report_screen.dart';
import '../../features/outdoor/presentation/outdoor_shop_detail_screen.dart';
import '../../features/outdoor/presentation/outdoor_shops_screen.dart';
import '../../features/printing/presentation/printer_setup_screen.dart';
import '../../features/receipts/presentation/admin_receipts_screen.dart';
import '../../features/receipts/presentation/receipt_detail_screen.dart';
import '../../features/receipts/presentation/receipts_screen.dart';
import '../../features/sales/presentation/sales_receipts_screen.dart';
import '../../features/sales_persons/presentation/sales_person_detail_screen.dart';
import '../../features/sales_persons/presentation/sales_person_form_screen.dart';
import '../../features/sales_persons/presentation/sales_persons_screen.dart';
import '../../features/reports/presentation/admin_reports_screen.dart';
import '../../features/reports/presentation/day_report_screen.dart';
import '../../features/sales/presentation/sale_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/shops/presentation/shops_screen.dart';
import '../../features/stock/presentation/cashier_daily_stock_screen.dart';
import '../../features/stock/presentation/deliveries_screen.dart';
import '../../features/stock/presentation/stock_fill_screen.dart';
import '../../features/stock/presentation/store_screen.dart';
import '../../features/voids/presentation/sync_conflicts_screen.dart';
import '../../features/voids/presentation/void_requests_screen.dart';
import '../widgets/splash_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<AppAuthState>(ref.read(authControllerProvider));
  ref.listen<AppAuthState>(
    authControllerProvider,
    (_, next) => refresh.value = next,
  );
  ref.onDispose(refresh.dispose);

  String? redirect(BuildContext context, GoRouterState state) {
    final auth = refresh.value;
    final location = state.matchedLocation;

    if (auth is AuthLoading) {
      return location == '/splash' ? null : '/splash';
    }
    if (auth is AuthSignedOut) {
      return location == '/login' ? null : '/login';
    }
    if (auth is AuthUnavailable) {
      return location == '/offline' ? null : '/offline';
    }
    if (auth is AuthSignedIn) {
      final profile = auth.profile;
      final home = profile.isAdmin
          ? '/admin'
          : profile.isSalesPerson
          ? '/sales'
          : '/cashier';
      final onStart =
          location == '/' || location == '/login' || location == '/splash';
      if (onStart) return home;
      if (location.startsWith('/admin') && !profile.isAdmin) return home;
      if (location.startsWith('/cashier') && !profile.isCashier) return home;
      if (location.startsWith('/sales') && !profile.isSalesPerson) return home;
    }
    return null;
  }

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: redirect,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/offline',
        builder: (_, _) => const ConnectionErrorScreen(),
      ),
      GoRoute(path: '/cashier', builder: (_, _) => const SaleScreen()),
      GoRoute(
        path: '/cashier/stock',
        builder: (_, _) => const StockFillScreen(),
      ),
      GoRoute(path: '/cashier/store', builder: (_, _) => const StoreScreen()),
      GoRoute(
        path: '/cashier/stock/daily',
        builder: (_, _) => const CashierDailyStockScreen(),
      ),
      GoRoute(
        path: '/cashier/receipts',
        builder: (_, _) => const ReceiptsScreen(),
      ),
      GoRoute(
        path: '/cashier/receipt/:id',
        builder: (_, state) =>
            ReceiptDetailScreen(saleId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/cashier/report',
        builder: (_, _) => const DayReportScreen(),
      ),
      GoRoute(path: '/cashier/money', builder: (_, _) => const MoneyScreen()),
      GoRoute(
        path: '/cashier/printer',
        builder: (_, _) => const PrinterSetupScreen(),
      ),

      // Sales person: outdoor interface and receipts only
      GoRoute(
        path: '/sales',
        builder: (_, _) => const OutdoorShopsScreen(salesMode: true),
      ),
      GoRoute(
        path: '/sales/report',
        builder: (_, state) => OutdoorReportScreen(
          salesMode: true,
          initialShopId: state.uri.queryParameters['shop'],
        ),
      ),
      GoRoute(
        path: '/sales/shop/:id',
        builder: (_, state) => OutdoorShopDetailScreen(
          shopId: state.pathParameters['id']!,
          salesMode: true,
        ),
      ),
      GoRoute(
        path: '/sales/receipts',
        builder: (_, _) => const SalesReceiptsScreen(),
      ),
      GoRoute(
        path: '/sales/receipt/:id',
        builder: (_, state) => ReceiptDetailScreen(
          saleId: state.pathParameters['id']!,
          salesMode: true,
        ),
      ),
      GoRoute(
        path: '/sales/printer',
        builder: (_, _) => const PrinterSetupScreen(),
      ),

      // Admin
      GoRoute(path: '/admin', builder: (_, _) => const AdminHomeScreen()),
      GoRoute(
        path: '/admin/sale',
        builder: (_, _) => const SaleScreen(adminMode: true),
      ),
      GoRoute(
        path: '/admin/stock',
        builder: (_, _) => const StockFillScreen(adminMode: true),
      ),
      GoRoute(
        path: '/admin/store',
        builder: (_, _) => const StoreScreen(adminMode: true),
      ),
      GoRoute(path: '/admin/shops', builder: (_, _) => const ShopsScreen()),
      GoRoute(
        path: '/admin/categories',
        builder: (_, _) => const CategoriesScreen(),
      ),
      GoRoute(
        path: '/admin/cashiers',
        builder: (_, _) => const CashiersScreen(),
      ),
      GoRoute(
        path: '/admin/cashiers/new',
        builder: (_, _) => const CashierFormScreen(),
      ),
      GoRoute(
        path: '/admin/cashiers/:id',
        builder: (_, state) =>
            CashierDetailScreen(cashierId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/admin/sales-persons',
        builder: (_, _) => const SalesPersonsScreen(),
      ),
      GoRoute(
        path: '/admin/sales-persons/new',
        builder: (_, _) => const SalesPersonFormScreen(),
      ),
      GoRoute(
        path: '/admin/sales-persons/:id',
        builder: (_, state) =>
            SalesPersonDetailScreen(salesPersonId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/admin/deliveries',
        builder: (_, _) => const DeliveriesScreen(),
      ),
      GoRoute(
        path: '/admin/receipts',
        builder: (_, _) => const AdminReceiptsScreen(),
      ),
      GoRoute(
        path: '/admin/receipt/:id',
        builder: (_, state) => ReceiptDetailScreen(
          saleId: state.pathParameters['id']!,
          adminMode: true,
        ),
      ),
      GoRoute(
        path: '/admin/money',
        builder: (_, _) => const MoneyScreen(adminMode: true),
      ),
      GoRoute(
        path: '/admin/outdoor',
        builder: (_, _) => const OutdoorShopsScreen(),
      ),
      GoRoute(
        path: '/admin/outdoor/report',
        builder: (_, state) => OutdoorReportScreen(
          initialShopId: state.uri.queryParameters['shop'],
        ),
      ),
      GoRoute(
        path: '/admin/outdoor/:id',
        builder: (_, state) =>
            OutdoorShopDetailScreen(shopId: state.pathParameters['id']!),
      ),
      GoRoute(path: '/admin/history', builder: (_, _) => const HistoryScreen()),
      GoRoute(
        path: '/admin/reports',
        builder: (_, _) => const AdminReportsScreen(),
      ),
      GoRoute(
        path: '/admin/settings',
        builder: (_, _) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/admin/voids',
        builder: (_, _) => const VoidRequestsScreen(),
      ),
      GoRoute(
        path: '/admin/conflicts',
        builder: (_, _) => const SyncConflictsScreen(),
      ),
      GoRoute(
        path: '/admin/printer',
        builder: (_, _) => const PrinterSetupScreen(),
      ),
    ],
  );
});
