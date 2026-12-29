import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../sales/domain/money.dart';
import '../data/stock_repository.dart';
import '../domain/stock.dart';
import 'daily_stock_view.dart';

/// Cashier stock filling: add the quantities received at the shop today.
class StockFillScreen extends ConsumerStatefulWidget {
  const StockFillScreen({super.key});

  @override
  ConsumerState<StockFillScreen> createState() => _StockFillScreenState();
}

class _StockFillScreenState extends ConsumerState<StockFillScreen> {
  final Map<String, TextEditingController> _qty = {};
  final TextEditingController _note = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    for (final c in _qty.values) {
      c.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  TextEditingController _controllerFor(String productId) =>
      _qty.putIfAbsent(productId, TextEditingController.new);

  Future<void> _save(String shopId) async {
    final lines = <Map<String, String>>[];
    String? error;
    for (final entry in _qty.entries) {
      final text = entry.value.text.trim();
      if (text.isEmpty) continue;
      final milli = Qty.tryParseMilli(text);
      if (milli == null || milli <= 0) {
        error = 'Enter a valid received quantity, more than zero.';
        break;
      }
      lines.add({'product_id': entry.key, 'quantity': Qty.milliToText(milli)});
    }
    if (error != null) {
      showAppSnackBar(context, error, error: true);
      return;
    }
    if (lines.isEmpty) {
      showAppSnackBar(
        context,
        'Enter the received quantity for at least one product.',
        error: true,
      );
      return;
    }
    if (_note.text.trim().length > 300) {
      showAppSnackBar(
        context,
        'The note must be 300 characters or less.',
        error: true,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(stockRepositoryProvider)
          .recordDelivery(shopId: shopId, lines: lines, note: _note.text);
      for (final c in _qty.values) {
        c.clear();
      }
      _note.clear();
      ref.invalidate(shopStockProvider(shopId));
      ref.invalidate(dayStockProvider);
      ref.invalidate(stockMovementsProvider);
      ref.invalidate(saleCatalogProvider);
      if (mounted) {
        showAppSnackBar(
          context,
          'Stock filling saved. ${lines.length} product line(s) added.',
        );
      }
    } catch (e) {
      if (mounted) showAppSnackBar(context, mapError(e).message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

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
    } else if (!profile.canFillStock) {
      body = const EmptyView(
        icon: Icons.lock_outline,
        title: 'Stock filling is not allowed',
        message:
            'Your admin has not given you permission to fill stock. '
            'Ask your admin if you need it.',
      );
    } else {
      final stock = ref.watch(shopStockProvider(shopId));
      body = AsyncValueView<List<StockLine>>(
        value: stock,
        onRetry: () => ref.invalidate(shopStockProvider(shopId)),
        isEmpty: (list) => list.isEmpty,
        emptyBuilder: (context) => const EmptyView(
          icon: Icons.inventory_2_outlined,
          title: 'No products in your shop',
          message: 'Ask your admin to add products for your shop first.',
        ),
        builder: (context, list) {
          return Column(
            children: [
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final item = list[index];
                    final leftColor = item.remaining <= 0
                        ? AppColors.danger
                        : item.isLow
                        ? AppColors.warning
                        : AppColors.success;
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${item.categoryName ?? ''}  •  '
                                    '${Formatters.money(item.price)} / ${item.unit}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Remaining: '
                                    '${Formatters.quantity(item.remaining)} '
                                    '${item.unit}',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: leftColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 150,
                              child: TextField(
                                controller: _controllerFor(item.productId),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText: 'Received',
                                  suffixText: item.unit,
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _note,
                        maxLength: 300,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                          hintText: 'For example: morning delivery',
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          onPressed: _saving ? null : () => _save(shopId),
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                          label: Text(
                            _saving ? 'Saving...' : 'Save received stock',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    return CashierShell(
      currentPath: '/cashier/stock',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Fill stock',
              subtitle:
                  'Add the quantities you received at your shop. They go to '
                  'the stock ledger with your name and the time.',
            ),
            const SizedBox(height: 12),
            const CashierStockTabs(selected: 0),
            const SizedBox(height: 12),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
