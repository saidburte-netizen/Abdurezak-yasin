import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/uuid.dart';
import '../../../core/validation/validators.dart';
import '../../categories/data/category_repository.dart';
import '../../categories/domain/category.dart';
import '../../history/data/history_repository.dart';
import '../../history/domain/history_entry.dart';
import '../../products/data/product_repository.dart';
import '../../products/domain/product.dart';
import '../../sales/domain/money.dart';
import '../data/outdoor_repository.dart';
import '../domain/outdoor.dart';

String _priceText(num price) =>
    price == price.roundToDouble() ? price.toInt().toString() : '$price';

Future<bool> _pickDate(
  BuildContext context,
  DateTime current,
  void Function(DateTime) onPicked,
) async {
  final picked = await showDatePicker(
    context: context,
    initialDate: current,
    firstDate: DateTime(2020),
    lastDate: DateTime.now().add(const Duration(days: 366)),
  );
  if (picked != null) onPicked(picked);
  return picked != null;
}

/// Add or edit an outdoor shop. Returns a message on save, null on cancel.
Future<String?> showOutdoorShopDialog(
  BuildContext context,
  WidgetRef ref, {
  OutdoorShopSummary? shop,
}) async {
  final result = await showDialog<_ShopFormResult>(
    context: context,
    builder: (_) => _OutdoorShopDialog(shop: shop),
  );
  if (result == null || !context.mounted) return null;
  final repo = ref.read(outdoorRepositoryProvider);
  final history = ref.read(historyRepositoryProvider);
  try {
    var queued = false;
    if (shop == null) {
      queued = await repo.saveShop({
        'id': generateUuid(),
        'name': result.name,
        'owner_contact': result.ownerContact,
        'phone': result.phone,
        'address': result.address,
        'opening_balance': result.openingBalance,
        'notes': result.notes,
      });
    } else {
      await history.saveRecord(HistoryEntity.outdoorShop, {
        'id': shop.id,
        'name': result.name,
        'owner_contact': result.ownerContact,
        'phone': result.phone,
        'address': result.address,
        'opening_balance': result.openingBalance,
        'notes': result.notes,
      });
    }
    if (!context.mounted) return null;
    if (queued) {
      return 'Saved on this device. It will sync when internet returns.';
    }
    return shop == null ? 'Outdoor shop added.' : 'Outdoor shop updated.';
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
}

class _ShopFormResult {
  const _ShopFormResult({
    required this.name,
    required this.ownerContact,
    required this.phone,
    required this.address,
    required this.openingBalance,
    required this.notes,
  });

  final String name;
  final String ownerContact;
  final String phone;
  final String? address;
  final String? openingBalance;
  final String? notes;
}

class _OutdoorShopDialog extends StatefulWidget {
  const _OutdoorShopDialog({this.shop});

  final OutdoorShopSummary? shop;

  @override
  State<_OutdoorShopDialog> createState() => _OutdoorShopDialogState();
}

class _OutdoorShopDialogState extends State<_OutdoorShopDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _owner;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _opening;
  late final TextEditingController _notes;

  @override
  void initState() {
    super.initState();
    final s = widget.shop;
    _name = TextEditingController(text: s?.name ?? '');
    _owner = TextEditingController(text: s?.ownerContact ?? '');
    _phone = TextEditingController(text: s?.phone ?? '');
    _address = TextEditingController(text: s?.address ?? '');
    _opening = TextEditingController(
      text: s == null ? '0' : _priceText(s.openingBalance),
    );
    _notes = TextEditingController(text: s?.notes ?? '');
  }

  @override
  void dispose() {
    for (final c in [_name, _owner, _phone, _address, _opening, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _ShopFormResult(
        name: _name.text.trim(),
        ownerContact: _owner.text.trim(),
        phone: _phone.text.trim(),
        address: _address.text.trim().isEmpty ? null : _address.text.trim(),
        openingBalance: _opening.text.trim().isEmpty
            ? '0'
            : Validators.normalizeMoney(_opening.text),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.shop != null;
    return AlertDialog(
      title: Text(editing ? 'Edit outdoor shop' : 'Add outdoor shop'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const Key('outdoor_shop_name'),
                  controller: _name,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Shop name'),
                  validator: (v) => Validators.requiredText(v, 'the shop name'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _owner,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Owner or contact',
                  ),
                  validator: (v) =>
                      Validators.optionalText(v, 'The contact', max: 120),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Phone'),
                  validator: Validators.phone,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _address,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Address'),
                  validator: (v) =>
                      Validators.optionalText(v, 'The address', max: 300),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('outdoor_shop_opening'),
                  controller: _opening,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Opening balance (ETB)',
                    helperText:
                        'What this shop already owes you before this system.',
                  ),
                  validator: (v) => Validators.money(v, allowZero: true),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notes,
                  maxLines: 2,
                  maxLength: 300,
                  decoration: const InputDecoration(labelText: 'Notes'),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('outdoor_shop_save'),
          onPressed: _submit,
          child: Text(editing ? 'Save changes' : 'Add outdoor shop'),
        ),
      ],
    );
  }
}

/// Add or edit an outdoor delivery. Returns a message on save, null on cancel.
Future<String?> showOutdoorDeliveryDialog(
  BuildContext context,
  WidgetRef ref, {
  String? initialShopId,
  OutdoorDelivery? delivery,
}) async {
  final shops = ref.read(outdoorOverviewProvider).value ?? const [];
  if (shops.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Add an outdoor shop first.')));
    return null;
  }
  final result = await showDialog<_DeliveryFormResult>(
    context: context,
    builder: (_) => _OutdoorDeliveryDialog(
      shops: shops,
      initialShopId: initialShopId ?? delivery?.shopId,
      delivery: delivery,
    ),
  );
  if (result == null || !context.mounted) return null;
  final repo = ref.read(outdoorRepositoryProvider);
  final history = ref.read(historyRepositoryProvider);
  try {
    var queued = false;
    if (delivery == null) {
      queued = await repo.saveDelivery({
        'id': generateUuid(),
        'shop_id': result.shopId,
        'business_date': outdoorIsoDate(result.date),
        'note': result.note,
        'place': result.place,
        'items': result.items,
      });
    } else {
      await history.saveRecord(HistoryEntity.outdoorDelivery, {
        'id': delivery.id,
        'business_date': outdoorIsoDate(result.date),
        'note': result.note,
        'place': result.place,
        'items': result.items,
      });
    }
    if (!context.mounted) return null;
    if (queued) {
      return 'Delivery saved on this device. It will sync when internet returns.';
    }
    return delivery == null ? 'Delivery saved.' : 'Delivery updated.';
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
}

class _DeliveryFormResult {
  const _DeliveryFormResult({
    required this.shopId,
    required this.date,
    required this.note,
    required this.place,
    required this.items,
  });

  final String shopId;
  final DateTime date;
  final String? note;
  final String? place;
  final List<Map<String, dynamic>> items;
}

class _LineDraft {
  _LineDraft({String qty = '1', String price = ''})
    : qtyController = TextEditingController(text: qty),
      priceController = TextEditingController(text: price);

  String? categoryId;
  Product? tag;
  final TextEditingController qtyController;
  final TextEditingController priceController;

  void dispose() {
    qtyController.dispose();
    priceController.dispose();
  }
}

class _OutdoorDeliveryDialog extends ConsumerStatefulWidget {
  const _OutdoorDeliveryDialog({
    required this.shops,
    this.initialShopId,
    this.delivery,
  });

  final List<OutdoorShopSummary> shops;
  final String? initialShopId;
  final OutdoorDelivery? delivery;

  @override
  ConsumerState<_OutdoorDeliveryDialog> createState() =>
      _OutdoorDeliveryDialogState();
}

class _OutdoorDeliveryDialogState
    extends ConsumerState<_OutdoorDeliveryDialog> {
  final List<_LineDraft> _lines = [];
  final TextEditingController _note = TextEditingController();
  final TextEditingController _place = TextEditingController();
  late String _shopId;
  late DateTime _date;
  String? _error;

  @override
  void initState() {
    super.initState();
    final delivery = widget.delivery;
    _shopId = delivery?.shopId ?? widget.initialShopId ?? widget.shops.first.id;
    _date = delivery?.businessDate ?? DateTime.now();
    _date = DateTime(_date.year, _date.month, _date.day);
    _note.text = delivery?.note ?? '';
    _place.text = delivery?.place ?? '';
    if (delivery != null && delivery.items.isNotEmpty) {
      for (final item in delivery.items) {
        _lines.add(
          _LineDraft(
              qty: Formatters.quantity(item.quantity),
              price: _priceText(item.unitPrice),
            )
            ..tag = Product(
              id: item.productId ?? '',
              categoryId: '',
              categoryName: item.categoryName,
              name: item.priceTag,
              price: item.unitPrice.toDouble(),
              unit: item.unit,
              imageUrl: null,
              lowStockLevel: 0,
              isActive: true,
            ),
        );
      }
    } else {
      _lines.add(_LineDraft());
    }
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    _note.dispose();
    _place.dispose();
    super.dispose();
  }

  num _lineTotal(_LineDraft line) {
    final milli = Qty.tryParseMilli(line.qtyController.text.trim());
    final price = num.tryParse(line.priceController.text.trim()) ?? 0;
    if (milli == null) return 0;
    return (milli / 1000) * price;
  }

  num get _total => _lines.fold(0, (sum, l) => sum + _lineTotal(l));

  void _save() {
    final items = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final tag = line.tag;
      if (tag == null || tag.name.trim().isEmpty) {
        setState(() => _error = 'Choose a price tag for every line.');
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
        'category_name': tag.categoryName ?? '',
        'product_id': tag.id.isEmpty ? null : tag.id,
        'price_tag': tag.name.trim(),
        'unit': tag.unit,
        'quantity': Qty.milliToText(milli),
        'unit_price': price.toStringAsFixed(2),
      });
    }
    if (items.isEmpty) {
      setState(() => _error = 'Add at least one delivery line.');
      return;
    }
    Navigator.of(context).pop(
      _DeliveryFormResult(
        shopId: _shopId,
        date: _date,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        place: _place.text.trim().isEmpty ? null : _place.text.trim(),
        items: items,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final activeCategories = categories.where((c) => c.isActive).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final tags = (ref.watch(productsProvider).value ?? const <Product>[])
        .where((p) => p.isActive)
        .toList();
    final editing = widget.delivery != null;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                editing ? 'Edit delivery' : 'Add delivery',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                'Outdoor deliveries never change branch stock. The price '
                'fills from the price tag and can be changed.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const Key('outdoor_delivery_shop'),
                              initialValue: _shopId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Outdoor shop',
                                isDense: true,
                              ),
                              items: [
                                for (final s in widget.shops)
                                  DropdownMenuItem(
                                    value: s.id,
                                    child: Text(
                                      s.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: editing
                                  ? null
                                  : (v) =>
                                        setState(() => _shopId = v ?? _shopId),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            key: const Key('outdoor_delivery_date'),
                            onPressed: () => _pickDate(
                              context,
                              _date,
                              (d) => setState(() => _date = d),
                            ),
                            icon: const Icon(Icons.event, size: 18),
                            label: Text('Date: ${Formatters.dateOnly(_date)}'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (var i = 0; i < _lines.length; i++) ...[
                        _buildLine(i, _lines[i], activeCategories, tags),
                        const SizedBox(height: 8),
                      ],
                      OutlinedButton.icon(
                        key: const Key('outdoor_delivery_add_line'),
                        onPressed: () =>
                            setState(() => _lines.add(_LineDraft())),
                        icon: const Icon(Icons.add),
                        label: const Text('Add line'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('outdoor_delivery_place'),
                        controller: _place,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Place (where it was delivered, optional)',
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _note,
                        maxLength: 300,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                          isDense: true,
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
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    'Total: ${Formatters.money(_total)}',
                    key: const Key('outdoor_delivery_total'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('outdoor_delivery_save'),
                    onPressed: _save,
                    child: const Text('Save delivery'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLine(
    int index,
    _LineDraft line,
    List<Category> categories,
    List<Product> tags,
  ) {
    final knownCategory = categories.any((c) => c.id == line.categoryId)
        ? line.categoryId
        : null;
    final available = knownCategory == null
        ? tags
        : tags.where((t) => t.categoryId == knownCategory).toList();
    final tag = line.tag;
    final selectedTag = tag == null
        ? null
        : available.any((t) => t.id == tag.id)
        ? tag.id
        : (tag.id.isEmpty ? '__old_${tag.name}' : null);
    final tagItems = <DropdownMenuItem<String>>[
      if (selectedTag != null && selectedTag.startsWith('__old_'))
        DropdownMenuItem(
          value: selectedTag,
          child: Text('${tag!.categoryName ?? ''} ${tag.name}'.trim()),
        ),
      for (final t in available)
        DropdownMenuItem(
          value: t.id,
          child: Text(t.name, overflow: TextOverflow.ellipsis),
        ),
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('line_cat_$index$knownCategory'),
                    initialValue: knownCategory,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      isDense: true,
                    ),
                    items: [
                      for (final c in categories)
                        DropdownMenuItem(
                          value: c.id,
                          child: Text(c.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => setState(() {
                      line.categoryId = v;
                      final t = line.tag;
                      if (t != null && t.categoryId != v) {
                        line.tag = null;
                      }
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey(
                      'line_tag_${index}_${knownCategory}_${tag?.id}',
                    ),
                    initialValue: selectedTag,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Price tag',
                      isDense: true,
                    ),
                    items: tagItems,
                    onChanged: (v) => setState(() {
                      if (v == null) return;
                      if (v.startsWith('__old_')) return;
                      final picked = available.firstWhere((t) => t.id == v);
                      line.tag = picked;
                      line.priceController.text = _priceText(picked.price);
                    }),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove line',
                  onPressed: _lines.length == 1
                      ? null
                      : () => setState(() {
                          final removed = _lines.removeAt(index);
                          removed.dispose();
                        }),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('line_qty_$index'),
                    controller: line.qtyController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Quantity',
                      suffixText: tag?.unit,
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: Key('line_price_$index'),
                    controller: line.priceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Unit price (ETB)',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: Text(
                    Formatters.money(_lineTotal(line)),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Add or edit an outdoor payment. Returns a message on save, null on cancel.
Future<String?> showOutdoorPaymentDialog(
  BuildContext context,
  WidgetRef ref, {
  String? initialShopId,
  OutdoorPayment? payment,
}) async {
  final shops = ref.read(outdoorOverviewProvider).value ?? const [];
  if (shops.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Add an outdoor shop first.')));
    return null;
  }
  final result = await showDialog<_PaymentFormResult>(
    context: context,
    builder: (_) => _OutdoorPaymentDialog(
      shops: shops,
      initialShopId: initialShopId ?? payment?.shopId,
      payment: payment,
    ),
  );
  if (result == null || !context.mounted) return null;
  final repo = ref.read(outdoorRepositoryProvider);
  final history = ref.read(historyRepositoryProvider);
  try {
    var queued = false;
    if (payment == null) {
      queued = await repo.savePayment({
        'id': generateUuid(),
        'shop_id': result.shopId,
        'business_date': outdoorIsoDate(result.date),
        'amount': result.amount,
        'method': result.method.dbValue,
        'reference': result.reference,
      });
    } else {
      await history.saveRecord(HistoryEntity.outdoorPayment, {
        'id': payment.id,
        'business_date': outdoorIsoDate(result.date),
        'amount': result.amount,
        'method': result.method.dbValue,
        'reference': result.reference,
      });
    }
    if (!context.mounted) return null;
    if (queued) {
      return 'Payment saved on this device. It will sync when internet returns.';
    }
    return payment == null ? 'Payment saved.' : 'Payment updated.';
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
}

class _PaymentFormResult {
  const _PaymentFormResult({
    required this.shopId,
    required this.date,
    required this.amount,
    required this.method,
    required this.reference,
  });

  final String shopId;
  final DateTime date;
  final String amount;
  final OutdoorMethod method;
  final String? reference;
}

class _OutdoorPaymentDialog extends StatefulWidget {
  const _OutdoorPaymentDialog({
    required this.shops,
    this.initialShopId,
    this.payment,
  });

  final List<OutdoorShopSummary> shops;
  final String? initialShopId;
  final OutdoorPayment? payment;

  @override
  State<_OutdoorPaymentDialog> createState() => _OutdoorPaymentDialogState();
}

class _OutdoorPaymentDialogState extends State<_OutdoorPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  late String _shopId;
  late DateTime _date;
  OutdoorMethod _method = OutdoorMethod.cash;

  @override
  void initState() {
    super.initState();
    final payment = widget.payment;
    _shopId = payment?.shopId ?? widget.initialShopId ?? widget.shops.first.id;
    _date = payment?.businessDate ?? DateTime.now();
    _date = DateTime(_date.year, _date.month, _date.day);
    _amount.text = payment == null ? '' : _priceText(payment.amount);
    _reference.text = payment?.reference ?? '';
    _method = payment?.method ?? OutdoorMethod.cash;
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _PaymentFormResult(
        shopId: _shopId,
        date: _date,
        amount: Validators.normalizeMoney(_amount.text),
        method: _method,
        reference: _reference.text.trim().isEmpty
            ? null
            : _reference.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.payment != null;
    return AlertDialog(
      title: Text(editing ? 'Edit payment' : 'Add payment'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  key: const Key('outdoor_payment_shop'),
                  initialValue: _shopId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Outdoor shop',
                    isDense: true,
                  ),
                  items: [
                    for (final s in widget.shops)
                      DropdownMenuItem(
                        value: s.id,
                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: editing
                      ? null
                      : (v) => setState(() => _shopId = v ?? _shopId),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('outdoor_payment_date'),
                  onPressed: () => _pickDate(
                    context,
                    _date,
                    (d) => setState(() => _date = d),
                  ),
                  icon: const Icon(Icons.event, size: 18),
                  label: Text('Date: ${Formatters.dateOnly(_date)}'),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('outdoor_payment_amount'),
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Amount (ETB)'),
                  validator: (v) => Validators.money(v, allowZero: false),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Paid by',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                SegmentedButton<OutdoorMethod>(
                  segments: [
                    for (final m in OutdoorMethod.values)
                      ButtonSegment(value: m, label: Text(m.label)),
                  ],
                  selected: {_method},
                  onSelectionChanged: (s) => setState(() => _method = s.first),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('outdoor_payment_reference'),
                  controller: _reference,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Reference or note (optional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('outdoor_payment_save'),
          onPressed: _submit,
          child: const Text('Save payment'),
        ),
      ],
    );
  }
}

/// Edit the total paid amount of one outdoor shop. Returns a message on save,
/// null on cancel.
Future<String?> showOutdoorEditPaidDialog(
  BuildContext context,
  WidgetRef ref, {
  required OutdoorShopSummary shop,
}) async {
  final result = await showDialog<_PaidFormResult>(
    context: context,
    builder: (_) => _OutdoorPaidDialog(shop: shop),
  );
  if (result == null || !context.mounted) return null;
  try {
    await ref
        .read(outdoorRepositoryProvider)
        .setPaid(
          shopId: shop.id,
          amount: result.amount,
          method: result.method.dbValue,
          businessDate: outdoorIsoDate(result.date),
          reference: result.reference,
        );
    if (!context.mounted) return null;
    return 'Paid amount updated.';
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
}

class _PaidFormResult {
  const _PaidFormResult({
    required this.date,
    required this.amount,
    required this.method,
    required this.reference,
  });

  final DateTime date;
  final String amount;
  final OutdoorMethod method;
  final String? reference;
}

class _OutdoorPaidDialog extends StatefulWidget {
  const _OutdoorPaidDialog({required this.shop});

  final OutdoorShopSummary shop;

  @override
  State<_OutdoorPaidDialog> createState() => _OutdoorPaidDialogState();
}

class _OutdoorPaidDialogState extends State<_OutdoorPaidDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  final _reference = TextEditingController();
  late DateTime _date;
  OutdoorMethod _method = OutdoorMethod.cash;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: _priceText(widget.shop.paid));
    final now = DateTime.now();
    _date = DateTime(now.year, now.month, now.day);
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  num get _newPaid => Validators.parseNumeric(_amount.text.trim());

  num get _balanceAfter {
    final shop = widget.shop;
    return shop.openingBalance + shop.delivered - _newPaid;
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _PaidFormResult(
        date: _date,
        amount: Validators.normalizeMoney(_amount.text),
        method: _method,
        reference: _reference.text.trim().isEmpty
            ? null
            : _reference.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.shop;
    final balance = _balanceAfter;
    return AlertDialog(
      title: const Text('Edit paid amount'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  shop.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  'Current paid: ${Formatters.money(shop.paid)}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('outdoor_paid_amount'),
                  controller: _amount,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Total paid (ETB)',
                    helperText:
                        'Write the full amount this shop has paid. The app '
                        'adds or corrects payments to match it.',
                  ),
                  validator: (v) => Validators.money(v, allowZero: true),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Text(
                  balance > 0
                      ? 'Balance owed after change: '
                            '${Formatters.money(balance)}'
                      : balance < 0
                      ? 'Advance after change: '
                            '${Formatters.money(-balance)}'
                      : 'Balance after change: 0.00',
                  key: const Key('outdoor_paid_preview'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('outdoor_paid_date'),
                  onPressed: () => _pickDate(
                    context,
                    _date,
                    (d) => setState(() => _date = d),
                  ),
                  icon: const Icon(Icons.event, size: 18),
                  label: Text('Date: ${Formatters.dateOnly(_date)}'),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Paid by',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                SegmentedButton<OutdoorMethod>(
                  key: const Key('outdoor_paid_method'),
                  segments: [
                    for (final m in OutdoorMethod.values)
                      ButtonSegment(value: m, label: Text(m.label)),
                  ],
                  selected: {_method},
                  onSelectionChanged: (s) => setState(() => _method = s.first),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('outdoor_paid_reference'),
                  controller: _reference,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Reference or note (optional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('outdoor_paid_save'),
          onPressed: _submit,
          child: const Text('Save paid amount'),
        ),
      ],
    );
  }
}
