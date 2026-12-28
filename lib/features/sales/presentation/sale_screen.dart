import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/connectivity/connectivity_providers.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/uuid.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/domain/category.dart';
import '../../printing/data/printer_settings_repository.dart';
import '../../printing/data/printing_service.dart';
import '../../printing/domain/receipt_data.dart';
import '../../printing/presentation/receipt_dialog.dart';
import '../../products/domain/product.dart';
import '../data/offline_sales_store.dart';
import '../data/sale_catalog_repository.dart';
import '../data/sales_repository.dart';
import '../data/sync_controller.dart';
import '../domain/cart.dart';
import '../domain/money.dart';
import '../domain/pending_sale.dart';
import '../domain/sale.dart';

/// Cashier sale screen: category tabs, search, product grid with remaining
/// stock, cart, payment, confirm and print. Works offline.
class SaleScreen extends ConsumerStatefulWidget {
  const SaleScreen({super.key});

  @override
  ConsumerState<SaleScreen> createState() => _SaleScreenState();
}

class _SaleScreenState extends ConsumerState<SaleScreen> {
  final TextEditingController _search = TextEditingController();
  final TextEditingController _discount = TextEditingController();
  final TextEditingController _cash = TextEditingController();
  final TextEditingController _reference = TextEditingController();
  final ValueNotifier<int> _rev = ValueNotifier<int>(0);

  String _query = '';
  String? _categoryId;
  PaymentMethod _method = PaymentMethod.cash;
  final List<CartLine> _lines = [];
  List<PendingSaleRow> _pendingRows = const [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    ref.read(syncControllerProvider.notifier).start();
    unawaited(_loadPending());
  }

  @override
  void dispose() {
    _search.dispose();
    _discount.dispose();
    _cash.dispose();
    _reference.dispose();
    _rev.dispose();
    super.dispose();
  }

  /// setState plus a tick for the cart bottom sheet.
  void _set(VoidCallback fn) {
    setState(fn);
    _rev.value++;
  }

  Future<void> _loadPending() async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return;
    final rows = await ref
        .read(offlineSalesStoreProvider)
        .listForCashier(profile.id);
    if (!mounted) return;
    setState(() => _pendingRows = rows);
  }

  int _baseRemainingMilli(SaleCatalog catalog, String productId) {
    final stockMilli = ((catalog.stock[productId] ?? 0) * 1000).round();
    var reserved = 0;
    for (final row in _pendingRows) {
      if (row.hasConflict) continue;
      for (final item in row.sale.items) {
        if (item.productId == productId) {
          reserved += (item.quantity * 1000).round();
        }
      }
    }
    return stockMilli - reserved;
  }

  int _inCartMilli(String productId) {
    return _lines
        .where((l) => l.productId == productId)
        .fold<int>(0, (sum, l) => sum + l.qtyMilli);
  }

  List<Product> _filtered(SaleCatalog catalog) {
    final query = _query.trim().toLowerCase();
    return catalog.products.where((p) {
      if (_categoryId != null && p.categoryId != _categoryId) return false;
      if (query.isNotEmpty && !p.name.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();
  }

  void _addProduct(SaleCatalog catalog, Product product) {
    final available = _baseRemainingMilli(catalog, product.id);
    final inCart = _inCartMilli(product.id);
    final unitMilli = 1000;
    if (available <= 0) {
      showAppSnackBar(
        context,
        'No stock left for ${product.name} at this shop.',
        error: true,
      );
      return;
    }
    if (inCart + unitMilli > available) {
      showAppSnackBar(
        context,
        'Not enough stock for ${product.name}. '
        '${Qty.milliToText(available - inCart)} ${product.unit} left.',
        error: true,
      );
      return;
    }
    _set(() {
      final index = _lines.indexWhere((l) => l.productId == product.id);
      if (index >= 0) {
        _lines[index] = _lines[index].copyWith(
          qtyMilli: _lines[index].qtyMilli + unitMilli,
        );
      } else {
        _lines.add(
          CartLine(
            productId: product.id,
            name: product.name,
            categoryName: product.categoryName,
            unit: product.unit,
            priceCents: (product.price * 100).round(),
            qtyMilli: unitMilli,
          ),
        );
      }
    });
  }

  void _changeQty(SaleCatalog catalog, CartLine line, int deltaMilli) {
    final next = line.qtyMilli + deltaMilli;
    if (next <= 0) {
      _set(() => _lines.removeWhere((l) => l.productId == line.productId));
      return;
    }
    final available = _baseRemainingMilli(catalog, line.productId);
    if (next > available) {
      showAppSnackBar(
        context,
        'Not enough stock for ${line.name}. '
        '${Qty.milliToText(available)} ${line.unit} left.',
        error: true,
      );
      return;
    }
    _set(() {
      final index = _lines.indexWhere((l) => l.productId == line.productId);
      if (index >= 0) {
        _lines[index] = _lines[index].copyWith(qtyMilli: next);
      }
    });
  }

  Future<void> _editQty(SaleCatalog catalog, CartLine line) async {
    final controller = TextEditingController(
      text: Qty.milliToText(line.qtyMilli),
    );
    String? errorText;
    final available = _baseRemainingMilli(catalog, line.productId);
    final result = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(line.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Quantity (${line.unit})',
                  helperText: 'Available: ${Qty.milliToText(available)}',
                  errorText: errorText,
                ),
                onSubmitted: (_) {},
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final milli = Qty.tryParseMilli(controller.text);
                if (milli == null || milli <= 0) {
                  setDialogState(
                    () => errorText = 'Enter a quantity more than zero.',
                  );
                  return;
                }
                if (milli > available) {
                  setDialogState(
                    () => errorText =
                        'Not enough stock. ${Qty.milliToText(available)} left.',
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(milli);
              },
              child: const Text('Set quantity'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null) return;
    _set(() {
      final index = _lines.indexWhere((l) => l.productId == line.productId);
      if (index >= 0) {
        _lines[index] = _lines[index].copyWith(qtyMilli: result);
      }
    });
  }

  void _clearCart() {
    _lines.clear();
    _discount.clear();
    _cash.clear();
    _reference.clear();
    _method = PaymentMethod.cash;
  }

  void _cashAdd(int cents) {
    final current = Money.tryParseCents(_cash.text) ?? 0;
    _set(() => _cash.text = Money.centsToText(current + cents));
  }

  Future<void> _confirm(
    SaleCatalog catalog,
    AppProfile profile, {
    bool fromSheet = false,
  }) async {
    if (_saving || _lines.isEmpty) return;

    final totals = CartTotals.calculate(
      lines: _lines,
      discountCents: Money.tryParseCents(_discount.text) ?? 0,
      settings: catalog.settings,
    );
    final currency = catalog.settings.currency;

    int discountCents = 0;
    if (_discount.text.trim().isNotEmpty) {
      final parsed = Money.tryParseCents(_discount.text);
      if (parsed == null) {
        showAppSnackBar(
          context,
          'Enter a valid discount, for example 10 or 2.50.',
          error: true,
        );
        return;
      }
      if (parsed > 0 && !profile.canDiscount) {
        showAppSnackBar(
          context,
          'You do not have permission to give a discount.',
          error: true,
        );
        return;
      }
      if (parsed > totals.subtotalCents) {
        showAppSnackBar(
          context,
          'The discount cannot be more than the subtotal.',
          error: true,
        );
        return;
      }
      discountCents = parsed;
    }

    var cashCents = 0;
    var reference = '';
    if (_method.isCash) {
      if (_cash.text.trim().isEmpty) {
        showAppSnackBar(
          context,
          'Enter the cash received, or tap Exact.',
          error: true,
        );
        return;
      }
      final parsed = Money.tryParseCents(_cash.text);
      if (parsed == null) {
        showAppSnackBar(
          context,
          'Enter a valid cash amount, for example 100.',
          error: true,
        );
        return;
      }
      if (parsed < totals.totalCents) {
        showAppSnackBar(
          context,
          'Cash received is less than the total.',
          error: true,
        );
        return;
      }
      cashCents = parsed;
    } else {
      reference = _reference.text.trim();
      if (reference.isEmpty) {
        showAppSnackBar(
          context,
          'Enter the payment reference number.',
          error: true,
        );
        return;
      }
      if (reference.length > 80) {
        showAppSnackBar(
          context,
          'The reference number must be 80 characters or less.',
          error: true,
        );
        return;
      }
    }

    if (fromSheet && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }

    final saleId = generateUuid();
    final now = DateTime.now().toUtc();
    final change = CartTotals.changeCents(
      totalCents: totals.totalCents,
      cashReceivedCents: cashCents,
      method: _method,
    );
    final draft = PendingSale(
      saleId: saleId,
      tempNumber: 'PENDING-${saleId.substring(0, 4).toUpperCase()}',
      shopId: profile.shopId ?? catalog.shopId,
      shopName: catalog.shop.name,
      cashierId: profile.id,
      cashierName: profile.fullName,
      items: [
        for (final line in _lines)
          SaleItem(
            productId: line.productId,
            productName: line.name,
            categoryName: line.categoryName ?? '',
            unit: line.unit,
            quantity: line.qtyMilli / 1000,
            unitPrice: line.priceCents / 100,
            lineTotal: line.lineTotalCents / 100,
          ),
      ],
      subtotalCents: totals.subtotalCents,
      discountCents: discountCents,
      taxCents: totals.taxCents,
      totalCents: totals.subtotalCents - discountCents + totals.taxCents,
      method: _method,
      reference: _method.isCash ? null : reference,
      cashReceivedCents: _method.isCash ? cashCents : 0,
      changeCents: change,
      soldAt: now,
    );

    setState(() => _saving = true);
    final online = ref.read(isOnlineProvider).value ?? true;
    SaleWithItems? saved;
    var offlineSaved = false;

    if (online) {
      try {
        saved = await ref
            .read(salesRepositoryProvider)
            .createSale(draft.toRpcPayload());
      } catch (error) {
        final failure = mapError(error);
        if (failure.isNetwork) {
          offlineSaved = true;
        } else {
          if (mounted) {
            setState(() => _saving = false);
            showAppSnackBar(context, failure.message, error: true);
          }
          return;
        }
      }
    } else {
      offlineSaved = true;
    }

    if (offlineSaved) {
      await ref.read(offlineSalesStoreProvider).enqueue(draft);
      unawaited(ref.read(syncControllerProvider.notifier).syncNow());
    }

    if (!mounted) return;
    _set(() {
      _clearCart();
      _saving = false;
    });
    unawaited(_loadPending());
    if (saved != null) {
      ref.invalidate(saleCatalogProvider);
      ref.invalidate(ownSalesProvider);
    }

    final receipt = saved != null
        ? ReceiptData.fromSale(
            sale: saved,
            settings: catalog.settings,
            shop: catalog.shop,
            cashierName: profile.fullName,
          )
        : ReceiptData.fromPending(
            sale: draft,
            settings: catalog.settings,
            shop: catalog.shop,
          );

    // One action: save and print. A print problem never loses the sale.
    String? printError;
    try {
      final settings = await ref.read(printerSettingsProvider.future);
      if (!mounted) return;
      await ref
          .read(printingServiceProvider)
          .printReceipt(context: context, data: receipt, settings: settings);
    } on PrintFailure catch (failure) {
      if (failure.message != 'Printing was cancelled.') {
        printError = failure.message;
      }
    } catch (_) {
      printError = 'Could not print. Check the printer and try again.';
    }
    if (!mounted) return;

    final String message;
    if (printError != null) {
      final savedPart = offlineSaved
          ? 'Saved on this device as ${draft.tempNumber}.'
          : 'Receipt ${receipt.receiptNumber} saved.';
      message = '$savedPart Printing failed: $printError Try again below.';
    } else if (offlineSaved) {
      message =
          'Saved on this device as ${draft.tempNumber}. It will sync '
          'automatically when internet returns.';
    } else {
      message =
          'Receipt ${receipt.receiptNumber} saved and sent to the printer. '
          'Stock is updated.';
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiptDialog(
        title: offlineSaved ? 'Saved offline' : 'Sale complete',
        message: message,
        messageError: printError != null,
        data: receipt,
        secondaryLabel: 'New sale',
      ),
    );
    if (mounted) unawaited(_loadPending());
    // Currency label is used in the cart area; keep analyzer happy.
    assert(currency.isNotEmpty);
  }

  void _openCartSheet(SaleCatalog catalog, AppProfile profile) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.92,
        child: ValueListenableBuilder<int>(
          valueListenable: _rev,
          builder: (_, _, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: _buildCart(catalog, profile, inSheet: true),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final catalogAsync = ref.watch(saleCatalogProvider);
    final online = ref.watch(isOnlineProvider).value ?? true;
    final syncState = ref.watch(syncControllerProvider);

    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      if (prev?.pendingCount != next.pendingCount ||
          prev?.conflictCount != next.conflictCount) {
        Future.microtask(_loadPending);
      }
    });

    return CashierShell(
      currentPath: '/cashier',
      child: profile == null
          ? const LoadingView()
          : profile.shopId == null
          ? const EmptyView(
              icon: Icons.storefront_outlined,
              title: 'No shop assigned',
              message:
                  'Your account is not linked to a shop. Ask your admin to '
                  'assign your shop, then sign in again.',
            )
          : AsyncValueView<SaleCatalog>(
              value: catalogAsync,
              onRetry: () => ref.invalidate(saleCatalogProvider),
              builder: (context, catalog) {
                if (catalog.shopId.isEmpty) {
                  return const EmptyView(
                    icon: Icons.storefront_outlined,
                    title: 'No shop assigned',
                    message: 'Ask your admin to assign your shop.',
                  );
                }
                return LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 980;
                    final offline = !online || catalog.fromCache;
                    final productsArea = _buildProducts(
                      context,
                      catalog,
                      profile,
                      offline,
                      syncState,
                    );
                    if (wide) {
                      return Padding(
                        padding: const EdgeInsets.all(20),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: productsArea),
                            const SizedBox(width: 16),
                            SizedBox(
                              width: 400,
                              child: _buildCart(catalog, profile),
                            ),
                          ],
                        ),
                      );
                    }
                    return Column(
                      children: [
                        Expanded(child: productsArea),
                        _buildMobileBar(catalog, profile),
                      ],
                    );
                  },
                );
              },
            ),
    );
  }

  Widget _buildProducts(
    BuildContext context,
    SaleCatalog catalog,
    AppProfile profile,
    bool offline,
    SyncState syncState,
  ) {
    final filtered = _filtered(catalog);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline || syncState.hasPending || syncState.conflictCount > 0)
          _SyncBanner(
            offline: offline,
            sync: syncState,
            onSync: () => ref.read(syncControllerProvider.notifier).syncNow(),
            onOpenReceipts: () {
              // Conflicts are shown on the Receipts page.
              showAppSnackBar(
                context,
                '${syncState.conflictCount} sale(s) need admin review. '
                'Open Receipts to see them.',
              );
            },
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  labelText: 'Search products',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const Text('All'),
                        selected: _categoryId == null,
                        onSelected: (_) => setState(() => _categoryId = null),
                      ),
                    ),
                    for (final Category c in catalog.categories)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(c.name),
                          selected: _categoryId == c.id,
                          onSelected: (_) => setState(() => _categoryId = c.id),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: catalog.products.isEmpty
              ? EmptyView(
                  icon: Icons.inventory_2_outlined,
                  title: 'No products for sale',
                  message:
                      'Ask your admin to add products and stock for your shop.',
                  action: OutlinedButton.icon(
                    onPressed: () => ref.invalidate(saleCatalogProvider),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh'),
                  ),
                )
              : filtered.isEmpty
              ? const EmptyView(
                  icon: Icons.search_off,
                  title: 'No products match',
                  message: 'Clear the search or choose another category.',
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 210,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.05,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final product = filtered[index];
                    final remaining =
                        _baseRemainingMilli(catalog, product.id) -
                        _inCartMilli(product.id);
                    return _ProductCard(
                      product: product,
                      remainingMilli: remaining,
                      currency: catalog.settings.currency,
                      onTap: () => _addProduct(catalog, product),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMobileBar(SaleCatalog catalog, AppProfile profile) {
    final totals = CartTotals.calculate(
      lines: _lines,
      discountCents: Money.tryParseCents(_discount.text) ?? 0,
      settings: catalog.settings,
    );
    final count = _lines.fold<int>(0, (sum, l) => sum + l.qtyMilli);
    return Material(
      elevation: 6,
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _lines.isEmpty
                          ? 'Cart is empty'
                          : '${Qty.milliToText(count)} item(s) in cart',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textMuted,
                      ),
                    ),
                    Text(
                      Formatters.money(
                        totals.totalCents / 100,
                        currency: catalog.settings.currency,
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _lines.isEmpty
                    ? null
                    : () => _openCartSheet(catalog, profile),
                icon: const Icon(Icons.shopping_cart_checkout),
                label: const Text('Cart & pay'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCart(
    SaleCatalog catalog,
    AppProfile profile, {
    bool inSheet = false,
  }) {
    final currency = catalog.settings.currency;
    final totals = CartTotals.calculate(
      lines: _lines,
      discountCents: Money.tryParseCents(_discount.text) ?? 0,
      settings: catalog.settings,
    );
    final cashCents = Money.tryParseCents(_cash.text) ?? 0;
    final change = CartTotals.changeCents(
      totalCents: totals.totalCents,
      cashReceivedCents: cashCents,
      method: _method,
    );
    String money(int cents) =>
        Formatters.money(cents / 100, currency: currency);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('Cart', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                if (_lines.isNotEmpty)
                  TextButton(
                    onPressed: _saving ? null : () => _set(_clearCart),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            if (_lines.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'Tap a product to add it to the cart.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textMuted),
                ),
              )
            else
              for (final line in _lines)
                _CartLineTile(
                  line: line,
                  currency: currency,
                  onDecrease: () => _changeQty(catalog, line, -1),
                  onIncrease: () => _changeQty(catalog, line, 1),
                  onEdit: () => _editQty(catalog, line),
                  onRemove: () => _set(
                    () => _lines.removeWhere(
                      (l) => l.productId == line.productId,
                    ),
                  ),
                ),
            const Divider(height: 24),
            _TotalRow(label: 'Subtotal', value: money(totals.subtotalCents)),
            if (profile.canDiscount) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _discount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => _set(() {}),
                decoration: InputDecoration(
                  labelText: 'Discount (${catalog.settings.currency})',
                  isDense: true,
                  prefixIcon: const Icon(Icons.percent),
                ),
              ),
            ] else if ((Money.tryParseCents(_discount.text) ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _TotalRow(
                  label: 'Discount',
                  value: '-${money(totals.discountCents)}',
                ),
              ),
            if (totals.discountCents > 0 && profile.canDiscount) ...[
              const SizedBox(height: 6),
              _TotalRow(
                label: 'Discount',
                value: '-${money(totals.discountCents)}',
              ),
            ],
            if (catalog.settings.taxEnabled && totals.taxCents > 0) ...[
              const SizedBox(height: 6),
              _TotalRow(
                label: 'Tax (${catalog.settings.taxRate}%)',
                value: money(totals.taxCents),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'TOTAL',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  money(totals.totalCents),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Text(
              'Payment method',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in PaymentMethod.values)
                  ChoiceChip(
                    label: Text(m.label),
                    selected: _method == m,
                    onSelected: (_) => _set(() {
                      _method = m;
                      if (m.isCash) {
                        _reference.clear();
                      } else {
                        _cash.clear();
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_method.isCash) ...[
              TextField(
                controller: _cash,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => _set(() {}),
                onSubmitted: (_) =>
                    _confirm(catalog, profile, fromSheet: inSheet),
                decoration: InputDecoration(
                  labelText: 'Cash received',
                  prefixText: '$currency ',
                  isDense: true,
                  errorText:
                      _cash.text.trim().isNotEmpty &&
                          cashCents < totals.totalCents &&
                          totals.totalCents > 0
                      ? 'Less than the total.'
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('Exact'),
                    onPressed: () => _set(
                      () => _cash.text = Money.centsToText(totals.totalCents),
                    ),
                  ),
                  ActionChip(
                    label: const Text('+10'),
                    onPressed: () => _cashAdd(1000),
                  ),
                  ActionChip(
                    label: const Text('+50'),
                    onPressed: () => _cashAdd(5000),
                  ),
                  ActionChip(
                    label: const Text('+100'),
                    onPressed: () => _cashAdd(10000),
                  ),
                ],
              ),
              if (cashCents >= totals.totalCents && totals.totalCents > 0) ...[
                const SizedBox(height: 8),
                _TotalRow(
                  label: 'Change',
                  value: money(change),
                  valueColor: AppColors.success,
                ),
              ],
            ] else ...[
              TextField(
                controller: _reference,
                textCapitalization: TextCapitalization.characters,
                onChanged: (_) => _set(() {}),
                onSubmitted: (_) =>
                    _confirm(catalog, profile, fromSheet: inSheet),
                decoration: const InputDecoration(
                  labelText: 'Reference number',
                  helperText: 'From the Telebirr, CBE or bank message',
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _saving || _lines.isEmpty
                  ? null
                  : () => _confirm(catalog, profile, fromSheet: inSheet),
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.print),
              label: Text(
                _saving
                    ? 'Saving...'
                    : 'Confirm & print  •  ${money(totals.totalCents)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (inSheet) const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _SyncBanner extends StatelessWidget {
  const _SyncBanner({
    required this.offline,
    required this.sync,
    required this.onSync,
    required this.onOpenReceipts,
  });

  final bool offline;
  final SyncState sync;
  final VoidCallback onSync;
  final VoidCallback onOpenReceipts;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    if (offline) {
      parts.add(
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 18, color: AppColors.warning),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                'Offline. Sales are saved on this device and sync later.',
              ),
            ),
          ],
        ),
      );
    }
    if (sync.syncing) {
      parts.add(
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('Syncing offline sales...'),
          ],
        ),
      );
    } else if (sync.hasPending) {
      parts.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${sync.pendingCount} sale(s) waiting to sync.'),
            const SizedBox(width: 6),
            TextButton(onPressed: onSync, child: const Text('Sync now')),
          ],
        ),
      );
    }
    if (sync.conflictCount > 0) {
      parts.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.report_problem_outlined,
              size: 18,
              color: AppColors.danger,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${sync.conflictCount} sale(s) need admin review.',
                style: const TextStyle(color: AppColors.danger),
              ),
            ),
            TextButton(onPressed: onOpenReceipts, child: const Text('Details')),
          ],
        ),
      );
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF6E5),
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
      child: Wrap(
        spacing: 20,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: parts,
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.remainingMilli,
    required this.currency,
    required this.onTap,
  });

  final Product product;
  final int remainingMilli;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = remainingMilli < 0 ? 0 : remainingMilli;
    final out = remainingMilli <= 0;
    final low =
        !out && remainingMilli <= (product.lowStockLevel * 1000).round();
    final remainingColor = out
        ? AppColors.danger
        : low
        ? AppColors.warning
        : AppColors.success;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      product.categoryName ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                  if (out)
                    const StatusBadge(
                      label: 'Out',
                      color: AppColors.danger,
                      icon: Icons.block,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: Text(
                  product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
                ),
              ),
              Text(
                Formatters.money(product.price, currency: currency),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 14,
                    color: remainingColor,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      out
                          ? 'No stock'
                          : 'Left: ${Qty.milliToText(left)} ${product.unit}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: remainingColor,
                      ),
                    ),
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

class _CartLineTile extends StatelessWidget {
  const _CartLineTile({
    required this.line,
    required this.currency,
    required this.onDecrease,
    required this.onIncrease,
    required this.onEdit,
    required this.onRemove,
  });

  final CartLine line;
  final String currency;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${Money.centsToText(line.priceCents)} x '
                  '${Qty.milliToText(line.qtyMilli)} ${line.unit}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'One less',
            visualDensity: VisualDensity.compact,
            onPressed: onDecrease,
            icon: const Icon(Icons.remove_circle_outline),
          ),
          InkWell(
            onTap: onEdit,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Text(
                Qty.milliToText(line.qtyMilli),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'One more',
            visualDensity: VisualDensity.compact,
            onPressed: onIncrease,
            icon: const Icon(Icons.add_circle_outline),
          ),
          SizedBox(
            width: 86,
            child: Text(
              Formatters.money(line.lineTotalCents / 100, currency: currency),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Remove',
            visualDensity: VisualDensity.compact,
            onPressed: onRemove,
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: valueColor ?? AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}
