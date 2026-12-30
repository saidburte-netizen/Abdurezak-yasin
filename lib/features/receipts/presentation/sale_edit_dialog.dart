import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../products/data/product_repository.dart';
import '../../products/domain/product.dart';
import '../../sales/data/sales_repository.dart';
import '../../sales/domain/money.dart';
import '../../sales/domain/sale.dart';

String _priceText(num price) =>
    price == price.roundToDouble() ? price.toInt().toString() : '$price';

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Admin edit of a saved receipt. The server corrects stock, totals and the
/// receipt snapshot in one transaction. The receipt is marked EDITED and the
/// original snapshot is kept.
Future<String?> showSaleEditDialog(
  BuildContext context,
  WidgetRef ref,
  String saleId,
) async {
  SaleWithItems? data;
  try {
    data = await ref.read(salesRepositoryProvider).getSale(saleId);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(mapError(error).message),
          backgroundColor: AppColors.danger,
        ),
      );
    }
    return null;
  }
  if (data == null || !context.mounted) return null;
  final message = await showDialog<String>(
    context: context,
    builder: (_) => _SaleEditDialog(data: data!),
  );
  return message;
}

class _LineDraft {
  _LineDraft({
    required this.productId,
    required this.name,
    required this.unit,
    required this.categoryName,
    required String qty,
    required String price,
  }) : qtyController = TextEditingController(text: qty),
       priceController = TextEditingController(text: price);

  final String productId;
  final String name;
  final String unit;
  final String categoryName;
  final TextEditingController qtyController;
  final TextEditingController priceController;

  void dispose() {
    qtyController.dispose();
    priceController.dispose();
  }
}

class _SaleEditDialog extends ConsumerStatefulWidget {
  const _SaleEditDialog({required this.data});

  final SaleWithItems data;

  @override
  ConsumerState<_SaleEditDialog> createState() => _SaleEditDialogState();
}

class _SaleEditDialogState extends ConsumerState<_SaleEditDialog> {
  final List<_LineDraft> _lines = [];
  late final TextEditingController _discount;
  late final TextEditingController _cashReceived;
  late final TextEditingController _reference;
  late PaymentMethod _method;
  late DateTime _date;
  String? _addProductId;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final sale = widget.data.sale;
    for (final item in widget.data.items) {
      _lines.add(
        _LineDraft(
          productId: item.productId,
          name: item.productName,
          unit: item.unit,
          categoryName: item.categoryName,
          qty: Formatters.quantity(item.quantity),
          price: _priceText(item.unitPrice),
        ),
      );
    }
    _discount = TextEditingController(text: _priceText(sale.discountAmount));
    _cashReceived = TextEditingController(text: _priceText(sale.cashReceived));
    _reference = TextEditingController(text: sale.paymentReference ?? '');
    _method = sale.paymentMethod;
    final d = sale.businessDate;
    _date = DateTime(d.year, d.month, d.day);
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    _discount.dispose();
    _cashReceived.dispose();
    _reference.dispose();
    super.dispose();
  }

  num _lineTotal(_LineDraft line) {
    final milli = Qty.tryParseMilli(line.qtyController.text.trim());
    final price = num.tryParse(line.priceController.text.trim()) ?? 0;
    if (milli == null) return 0;
    return (milli / 1000) * price;
  }

  num get _subtotal => _lines.fold(0, (s, l) => s + _lineTotal(l));
  num get _discountValue =>
      num.tryParse(_discount.text.trim().replaceAll(',', '')) ?? 0;
  num get _total => _subtotal - _discountValue;

  Future<void> _save() async {
    if (_saving) return;
    final items = <Map<String, dynamic>>[];
    for (final line in _lines) {
      if (line.productId.isEmpty) {
        setState(() => _error = 'Cannot keep an old line without a price tag.');
        return;
      }
      final milli = Qty.tryParseMilli(line.qtyController.text.trim());
      if (milli == null || milli <= 0) {
        setState(() => _error = 'Each quantity must be more than zero.');
        return;
      }
      final price = num.tryParse(line.priceController.text.trim());
      if (price == null || price < 0) {
        setState(() => _error = 'Each unit price must be zero or more.');
        return;
      }
      items.add({
        'product_id': line.productId,
        'quantity': Qty.milliToText(milli),
        'unit_price': price.toStringAsFixed(2),
      });
    }
    if (items.isEmpty) {
      setState(() => _error = 'Add at least one price tag to the receipt.');
      return;
    }
    final discount = num.tryParse(_discount.text.trim().replaceAll(',', ''));
    if (discount == null || discount < 0 || discount > _subtotal) {
      setState(
        () => _error = 'The discount must be between zero and the subtotal.',
      );
      return;
    }
    final cash = num.tryParse(_cashReceived.text.trim().replaceAll(',', ''));
    if (_method.isCash && (cash == null || cash < _total)) {
      setState(() => _error = 'Cash received is less than the new total.');
      return;
    }
    final reference = _reference.text.trim();
    if (!_method.isCash && reference.isEmpty) {
      final hadPhoto = (widget.data.sale.paymentPhotoPath ?? '').isNotEmpty;
      if (!hadPhoto) {
        setState(
          () => _error = 'Enter the payment reference number or keep a photo.',
        );
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(salesRepositoryProvider).editSale({
        'id': widget.data.sale.id,
        'items': items,
        'discount_amount': discount.toStringAsFixed(2),
        'payment_method': _method.dbValue,
        'payment_reference': reference.isEmpty ? null : reference,
        'cash_received': _method.isCash
            ? cash!.toStringAsFixed(2)
            : (widget.data.sale.cashReceived.toStringAsFixed(2)),
        'business_date': _isoDate(_date),
      });
      if (!mounted) return;
      Navigator.of(context).pop('Receipt updated. It is marked EDITED.');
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
    final products = (ref.watch(productsProvider).value ?? const <Product>[])
        .where((p) => p.isActive)
        .toList();
    final addItems = <DropdownMenuItem<String>>[
      for (final p in products)
        DropdownMenuItem(
          value: p.id,
          child: Text(
            '${p.categoryName == null ? '' : '${p.categoryName} • '}${p.name} (${Formatters.money(p.price)})',
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    final selectedAdd = addItems.any((i) => i.value == _addProductId)
        ? _addProductId
        : null;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Edit receipt ${widget.data.sale.receiptNumber}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                'Stock and every total are corrected in one step. The receipt '
                'is marked EDITED and the original snapshot is kept.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _lines.length; i++) ...[
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _lines[i].name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        [_lines[i].categoryName, _lines[i].unit]
                                            .where((e) => e.isNotEmpty)
                                            .join(' • '),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(
                                  width: 86,
                                  child: TextField(
                                    controller: _lines[i].qtyController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Qty',
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 100,
                                  child: TextField(
                                    controller: _lines[i].priceController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Price',
                                      isDense: true,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 86,
                                  child: Text(
                                    Formatters.money(_lineTotal(_lines[i])),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Remove line',
                                  onPressed: _lines.length == 1
                                      ? null
                                      : () => setState(() {
                                          _lines.removeAt(i).dispose();
                                        }),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey('sale_edit_add_$selectedAdd'),
                              initialValue: selectedAdd,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Add a price tag line',
                                isDense: true,
                              ),
                              items: addItems,
                              onChanged: (v) =>
                                  setState(() => _addProductId = v),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: selectedAdd == null
                                ? null
                                : () {
                                    final p = products.firstWhere(
                                      (e) => e.id == selectedAdd,
                                    );
                                    setState(() {
                                      _lines.add(
                                        _LineDraft(
                                          productId: p.id,
                                          name: p.name,
                                          unit: p.unit,
                                          categoryName: p.categoryName ?? '',
                                          qty: '1',
                                          price: _priceText(p.price),
                                        ),
                                      );
                                      _addProductId = null;
                                    });
                                  },
                            icon: const Icon(Icons.add),
                            label: const Text('Add line'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _discount,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Discount (ETB)',
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _date,
                                firstDate: DateTime(2020),
                                lastDate: DateTime.now().add(
                                  const Duration(days: 366),
                                ),
                              );
                              if (picked != null && mounted) {
                                setState(() => _date = picked);
                              }
                            },
                            icon: const Icon(Icons.event, size: 18),
                            label: Text('Date: ${Formatters.dateOnly(_date)}'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<PaymentMethod>(
                        segments: [
                          for (final m in PaymentMethod.values)
                            ButtonSegment(value: m, label: Text(m.label)),
                        ],
                        selected: {_method},
                        onSelectionChanged: (s) =>
                            setState(() => _method = s.first),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (_method.isCash) ...[
                            Expanded(
                              child: TextField(
                                controller: _cashReceived,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Cash received (ETB)',
                                  isDense: true,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: TextField(
                              controller: _reference,
                              enabled: !_method.isCash,
                              maxLength: 80,
                              decoration: const InputDecoration(
                                labelText: 'Payment reference (for transfer)',
                                isDense: true,
                                counterText: '',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: AppColors.danger),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    'Subtotal ${Formatters.money(_subtotal)}  •  '
                    'Total ${Formatters.money(_total)}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('sale_edit_save'),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving...' : 'Save changes'),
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
