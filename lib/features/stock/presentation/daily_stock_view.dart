import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/state_views.dart';
import '../data/stock_repository.dart';
import '../domain/stock.dart';

/// Per-product stock activity for one shop and day, shown to admins and
/// cashiers: carried over, received, sold, remaining, and who filled stock.
class DailyStockView extends ConsumerWidget {
  const DailyStockView({
    super.key,
    required this.shopId,
    required this.dateKey,
  });

  final String shopId;
  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(dayStockProvider(dateKey));
    return AsyncValueView<List<DayStockRow>>(
      value: rows,
      onRetry: () => ref.invalidate(dayStockProvider),
      isEmpty: (list) => list.isEmpty,
      emptyBuilder: (context) => const EmptyView(
        icon: Icons.inventory_2_outlined,
        title: 'No stock activity for this day',
        message: 'Record a delivery or make a sale, then check this page.',
      ),
      builder: (context, list) {
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 1080) {
              return SingleChildScrollView(
                child: SizedBox(
                  width: double.infinity,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Price tag')),
                      DataColumn(label: Text('Category')),
                      DataColumn(label: Text('Carried over'), numeric: true),
                      DataColumn(label: Text('Received'), numeric: true),
                      DataColumn(label: Text('Sold'), numeric: true),
                      DataColumn(label: Text('Voided'), numeric: true),
                      DataColumn(label: Text('Returned'), numeric: true),
                      DataColumn(label: Text('Damaged'), numeric: true),
                      DataColumn(label: Text('Adjusted'), numeric: true),
                      DataColumn(label: Text('Remaining'), numeric: true),
                      DataColumn(label: Text('Filled by')),
                    ],
                    rows: [
                      for (final r in list)
                        DataRow(
                          cells: [
                            DataCell(Text('${r.productName} (${r.unit})')),
                            DataCell(Text(r.categoryName ?? '—')),
                            DataCell(Text(Formatters.quantity(r.carriedOver))),
                            DataCell(Text(Formatters.quantity(r.delivered))),
                            DataCell(Text(Formatters.quantity(r.sold))),
                            DataCell(Text(Formatters.quantity(r.voided))),
                            DataCell(Text(Formatters.quantity(r.returned))),
                            DataCell(Text(Formatters.quantity(r.damaged))),
                            DataCell(Text(Formatters.quantity(r.adjusted))),
                            DataCell(
                              Text(
                                Formatters.quantity(r.remaining),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: r.remaining <= 0
                                      ? AppColors.danger
                                      : AppColors.text,
                                ),
                              ),
                            ),
                            DataCell(Text(r.filledBy ?? '—')),
                          ],
                        ),
                    ],
                  ),
                ),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final r = list[index];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.productName,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  if (r.categoryName != null)
                                    Text(
                                      r.categoryName!,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              '${Formatters.quantity(r.remaining)} ${r.unit}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 14,
                          runSpacing: 6,
                          children: [
                            _Metric('Carried over', r.carriedOver),
                            _Metric('Received', r.delivered),
                            _Metric('Sold', r.sold),
                            _Metric('Voided', r.voided),
                            _Metric('Returned', r.returned),
                            _Metric('Damaged', r.damaged),
                            _Metric('Adjusted', r.adjusted),
                            _Metric('Remaining', r.remaining),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Filled by: ${r.filledBy ?? '—'}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);

  final String label;
  final num value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        Text(
          Formatters.quantity(value),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

/// Switch between filling stock and viewing the daily stock of the shop.
class CashierStockTabs extends StatelessWidget {
  const CashierStockTabs({super.key, required this.selected});

  /// 0 = Fill stock, 1 = Daily stock.
  final int selected;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<int>(
      segments: const [
        ButtonSegment(
          value: 0,
          label: Text('Fill stock'),
          icon: Icon(Icons.edit_note),
        ),
        ButtonSegment(
          value: 1,
          label: Text('Daily stock'),
          icon: Icon(Icons.today_outlined),
        ),
      ],
      selected: {selected},
      onSelectionChanged: (value) => context.go(
        value.first == 0 ? '/cashier/stock' : '/cashier/stock/daily',
      ),
    );
  }
}
