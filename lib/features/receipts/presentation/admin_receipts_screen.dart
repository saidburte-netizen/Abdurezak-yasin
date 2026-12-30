import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../sales/data/sales_repository.dart';
import '../../sales/domain/sale.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../history/data/history_repository.dart';
import '../../history/domain/history_entry.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../stock/data/stock_repository.dart';
import 'sale_edit_dialog.dart';
import '../../shops/data/shop_repository.dart';

class AdminReceiptsScreen extends ConsumerStatefulWidget {
  const AdminReceiptsScreen({super.key});

  @override
  ConsumerState<AdminReceiptsScreen> createState() =>
      _AdminReceiptsScreenState();
}

class _AdminReceiptsScreenState extends ConsumerState<AdminReceiptsScreen> {
  String? _shopId;
  String? _cashierId;
  String _period = 'day';
  DateTime _date = DateTime.now();

  AdminSaleFilter get _filter {
    DateTime from;
    DateTime to;
    switch (_period) {
      case 'week':
        final monday = _date.subtract(Duration(days: _date.weekday - 1));
        from = DateTime(monday.year, monday.month, monday.day);
        to = from.add(const Duration(days: 7));
        break;
      case 'month':
        from = DateTime(_date.year, _date.month, 1);
        to = DateTime(_date.year, _date.month + 1, 1);
        break;
      case 'year':
        from = DateTime(_date.year, 1, 1);
        to = DateTime(_date.year + 1, 1, 1);
        break;
      default:
        from = DateTime(_date.year, _date.month, _date.day);
        to = from.add(const Duration(days: 1));
    }
    return AdminSaleFilter(
      shopId: _shopId,
      cashierId: _cashierId,
      from: from,
      to: to,
    );
  }

  void _refreshAfterSaleChange() {
    ref.invalidate(allSalesProvider);
    ref.invalidate(ownSalesProvider);
    ref.invalidate(shopStockProvider);
    ref.invalidate(dayStockProvider);
    ref.invalidate(stockMovementsProvider);
    ref.invalidate(saleCatalogProvider);
  }

  Future<void> _editSale(SaleWithItems item) async {
    final message = await showSaleEditDialog(context, ref, item.sale.id);
    if (!mounted || message == null) return;
    _refreshAfterSaleChange();
    showAppSnackBar(context, message);
  }

  Future<void> _deleteSale(SaleWithItems item) async {
    final s = item.sale;
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete receipt ${s.receiptNumber}?',
      message:
          'Total ${Formatters.money(s.total)}. Stock goes back and the '
          'receipt leaves lists and totals. It stays in History and can be '
          'restored.',
    );
    if (reason == null || !mounted) return;
    try {
      await ref
          .read(historyRepositoryProvider)
          .deleteRecord(HistoryEntity.sale, s.id, reason);
      if (!mounted) return;
      _refreshAfterSaleChange();
      showAppSnackBar(
        context,
        'Receipt deleted. Stock is corrected. Restore it from History.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider);
    final cashiers = ref.watch(cashiersProvider);
    final sales = ref.watch(allSalesProvider(_filter));

    return AdminShell(
      currentPath: '/admin/receipts',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Receipts',
              subtitle: "All cashiers' receipts, with filters and totals.",
              actions: [
                FilledButton.icon(
                  key: const Key('admin_receipts_new_sale'),
                  onPressed: () => context.go('/admin/sale'),
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('New sale'),
                ),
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
                SizedBox(
                  width: 200,
                  child: shops.when(
                    data: (list) => DropdownButtonFormField<String?>(
                      initialValue: _shopId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Shop',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All shops'),
                        ),
                        for (final s in list)
                          DropdownMenuItem<String?>(
                            value: s.id,
                            child: Text(s.name),
                          ),
                      ],
                      onChanged: (v) => setState(() => _shopId = v),
                    ),
                    loading: () => const LinearProgressIndicator(),
                    error: (_, _) => const Text('Could not load shops'),
                  ),
                ),
                SizedBox(
                  width: 200,
                  child: cashiers.when(
                    data: (list) => DropdownButtonFormField<String?>(
                      initialValue: _cashierId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Cashier',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All cashiers'),
                        ),
                        for (final c in list)
                          DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(c.fullName),
                          ),
                      ],
                      onChanged: (v) => setState(() => _cashierId = v),
                    ),
                    loading: () => const LinearProgressIndicator(),
                    error: (_, _) => const Text('Could not load cashiers'),
                  ),
                ),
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
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.receipt_long_outlined,
                  title: 'No receipts',
                  message: 'No sales match these filters.',
                  action: FilledButton.icon(
                    onPressed: () => context.go('/admin/sale'),
                    icon: const Icon(Icons.point_of_sale),
                    label: const Text('Create sale'),
                  ),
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
                                'Total: ${Formatters.money(total, currency: 'ETB')}',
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
                            final item = list[index];
                            return _AdminReceiptCard(
                              sale: item,
                              onEdit: () => _editSale(item),
                              onDelete: () => _deleteSale(item),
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

class _AdminReceiptCard extends ConsumerWidget {
  const _AdminReceiptCard({
    required this.sale,
    required this.onEdit,
    required this.onDelete,
  });

  final SaleWithItems sale;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = sale.sale;
    return Card(
      key: Key('admin_receipt_${s.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/admin/receipt/${s.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.receiptNumber,
                      style: const TextStyle(fontWeight: FontWeight.w700),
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
              Text(
                Formatters.money(s.total, currency: 'ETB'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 4),
              RecordMenuButton(
                menuKey: Key('admin_receipt_menu_${s.id}'),
                onEdit: onEdit,
                onDelete: onDelete,
              ),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
