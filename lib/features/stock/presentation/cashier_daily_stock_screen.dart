import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import 'daily_stock_view.dart';

/// Cashier daily stock: what was received, what was sold, what is left and
/// who filled stock, per product, for one day of the cashier's shop.
class CashierDailyStockScreen extends ConsumerStatefulWidget {
  const CashierDailyStockScreen({super.key});

  @override
  ConsumerState<CashierDailyStockScreen> createState() =>
      _CashierDailyStockScreenState();
}

class _CashierDailyStockScreenState
    extends ConsumerState<CashierDailyStockScreen> {
  late DateTime _date;

  @override
  void initState() {
    super.initState();
    _date = Formatters.businessDate(DateTime.now().toUtc());
  }

  DateTime get _today => Formatters.businessDate(DateTime.now().toUtc());

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final shopId = profile?.shopId;

    Widget body;
    if (profile == null || shopId == null) {
      body = const EmptyView(
        icon: Icons.storefront_outlined,
        title: 'No shop assigned',
        message: 'Ask your admin to assign your shop.',
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous day',
                onPressed: () => setState(
                  () => _date = _date.subtract(const Duration(days: 1)),
                ),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                Formatters.dateOnly(_date),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              IconButton(
                tooltip: 'Next day',
                onPressed: _date.isBefore(_today)
                    ? () => setState(
                        () => _date = _date.add(const Duration(days: 1)),
                      )
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              if (_date != _today)
                TextButton(
                  onPressed: () => setState(() => _date = _today),
                  child: const Text('Today'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: DailyStockView(
              shopId: shopId,
              dateKey: '$shopId|${Formatters.isoDate(_date)}',
            ),
          ),
        ],
      );
    }

    return CashierShell(
      currentPath: '/cashier/stock/daily',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PageHeader(
              title: 'Daily stock',
              subtitle:
                  'See what was received, what was sold and what is left for '
                  'your shop each day, and who filled stock.',
            ),
            const SizedBox(height: 12),
            const CashierStockTabs(selected: 1),
            const SizedBox(height: 12),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
