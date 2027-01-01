import 'package:alfiya/core/config/app_config.dart';
import 'package:alfiya/core/errors/app_failure.dart';
import 'package:alfiya/core/local/app_database.dart';
import 'package:alfiya/core/theme/app_theme.dart';
import 'package:alfiya/features/auth/domain/app_profile.dart';
import 'package:alfiya/features/auth/presentation/auth_controller.dart';
import 'package:alfiya/features/auth/presentation/connection_error_screen.dart';
import 'package:alfiya/features/auth/presentation/login_screen.dart';
import 'package:alfiya/features/printing/data/printer_settings_repository.dart';
import 'package:alfiya/features/printing/domain/printer_settings.dart';
import 'package:alfiya/features/printing/presentation/printer_setup_screen.dart';
import 'package:alfiya/features/stock/data/stock_repository.dart';
import 'package:alfiya/features/stock/presentation/stock_fill_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SignedOutAuth extends AuthController {
  @override
  AppAuthState build() => const AuthSignedOut();
}

class _OfflineAuth extends AuthController {
  @override
  AppAuthState build() => const AuthUnavailable(NetworkFailure());

  @override
  Future<void> retry() async {}

  @override
  Future<void> signOut() async {}
}

class _StaticPrinterSettings extends PrinterSettingsController {
  @override
  Future<PrinterSettings> build() async => PrinterSettings.defaults;
}

const _cashier = AppProfile(
  id: 'cashier-1',
  email: 'sara@alfiya.et',
  fullName: 'Sara Bekele',
  role: UserRole.cashier,
  shopId: 'shop-1',
  shopName: 'Main shop',
  canDiscount: false,
  canReprint: true,
  canFillStock: true,
  isActive: true,
);

void main() {
  test('brand colours match the design', () {
    expect(AppColors.primary, const Color(0xFF1456B8));
    expect(AppColors.accent, const Color(0xFF0B5D3B));
    expect(AppColors.success, const Color(0xFF0B5D3B));
  });

  testWidgets('login screen shows the version and build number', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authControllerProvider.overrideWith(_SignedOutAuth.new)],
        child: MaterialApp(theme: buildAppTheme(), home: const LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(AppConfig.versionLabel), findsOneWidget);
    expect(find.text('Version 1.0.5 (build 6)'), findsOneWidget);
  });

  testWidgets('connection error screen shows the real problem and retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authControllerProvider.overrideWith(_OfflineAuth.new)],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const ConnectionErrorScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No internet connection'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets(
    'cashier phone bar has 5 labelled items and More holds the rest',
    (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            currentProfileProvider.overrideWithValue(_cashier),
            shopStockProvider.overrideWith((ref, shopId) async => const []),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const StockFillScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.destinations.length, 5);
      final barContext = tester.element(find.byType(NavigationBar));
      expect(
        Theme.of(barContext).navigationBarTheme.labelBehavior,
        NavigationDestinationLabelBehavior.alwaysShow,
      );
      final labels = bar.destinations
          .cast<NavigationDestination>()
          .map((d) => d.label)
          .toList();
      expect(labels, ['Sell', 'Add stock', 'Receipts', 'Day report', 'More']);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Daily stock'), findsWidgets);
      expect(find.text('Printer setup'), findsWidgets);
      expect(find.text('Sign out'), findsOneWidget);
    },
  );

  testWidgets('printer screen has a back button when pushed', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          currentProfileProvider.overrideWithValue(_cashier),
          printerSettingsProvider.overrideWith(_StaticPrinterSettings.new),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrinterSetupScreen(),
                    ),
                  ),
                  child: const Text('Open printer'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open printer'));
    await tester.pumpAndSettle();
    expect(find.byType(PrinterSetupScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(PrinterSetupScreen), findsNothing);
  });
}
