import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../data/stock_repository.dart';
import '../domain/stock.dart';

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _qtyText(num value) => Formatters.quantity(value);

/// Admin edit of a stock delivery. The server corrects stock in one
/// transaction and saves old and new values in History.
Future<String?> showStockDeliveryEditDialog(
  BuildContext context,
  WidgetRef ref,
  StockDeliveryRecord delivery,
) async {
  final message = await showDialog<String>(
    context: context,
    builder: (_) => _StockDeliveryEditDialog(delivery: delivery),
  );
  return message;
}

class _StockDeliveryEditDialog extends ConsumerStatefulWidget {
  const _StockDeliveryEditDialog({required this.delivery});

  final StockDeliveryRecord delivery;

  @override
  ConsumerState<_StockDeliveryEditDialog> createState() =>
      _StockDeliveryEditDialogState();
}

class _StockDeliveryEditDialogState
    extends ConsumerState<_StockDeliveryEditDialog> {
  late DateTime _date;
  late final TextEditingController _note;
  final Map<String, TextEditingController> _qty = {};
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final d = widget.delivery;
    _date = DateTime(
      d.businessDate.year,
      d.businessDate.month,
      d.businessDate.day,
    );
    _note = TextEditingController(text: d.note ?? '');
    for (final item in d.items) {
      _qty[item.productId] = TextEditingController(
        text: _qtyText(item.quantity),
      );
    }
  }

  @override
  void dispose() {
    _note.dispose();
    for (final c in _qty.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final items = <Map<String, dynamic>>[];
    for (final item in widget.delivery.items) {
      final text = _qty[item.productId]?.text.trim() ?? '';
      final value = num.tryParse(text);
      if (value == null || value <= 0) {
        setState(() => _error = 'Each quantity must be more than zero.');
        return;
      }
      items.add({'product_id': item.productId, 'quantity': value.toString()});
    }
    if (items.isEmpty) {
      setState(() => _error = 'This delivery has no lines to edit.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(stockRepositoryProvider).editStockDelivery({
        'id': widget.delivery.id,
        'business_date': _isoDate(_date),
        'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
        'items': items,
      });
      if (!mounted) return;
      Navigator.of(context).pop('Delivery updated. Stock is corrected.');
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = mapError(error).message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit stock delivery'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Stock and every total are corrected in one step. The stock '
                'ledger keeps a correction row.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 366)),
                  );
                  if (picked != null && mounted) {
                    setState(() => _date = picked);
                  }
                },
                icon: const Icon(Icons.event, size: 18),
                label: Text('Date: ${Formatters.dateOnly(_date)}'),
              ),
              const SizedBox(height: 10),
              for (final item in widget.delivery.items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.productName} (${item.unit})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      SizedBox(
                        width: 120,
                        child: TextField(
                          key: Key('stock_delivery_qty_${item.productId}'),
                          controller: _qty[item.productId],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Quantity',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              TextField(
                controller: _note,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  counterText: '',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: AppColors.danger),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('stock_delivery_edit_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save delivery'),
        ),
      ],
    );
  }
}

/// Admin edit of a manual stock entry (returned, damaged or adjustment).
Future<String?> showStockEntryEditDialog(
  BuildContext context,
  WidgetRef ref,
  StockEntryRecord entry,
) async {
  return showDialog<String>(
    context: context,
    builder: (_) => _StockEntryEditDialog(entry: entry),
  );
}

class _StockEntryEditDialog extends ConsumerStatefulWidget {
  const _StockEntryEditDialog({required this.entry});

  final StockEntryRecord entry;

  @override
  ConsumerState<_StockEntryEditDialog> createState() =>
      _StockEntryEditDialogState();
}

class _StockEntryEditDialogState extends ConsumerState<_StockEntryEditDialog> {
  late String _type;
  late final TextEditingController _qty;
  late final TextEditingController _note;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    _type = e.movementType;
    _qty = TextEditingController(
      text: e.movementType == 'adjustment'
          ? _qtyText(e.quantityChange)
          : _qtyText(e.quantityChange.abs()),
    );
    _note = TextEditingController(text: e.note ?? '');
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final text = _qty.text.trim();
    final value = num.tryParse(text);
    if (value == null || value == 0) {
      setState(
        () => _error = _type == 'adjustment'
            ? 'Enter a change such as -2 or 5. It cannot be zero.'
            : 'Enter a quantity more than zero.',
      );
      return;
    }
    if (_type != 'adjustment' && value < 0) {
      setState(() => _error = 'Enter a quantity more than zero.');
      return;
    }
    if (_type == 'adjustment' && _note.text.trim().length < 3) {
      setState(() => _error = 'Write a note for the adjustment.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(stockRepositoryProvider).editStockEntry({
        'id': widget.entry.id,
        'movement_type': _type,
        'quantity': text,
        'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
      });
      if (!mounted) return;
      Navigator.of(context).pop('Stock entry updated. Stock is corrected.');
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = mapError(error).message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit stock entry  •  ${widget.entry.productName}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Returned'),
                  selected: _type == 'return',
                  onSelected: (_) => setState(() => _type = 'return'),
                ),
                ChoiceChip(
                  label: const Text('Damaged'),
                  selected: _type == 'damage',
                  onSelected: (_) => setState(() => _type = 'damage'),
                ),
                ChoiceChip(
                  label: const Text('Adjustment (+/-)'),
                  selected: _type == 'adjustment',
                  onSelected: (_) => setState(() => _type = 'adjustment'),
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
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _note,
              maxLength: 300,
              decoration: InputDecoration(
                labelText: _type == 'adjustment'
                    ? 'Note (required)'
                    : 'Note (optional)',
                counterText: '',
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('stock_entry_edit_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save change'),
        ),
      ],
    );
  }
}
