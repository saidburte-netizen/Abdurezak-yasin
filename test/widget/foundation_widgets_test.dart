import 'package:alfiya/app.dart';
import 'package:alfiya/core/errors/app_failure.dart';
import 'package:alfiya/core/theme/app_theme.dart';
import 'package:alfiya/core/widgets/state_views.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('app shows the setup screen when Supabase config is missing', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: AlfiyaApp()));
    await tester.pumpAndSettle();

    expect(find.text('Setup needed'), findsOneWidget);
    expect(find.textContaining('SUPABASE_URL'), findsOneWidget);
    expect(find.textContaining('service_role'), findsOneWidget);
  });

  testWidgets('EmptyView shows its message and action', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: EmptyView(
            icon: Icons.storefront_outlined,
            title: 'No shops yet',
            message: 'Add your first shop.',
            action: FilledButton(
              onPressed: () => tapped = true,
              child: const Text('Add shop'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('No shops yet'), findsOneWidget);
    expect(find.text('Add your first shop.'), findsOneWidget);
    await tester.tap(find.text('Add shop'));
    expect(tapped, isTrue);
  });

  testWidgets('ErrorView shows the failure message and retries', (
    tester,
  ) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: ErrorView(
            failure: const NetworkFailure(),
            onRetry: () => retried = true,
          ),
        ),
      ),
    );

    expect(find.text('No internet connection'), findsOneWidget);
    expect(find.textContaining('Check your network'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
  });

  testWidgets('StatusBadge shows its label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: StatusBadge(label: 'Active', color: AppColors.success),
        ),
      ),
    );
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('LoadingView shows its label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LoadingView(label: 'Loading shops...')),
      ),
    );
    expect(find.text('Loading shops...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
