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
import '../../sales/data/sale_catalog_repository.dart';
import '../../sales/domain/money.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';
import '../../history/data/history_repository.dart';
import '../../history/domain/history_entry.dart';
import '../data/stock_repository.dart';
import '../domain/stock.dart';
import 'daily_stock_view.dart';
import 'stock_edit_dialogs.dart';

/// Admin page: deliveries and stock ledger.
///
/// "Daily stock" shows carried over, delivered, sold, voided, returned,
/// damaged, adjusted and remaining per product for a shop and day.
/// "Ledger" shows every stock movement with user and time.
class DeliveriesScreen extends ConsumerStatefulWidget {
  const DeliveriesScreen({super.key});

  @override
  ConsumerState<DeliveriesScreen> createState() => _DeliveriesScreenState();
}

class _DeliveriesScreenState extends ConsumerState<DeliveriesScreen> {
  String? _shopId;
  late DateTime _date;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _date = Formatters.businessDate(DateTime.now().toUtc());
  }

  DateTime get _today => Formatters.businessDate(DateTime.now().toUtc());

  void _refreshAll(String shopId) {
    ref.invalidate(shopStockProvider(shopId));
    ref.invalidate(dayStockProvider);
    ref.invalidate(stockMovementsProvider(shopId));
    ref.invalidate(stockDeliveriesProvider(shopId));
    ref.invalidate(stockEntriesProvider(shopId));
    ref.invalidate(saleCatalogProvider);
  }

  Future<void> _recordDelivery(String shopId, String shopName) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _DeliveryDialog(shopId: shopId, shopName: shopName),
    );
    if (saved == true && mounted) {
      _refreshAll(shopId);
      showAppSnackBar(context, 'Delivery saved. Stock is updated.');
    }
  }

  Future<void> _adjust(String shopId, String shopName) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _AdjustDialog(shopId: shopId, shopName: shopName),
    );
    if (saved == true && mounted) {
      _refreshAll(shopId);
      showAppSnackBar(context, 'Stock change saved.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final shopsAsync = ref.watch(shopsProvider);

    return AdminShell(
      currentPath: '/admin/deliveries',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Deliveries and stock',
              subtitle:
                  'Record deliveries, see what was sold and what is left, and '
                  'check every stock movement.',
              actions: [
                FilledButton.icon(
                  key: const Key('deliveries_add_stock'),
                  onPressed: () => context.push('/admin/stock'),
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('Add stock'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<Shop>>(
                value: shopsAsync,
                onRetry: () => ref.invalidate(shopsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.storefront_outlined,
                  title: 'No shops yet',
                  message: 'Add a shop first, then record deliveries here.',
                  action: FilledButton.icon(
                    onPressed: () => context.go('/admin/shops'),
                    icon: const Icon(Icons.add),
                    label: const Text('Add shop'),
                  ),
                ),
                builder: (context, shops) {
                  final active = shops.where((s) => s.isActive).toList();
                  final usable = active.isEmpty ? shops : active;
                  final shop = usable.firstWhere(
                    (s) => s.id == _shopId,
                    orElse: () => usable.first,
                  );
                  final shopId = shop.id;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 240,
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(shopId),
                              initialValue: shopId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Shop',
                                isDense: true,
                              ),
                              items: [
                                for (final s in usable)
                                  DropdownMenuItem(
                                    value: s.id,
                                    child: Text(
                                      s.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) =>
                                  setState(() => _shopId = value),
                            ),
                          ),
                          SegmentedButton<int>(
                            segments: const [
                              ButtonSegment(
                                value: 0,
                                label: Text('Daily stock'),
                                icon: Icon(Icons.today_outlined),
                              ),
                              ButtonSegment(
                                value: 1,
                                label: Text('Ledger'),
                                icon: Icon(Icons.history),
                              ),
                              ButtonSegment(
                                value: 2,
                                label: Text('Entries'),
                                icon: Icon(Icons.list_alt),
                              ),
                            ],
                            selected: {_tab},
                            onSelectionChanged: (s) =>
                                setState(() => _tab = s.first),
                          ),
                          FilledButton.icon(
                            onPressed: () => _recordDelivery(shopId, shop.name),
                            icon: const Icon(Icons.local_shipping_outlined),
                            label: const Text('Record delivery'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _adjust(shopId, shop.name),
                            icon: const Icon(Icons.tune),
                            label: const Text('Adjust stock'),
                          ),
                        ],
                      ),
                      if (_tab == 0) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Previous day',
                              onPressed: () => setState(
                                () => _date = _date.subtract(
                                  const Duration(days: 1),
                                ),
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
                                      () => _date = _date.add(
                                        const Duration(days: 1),
                                      ),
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
                      ] else
                        const SizedBox(height: 12),
                      Expanded(
                        child: _tab == 0
                            ? DailyStockView(
                                shopId: shopId,
                                dateKey: '$shopId|${Formatters.isoDate(_date)}',
                              )
                            : _tab == 1
                            ? _Ledger(shopId: shopId)
                            : _EntriesList(
                                shopId: shopId,
                                onChanged: () => _refreshAll(shopId),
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

class _Ledger extends ConsumerWidget {
  const _Ledger({required this.shopId});

  final String shopId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movements = ref.watch(stockMovementsProvider(shopId));
    return AsyncValueView<List<StockMovement>>(
      value: movements,
      onRetry: () => ref.invalidate(stockMovementsProvider(shopId)),
      isEmpty: (list) => list.isEmpty,
      emptyBuilder: (context) => const EmptyView(
        icon: Icons.history,
        title: 'No stock movements yet',
        message: 'Deliveries and sales will appear here with user and time.',
      ),
      builder: (context, list) {
        return ListView.separated(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final m = list[index];
            final positive = m.quantityChange >= 0;
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: positive
                            ? const Color(0xFFD7EFE3)
                            : const Color(0xFFFADAD7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        positive ? Icons.add : Icons.remove,
                        color: positive ? AppColors.success : AppColors.danger,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${m.productName}  •  ${m.typeLabel}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${Formatters.dateTime(m.createdAt)}'
                            '${m.createdByName == null ? '' : '  •  ${m.createdByName}'}'
                            '${m.note == null || m.note!.isEmpty ? '' : '  •  ${m.note}'}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${positive ? '+' : ''}${Formatters.quantity(m.quantityChange)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: positive
                                ? AppColors.success
                                : AppColors.danger,
                          ),
                        ),
                        Text(
                          '${Formatters.quantity(m.quantityBefore)} -> '
                          '${Formatters.quantity(m.quantityAfter)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DeliveryDialog extends ConsumerStatefulWidget {
  const _DeliveryDialog({required this.shopId, required this.shopName});

  final String shopId;
  final String shopName;

  @override
  ConsumerState<_DeliveryDialog> createState() => _DeliveryDialogState();
}

class _DeliveryDialogState extends ConsumerState<_DeliveryDialog> {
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

  TextEditingController _controllerFor(String id) =>
      _qty.putIfAbsent(id, TextEditingController.new);

  Future<void> _save() async {
    final lines = <Map<String, String>>[];
    for (final entry in _qty.entries) {
      final text = entry.value.text.trim();
      if (text.isEmpty) continue;
      final milli = Qty.tryParseMilli(text);
      if (milli == null || milli <= 0) {
        showAppSnackBar(
          context,
          'Enter a valid quantity, more than zero.',
          error: true,
        );
        return;
      }
      lines.add({'product_id': entry.key, 'quantity': Qty.milliToText(milli)});
    }
    if (lines.isEmpty) {
      showAppSnackBar(
        context,
        'Enter the delivered quantity for at least one price tag.',
        error: true,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(stockRepositoryProvider)
          .recordDelivery(
            shopId: widget.shopId,
            lines: lines,
            note: _note.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stock = ref.watch(shopStockProvider(widget.shopId));
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Record delivery  •  ${widget.shopName}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                'Enter the quantity that arrived today. Leave other fields '
                'empty.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: AsyncValueView<List<StockLine>>(
                  value: stock,
                  onRetry: () =>
                      ref.invalidate(shopStockProvider(widget.shopId)),
                  isEmpty: (list) => list.isEmpty,
                  emptyBuilder: (context) => const EmptyView(
                    icon: Icons.inventory_2_outlined,
                    title: 'No stocked price tags',
                    message:
                        'Add price tags first. Price tags appear here after the '
                        'first delivery or when stock is set.',
                  ),
                  builder: (context, list) {
                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = list[index];
                        return Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    'Left: ${Formatters.quantity(item.remaining)} '
                                    '${item.unit}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 140,
                              child: TextField(
                                controller: _controllerFor(item.productId),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText: 'Quantity',
                                  suffixText: item.unit,
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'For example: supplier, invoice number',
                  isDense: true,
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving...' : 'Save delivery'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdjustDialog extends ConsumerStatefulWidget {
  const _AdjustDialog({required this.shopId, required this.shopName});

  final String shopId;
  final String shopName;

  @override
  ConsumerState<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends ConsumerState<_AdjustDialog> {
  String? _productId;
  String _type = 'return';
  final TextEditingController _qty = TextEditingController();
  final TextEditingController _note = TextEditingController();
  String? _qtyError;
  String? _noteError;
  bool _saving = false;

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  static final RegExp _signedQty = RegExp(r'^-?\d{1,9}(\.\d{1,3})?$');

  Future<void> _save() async {
    final productId = _productId;
    if (productId == null) {
      showAppSnackBar(context, 'Choose a price tag.', error: true);
      return;
    }
    final qtyText = _qty.text.trim();
    final milli = _signedQty.hasMatch(qtyText)
        ? Qty.tryParseMilli(qtyText)
        : null;
    if (milli == null || milli == 0) {
      setState(
        () => _qtyError = _type == 'adjustment'
            ? 'Enter a change such as -2 or 5. It cannot be zero.'
            : 'Enter a quantity more than zero.',
      );
      return;
    }
    if (_type != 'adjustment' && milli < 0) {
      setState(() => _qtyError = 'Enter a quantity more than zero.');
      return;
    }
    if (_type == 'adjustment' && _note.text.trim().length < 3) {
      setState(() => _noteError = 'Write a note for the adjustment.');
      return;
    }
    setState(() {
      _qtyError = null;
      _noteError = null;
      _saving = true;
    });
    try {
      await ref
          .read(stockRepositoryProvider)
          .adjustStock(
            shopId: widget.shopId,
            productId: productId,
            type: _type,
            quantity: Qty.milliToText(milli),
            note: _note.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stock = ref.watch(shopStockProvider(widget.shopId));
    final lines = stock.value ?? const <StockLine>[];
    final selected = lines.any((l) => l.productId == _productId)
        ? _productId
        : null;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Adjust stock  •  ${widget.shopName}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey(selected ?? 'none'),
                initialValue: selected,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Price tag',
                  isDense: true,
                ),
                items: [
                  for (final l in lines)
                    DropdownMenuItem(
                      value: l.productId,
                      child: Text(
                        '${l.name} (${Formatters.quantity(l.remaining)} ${l.unit} left)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _productId = value),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Returned'),
                    selected: _type == 'return',
                    onSelected: (_) => setState(() {
                      _type = 'return';
                      _qtyError = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Damaged'),
                    selected: _type == 'damage',
                    onSelected: (_) => setState(() {
                      _type = 'damage';
                      _qtyError = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Adjustment (+/-)'),
                    selected: _type == 'adjustment',
                    onSelected: (_) => setState(() {
                      _type = 'adjustment';
                      _qtyError = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _qty,
                keyboardType: TextInputType.numberWithOptions(
                  decimal: true,
                  signed: _type == 'adjustment',
                ),
                decoration: InputDecoration(
                  labelText: _type == 'adjustment'
                      ? 'Change (use - to reduce)'
                      : 'Quantity',
                  isDense: true,
                  errorText: _qtyError,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: _type == 'adjustment'
                      ? 'Note (required)'
                      : 'Note (optional)',
                  isDense: true,
                  counterText: '',
                  errorText: _noteError,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving...' : 'Save change'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Saved stock deliveries and manual stock entries with an admin three-dot
/// menu on each record. Editing or deleting corrects stock and totals.
class _EntriesList extends ConsumerWidget {
  const _EntriesList({required this.shopId, required this.onChanged});

  final String shopId;
  final VoidCallback onChanged;

  Future<void> _editDelivery(
    BuildContext context,
    WidgetRef ref,
    StockDeliveryRecord delivery,
  ) async {
    final message = await showStockDeliveryEditDialog(context, ref, delivery);
    if (message != null && context.mounted) {
      onChanged();
      showAppSnackBar(context, message);
    }
  }

  Future<void> _editEntry(
    BuildContext context,
    WidgetRef ref,
    StockEntryRecord entry,
  ) async {
    final message = await showStockEntryEditDialog(context, ref, entry);
    if (message != null && context.mounted) {
      onChanged();
      showAppSnackBar(context, message);
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    String entity,
    String id,
    String label,
  ) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete this $label?',
      message:
          'Stock is corrected and every total changes. It stays in History '
          'and can be restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref
          .read(historyRepositoryProvider)
          .deleteRecord(entity, id, reason);
      if (!context.mounted) return;
      onChanged();
      showAppSnackBar(
        context,
        '${label[0].toUpperCase()}${label.substring(1)} deleted. Stock is '
        'corrected. Restore it from History.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deliveries = ref.watch(stockDeliveriesProvider(shopId));
    final entries = ref.watch(stockEntriesProvider(shopId));
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Text(
          'Stock deliveries',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        AsyncValueView<List<StockDeliveryRecord>>(
          value: deliveries,
          onRetry: () => ref.invalidate(stockDeliveriesProvider(shopId)),
          isEmpty: (list) => list.isEmpty,
          emptyBuilder: (context) => const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text(
              'No stock deliveries for this shop yet.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
          builder: (context, list) {
            return Column(
              children: [
                for (final d in list)
                  Card(
                    key: Key('stock_delivery_${d.id}'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${Formatters.dateOnly(d.businessDate)}'
                                  '${(d.createdByName ?? '').isEmpty ? '' : '  •  ${d.createdByName}'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  d.items
                                      .map(
                                        (i) =>
                                            '${i.productName} x ${Formatters.quantity(i.quantity)}',
                                      )
                                      .join(', '),
                                  style: const TextStyle(fontSize: 13),
                                ),
                                if ((d.note ?? '').trim().isNotEmpty)
                                  Text(
                                    'Note: ${d.note!.trim()}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          RecordMenuButton(
                            menuKey: Key('stock_delivery_menu_${d.id}'),
                            onEdit: () => _editDelivery(context, ref, d),
                            onDelete: () => _delete(
                              context,
                              ref,
                              HistoryEntity.stockDelivery,
                              d.id,
                              'delivery',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        Text(
          'Stock entries (returned, damaged, adjustment)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        AsyncValueView<List<StockEntryRecord>>(
          value: entries,
          onRetry: () => ref.invalidate(stockEntriesProvider(shopId)),
          isEmpty: (list) => list.isEmpty,
          emptyBuilder: (context) => const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text(
              'No manual stock entries for this shop yet.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
          builder: (context, list) {
            return Column(
              children: [
                for (final e in list)
                  Card(
                    key: Key('stock_entry_${e.id}'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${e.productName}  •  ${e.typeLabel}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${Formatters.dateOnly(e.businessDate)}'
                                  '${(e.createdByName ?? '').isEmpty ? '' : '  •  ${e.createdByName}'}'
                                  '${(e.note ?? '').trim().isEmpty ? '' : '  •  ${e.note!.trim()}'}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${e.quantityChange > 0 ? '+' : ''}'
                            '${Formatters.quantity(e.quantityChange)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: e.quantityChange >= 0
                                  ? AppColors.success
                                  : AppColors.danger,
                            ),
                          ),
                          RecordMenuButton(
                            menuKey: Key('stock_entry_menu_${e.id}'),
                            onEdit: () => _editEntry(context, ref, e),
                            onDelete: () => _delete(
                              context,
                              ref,
                              HistoryEntity.stockEntry,
                              e.id,
                              'stock entry',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
