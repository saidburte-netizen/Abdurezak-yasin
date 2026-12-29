import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';
import '../../printing/data/printer_settings_repository.dart';
import '../../printing/data/printing_service.dart';
import '../../printing/domain/receipt_data.dart';
import '../../sales/data/sales_repository.dart';
import '../../sales/domain/sale.dart';
import '../../settings/data/settings_repository.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';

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
                            return _AdminReceiptCard(sale: item);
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
  const _AdminReceiptCard({required this.sale});

  final SaleWithItems sale;

  Future<void> _reprint(BuildContext context, WidgetRef ref) async {
    try {
      final settings = await ref.read(printerSettingsProvider.future);
      if (!context.mounted) return;
      final shop = Shop(
        id: sale.sale.shopId,
        name: sale.sale.shopName ?? 'Shop',
        address: null,
        phone: null,
        isActive: true,
      );
      final receiptSettings = await ref
          .read(settingsRepositoryProvider)
          .fetch();
      if (!context.mounted) return;
      final receipt = ReceiptData.fromSale(
        sale: sale,
        settings: receiptSettings,
        shop: shop,
        cashierName: '',
      );
      await ref
          .read(printingServiceProvider)
          .printReceipt(
            context: context,
            data: receipt.asCopy(),
            settings: settings,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copy sent to the printer.')),
        );
      }
    } on PrintFailure catch (failure) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Could not print.')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = sale.sale;
    return Card(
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
                    '${Formatters.dateTime(s.createdAt)}  •  ${s.paymentMethod.label}',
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
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Reprint',
              onPressed: () => _reprint(context, ref),
              icon: const Icon(Icons.print),
            ),
          ],
        ),
      ),
    );
  }
}
