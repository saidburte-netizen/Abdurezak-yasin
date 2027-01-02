import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/sales_shell.dart';
import '../../../core/widgets/state_views.dart';
import '../data/sales_repository.dart';
import '../domain/sale.dart';

/// Sales person receipts: every branch receipt, read only. Tap a receipt to
/// view it and print a copy. Sales cannot be edited, deleted or voided here.
class SalesReceiptsScreen extends ConsumerStatefulWidget {
  const SalesReceiptsScreen({super.key});

  @override
  ConsumerState<SalesReceiptsScreen> createState() =>
      _SalesReceiptsScreenState();
}

class _SalesReceiptsScreenState extends ConsumerState<SalesReceiptsScreen> {
  String _period = 'day';
  DateTime _date = DateTime.now();

  AdminSaleFilter get _filter {
    final d = DateTime(_date.year, _date.month, _date.day);
    DateTime from;
    DateTime to;
    switch (_period) {
      case 'week':
        final monday = d.subtract(Duration(days: d.weekday - 1));
        from = monday;
        to = monday.add(const Duration(days: 7));
        break;
      case 'month':
        from = DateTime(d.year, d.month, 1);
        to = DateTime(d.year, d.month + 1, 1);
        break;
      case 'year':
        from = DateTime(d.year, 1, 1);
        to = DateTime(d.year + 1, 1, 1);
        break;
      default:
        from = d;
        to = d.add(const Duration(days: 1));
    }
    return AdminSaleFilter(from: from, to: to);
  }

  @override
  Widget build(BuildContext context) {
    final sales = ref.watch(allSalesProvider(_filter));
    return SalesShell(
      currentPath: '/sales/receipts',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Receipts',
              subtitle:
                  'Branch receipts. Tap a receipt to view it. Only the admin '
                  'can edit or delete a receipt.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => ref.invalidate(allSalesProvider(_filter)),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'day', label: Text('Day')),
                    ButtonSegment(value: 'week', label: Text('Week')),
                    ButtonSegment(value: 'month', label: Text('Month')),
                    ButtonSegment(value: 'year', label: Text('Year')),
                  ],
                  selected: {_period},
                  onSelectionChanged: (s) => setState(() => _period = s.first),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => setState(
                        () => _date = _date.subtract(const Duration(days: 1)),
                      ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(Formatters.dateOnly(_date)),
                    IconButton(
                      onPressed: () => setState(
                        () => _date = _date.add(const Duration(days: 1)),
                      ),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: AsyncValueView<List<SaleWithItems>>(
                value: sales,
                onRetry: () => ref.invalidate(allSalesProvider(_filter)),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => const EmptyView(
                  icon: Icons.receipt_long_outlined,
                  title: 'No receipts',
                  message: 'No receipts match this period.',
                ),
                builder: (context, list) {
                  final total = list.fold<double>(
                    0,
                    (sum, e) => sum + e.sale.total,
                  );
                  return Column(
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Text(
                                '${list.length} receipt(s)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                'Total: ${Formatters.money(total)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView.separated(
                          itemCount: list.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final s = list[index].sale;
                            return Card(
                              key: Key('sales_receipt_${s.id}'),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () =>
                                    context.push('/sales/receipt/${s.id}'),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              s.receiptNumber,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              '${Formatters.dateTime(s.createdAt)}  •  '
                                              '${s.paymentMethod.label}'
                                              '${(s.cashierName ?? '').isNotEmpty ? '  •  ${s.cashierName}' : ''}'
                                              '${(s.shopName ?? '').isNotEmpty ? '  •  ${s.shopName}' : ''}',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            Formatters.money(s.total),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          if (s.isVoided)
                                            const Text(
                                              'Voided',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: AppColors.danger,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.chevron_right,
                                        color: AppColors.textMuted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
