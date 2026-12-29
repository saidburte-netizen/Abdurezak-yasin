import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';

/// Cashier day report. The full report (cash, bank, Telebirr, receipts,
/// items sold, received, remaining, counted cash and difference) is built
/// in the reports update.
class DayReportScreen extends ConsumerWidget {
  const DayReportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CashierShell(
      currentPath: '/cashier/report',
      child: SingleChildScrollView(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: const [
            PageHeader(
              title: 'Day report',
              subtitle:
                  'Cash, bank, Telebirr, receipts, items sold, received, '
                  'remaining, counted cash and difference.',
            ),
            Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: EmptyView(
                  icon: Icons.summarize_outlined,
                  title: 'Day report is almost ready',
                  message:
                      'This page is part of the reports update. Your sales '
                      'and stock are not changed.',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
