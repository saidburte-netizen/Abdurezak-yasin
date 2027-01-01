import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/connectivity/connectivity_providers.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/uuid.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../printing/domain/receipt_data.dart';
import '../../printing/presentation/receipt_dialog.dart';
import '../../printing/presentation/sale_preview_dialog.dart';
import '../../products/domain/product.dart';
import '../../shops/data/shop_repository.dart';
import '../data/offline_sales_store.dart';
import '../data/sale_catalog_repository.dart';
import '../data/sales_repository.dart';
import '../data/sync_controller.dart';
import '../domain/cart.dart';
import '../domain/money.dart';
import '../domain/pending_sale.dart';
import '../domain/sale.dart';

/// New sale for cashiers (their shop) and admins (they pick a shop).
///
/// Pick a price tag by category or by price, the price fills in
/// automatically, enter the quantity and edit or remove lines. Pay by Cash
/// or Transfer (Bank / Telebirr with a reference number or photo), then see
/// the digital receipt preview before the sale is saved.
class SaleScreen extends ConsumerStatefulWidget {
  const SaleScreen({super.key, this.adminMode = false});

  final bool adminMode;

  @override
  ConsumerState<SaleScreen> createState() => _SaleScreenState();
}

enum _PickMode { byCategory, byPrice }

class _SaleScreenState extends ConsumerState<SaleScreen> {
  final TextEditingController _discount = TextEditingController();
  final TextEditingController _cash = TextEditingController();
  final TextEditingController _reference = TextEditingController();
  final ValueNotifier<int> _rev = ValueNotifier<int>(0);
  final Map<String, TextEditingController> _qtyControllers = {};

  _PickMode _pickMode = _PickMode.byCategory;
  String? _categoryId;
  String? _shopId;
  PaymentMethod _method = PaymentMethod.cash;
  final List<CartLine> _lines = [];
  List<PendingSaleRow> _pendingRows = const [];
  bool _saving = false;

  Uint8List? _photoBytes;
  String? _photoName;
  String _photoExt = 'jpg';
  String? _photoPath;

  bool get _isTransfer => _method != PaymentMethod.cash;

  @override
  void initState() {
    super.initState();
    ref.read(syncControllerProvider.notifier).start();
    unawaited(_loadPending());
    if (widget.adminMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadFirstShop());
    }
  }

  Future<void> _loadFirstShop() async {
    final shops = await ref.read(shopsProvider.future);
    if (!mounted) return;
    final active = shops.where((s) => s.isActive).toList();
    if (_shopId == null && active.isNotEmpty) {
      setState(() => _shopId = active.first.id);
    }
  }

  @override
  void dispose() {
    _discount.dispose();
    _cash.dispose();
    _reference.dispose();
    _rev.dispose();
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    _qtyControllers.clear();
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

  int _baseRemainingMilli(SaleCatalog catalog, String tagId) {
    final stockMilli = ((catalog.stock[tagId] ?? 0) * 1000).round();
    var reserved = 0;
    for (final row in _pendingRows) {
      if (row.hasConflict) continue;
      for (final item in row.sale.items) {
        if (item.productId == tagId) {
          reserved += (item.quantity * 1000).round();
        }
      }
    }
    return stockMilli - reserved;
  }

  int _inCartMilli(String tagId) {
    return _lines
        .where((l) => l.productId == tagId)
        .fold<int>(0, (sum, l) => sum + l.qtyMilli);
  }

  void _selectShop(String? shopId) {
    if (shopId == _shopId) return;
    setState(() {
      _shopId = shopId;
      unawaited(_deleteStoredPhoto(_photoPath));
      _clearAll();
    });
  }

  void _addTag(SaleCatalog catalog, Product tag) {
    final available = _baseRemainingMilli(catalog, tag.id);
    final existingIndex = _lines.indexWhere((l) => l.productId == tag.id);
    final existingMilli = existingIndex >= 0
        ? _lines[existingIndex].qtyMilli
        : 0;
    if (available - existingMilli <= 0) {
      showAppSnackBar(
        context,
        'No stock left for ${tag.name} at this shop.',
        error: true,
      );
      return;
    }
    _set(() {
      if (existingIndex >= 0) {
        final next = existingMilli + 1000;
        _lines[existingIndex] = _lines[existingIndex].copyWith(qtyMilli: next);
        final c = _qtyControllers[tag.id];
        if (c != null) c.text = Qty.milliToText(next);
      } else {
        _lines.add(
          CartLine(
            productId: tag.id,
            name: tag.name,
            categoryName: tag.categoryName,
            unit: tag.unit,
            priceCents: (tag.price * 100).round(),
            qtyMilli: 1000,
          ),
        );
        _qtyControllers[tag.id] = TextEditingController(text: '1');
      }
    });
  }

  TextEditingController _qtyControllerFor(CartLine line) {
    return _qtyControllers.putIfAbsent(
      line.productId,
      () => TextEditingController(text: Qty.milliToText(line.qtyMilli)),
    );
  }

  void _onLineQtyChanged(SaleCatalog catalog, CartLine line, String text) {
    final milli = Qty.tryParseMilli(text);
    if (milli == null) return;
    final index = _lines.indexWhere((l) => l.productId == line.productId);
    if (index < 0) return;
    _set(() {
      _lines[index] = _lines[index].copyWith(
        qtyMilli: milli <= 0 ? 1000 : milli,
      );
    });
  }

  void _removeLine(String tagId) {
    final c = _qtyControllers.remove(tagId);
    c?.dispose();
    _set(() => _lines.removeWhere((l) => l.productId == tagId));
  }

  void _clearAll() {
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    _qtyControllers.clear();
    _lines.clear();
    _discount.clear();
    _cash.clear();
    _reference.clear();
    _method = PaymentMethod.cash;
    _photoBytes = null;
    _photoName = null;
    _photoPath = null;
    _categoryId = null;
  }

  void _cashAdd(int cents) {
    final current = Money.tryParseCents(_cash.text) ?? 0;
    _set(() => _cash.text = Money.centsToText(current + cents));
  }

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('sale_photo_camera'),
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              subtitle: const Text('Capture the customer transfer receipt'),
              onTap: () => Navigator.of(sheetContext).pop('camera'),
            ),
            ListTile(
              key: const Key('sale_photo_gallery'),
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery or files'),
              onTap: () => Navigator.of(sheetContext).pop('file'),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    if (source == 'camera') {
      await _capturePhoto();
    } else {
      await _pickPhotoFile();
    }
  }

  String _safeExt(String name, String? fallback) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'jpg';
    final ext = (fallback ?? '').toLowerCase().replaceAll('.', '');
    return ext == 'png' || ext == 'webp' ? ext : 'jpg';
  }

  Future<void> _capturePhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 82,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final name = picked.name.isNotEmpty
          ? picked.name
          : 'transfer-${DateTime.now().millisecondsSinceEpoch}.jpg';
      if (mounted) {
        await _reviewPhoto(bytes, name, _safeExt(name, null));
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not open the camera. Allow camera access or choose a file.',
          error: true,
        );
      }
    }
  }

  Future<void> _pickPhotoFile() async {
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        await _reviewPhoto(
          bytes,
          file.name,
          _safeExt(file.name, file.extension),
        );
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not open the photo picker. Try again.',
          error: true,
        );
      }
    }
  }

  /// Shows the captured photo and saves it to the private bucket when the
  /// user taps Save photo. A failed upload keeps the dialog open with the
  /// real error.
  Future<void> _reviewPhoto(
    Uint8List bytes,
    String name,
    String extension,
  ) async {
    final savedPath = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TransferPhotoSaveDialog(
        bytes: bytes,
        name: name,
        extension: extension,
      ),
    );
    if (savedPath == null || !mounted) return;
    final oldPath = _photoPath;
    setState(() {
      _photoBytes = bytes;
      _photoName = name;
      _photoExt = extension;
      _photoPath = savedPath;
    });
    unawaited(_deleteStoredPhoto(oldPath));
    if (mounted) {
      showAppSnackBar(context, 'Transfer photo saved.');
    }
  }

  Future<void> _deleteStoredPhoto(String? path) async {
    if (path == null || path.isEmpty) return;
    await ref.read(salesRepositoryProvider).deleteOwnPaymentProof(path);
  }

  void _removePhoto() {
    final oldPath = _photoPath;
    setState(() {
      _photoBytes = null;
      _photoName = null;
      _photoPath = null;
    });
    unawaited(_deleteStoredPhoto(oldPath));
  }

  void _showPhotoFull() {
    final bytes = _photoBytes;
    if (bytes == null) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(dialogContext).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _setMethod(PaymentMethod method) {
    if (method == PaymentMethod.cash) {
      unawaited(_deleteStoredPhoto(_photoPath));
    }
    _set(() {
      _method = method;
      if (method == PaymentMethod.cash) {
        _reference.clear();
        _photoBytes = null;
        _photoName = null;
        _photoPath = null;
      } else {
        _cash.clear();
      }
    });
  }

  PendingSale _buildDraft({
    required String saleId,
    required String shopId,
    required SaleCatalog catalog,
    required AppProfile profile,
    required int discountCents,
    required int cashCents,
    required String reference,
    required String? photoPath,
    required DateTime now,
  }) {
    final totals = CartTotals.calculate(
      lines: _lines,
      discountCents: discountCents,
      settings: catalog.settings,
    );
    final change = CartTotals.changeCents(
      totalCents: totals.totalCents,
      cashReceivedCents: cashCents,
      method: _method,
    );
    return PendingSale(
      saleId: saleId,
      tempNumber: 'PENDING-${saleId.substring(0, 4).toUpperCase()}',
      shopId: shopId,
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
      paymentPhotoPath: _method.isCash ? null : photoPath,
      cashReceivedCents: _method.isCash ? cashCents : 0,
      changeCents: change,
      soldAt: now,
    );
  }

  Future<void> _checkout(
    SaleCatalog catalog,
    AppProfile profile,
    String shopId,
  ) async {
    if (_saving || _lines.isEmpty) return;

    // Sync the quantity fields with the cart lines before checking out.
    for (final line in _lines) {
      final c = _qtyControllers[line.productId];
      if (c == null) continue;
      final text = c.text.trim();
      if (text.isEmpty) {
        showAppSnackBar(
          context,
          'Enter a quantity for ${line.name}.',
          error: true,
        );
        return;
      }
      final milli = Qty.tryParseMilli(text);
      if (milli == null || milli <= 0) {
        showAppSnackBar(
          context,
          'Enter a valid quantity for ${line.name}.',
          error: true,
        );
        return;
      }
      final available = _baseRemainingMilli(catalog, line.productId);
      if (milli > available) {
        showAppSnackBar(
          context,
          'Not enough stock for ${line.name}. '
          '${Qty.milliToText(available < 0 ? 0 : available)} ${line.unit} left.',
          error: true,
        );
        return;
      }
      final index = _lines.indexWhere((l) => l.productId == line.productId);
      if (index >= 0) {
        _lines[index] = _lines[index].copyWith(qtyMilli: milli);
      }
    }

    final totals = CartTotals.calculate(
      lines: _lines,
      discountCents: Money.tryParseCents(_discount.text) ?? 0,
      settings: catalog.settings,
    );
    final currency = catalog.settings.currency;

    var discountCents = 0;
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
      if (reference.isEmpty && _photoBytes == null) {
        showAppSnackBar(
          context,
          'Enter the reference number or attach a payment photo.',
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
      final online = ref.read(isOnlineProvider).value ?? true;
      if (_photoBytes != null && _photoPath == null && !online) {
        showAppSnackBar(
          context,
          'Photo upload needs internet. Enter a reference number or try '
          'again when you are online.',
          error: true,
        );
        return;
      }
    }

    final now = DateTime.now().toUtc();
    final previewId = generateUuid();
    final previewDraft = _buildDraft(
      saleId: previewId,
      shopId: shopId,
      catalog: catalog,
      profile: profile,
      discountCents: discountCents,
      cashCents: cashCents,
      reference: reference,
      photoPath:
          _photoPath ??
          (_photoBytes != null ? '${profile.id}/$previewId.jpg' : null),
      now: now,
    );
    final preview = ReceiptData.fromPending(
      sale: previewDraft,
      settings: catalog.settings,
      shop: catalog.shop,
      isPreview: true,
    );

    if (!mounted) return;
    final action = await showDialog<SalePreviewAction>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SalePreviewDialog(data: preview, photoBytes: _photoBytes),
    );
    if (!mounted || action == null || action == SalePreviewAction.edit) {
      return;
    }
    final printAfter = action == SalePreviewAction.print;
    await _saveSale(
      catalog: catalog,
      profile: profile,
      shopId: shopId,
      discountCents: discountCents,
      cashCents: cashCents,
      reference: reference,
      currency: currency,
      printAfter: printAfter,
    );
  }

  Future<void> _saveSale({
    required SaleCatalog catalog,
    required AppProfile profile,
    required String shopId,
    required int discountCents,
    required int cashCents,
    required String reference,
    required String currency,
    required bool printAfter,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saleId = generateUuid();
    final now = DateTime.now().toUtc();

    final online = ref.read(isOnlineProvider).value ?? true;
    String? photoPath = _photoPath;
    if (_isTransfer && photoPath == null && _photoBytes != null) {
      if (!online) {
        if (mounted) {
          setState(() => _saving = false);
          showAppSnackBar(
            context,
            'Photo upload needs internet. Enter a reference number or try '
            'again when you are online.',
            error: true,
          );
        }
        return;
      }
      try {
        photoPath = await ref
            .read(salesRepositoryProvider)
            .uploadPaymentProof(
              userId: profile.id,
              saleId: saleId,
              bytes: _photoBytes!,
              extension: _photoExt,
            );
      } catch (error) {
        if (mounted) {
          setState(() => _saving = false);
          showAppSnackBar(context, mapError(error).message, error: true);
        }
        return;
      }
    }

    final draft = _buildDraft(
      saleId: saleId,
      shopId: shopId,
      catalog: catalog,
      profile: profile,
      discountCents: discountCents,
      cashCents: cashCents,
      reference: reference,
      photoPath: photoPath,
      now: now,
    );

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
      _clearAll();
      _saving = false;
    });
    unawaited(_loadPending());
    if (saved != null) {
      ref.invalidate(saleCatalogProvider);
      ref.invalidate(saleCatalogForShopProvider);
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

    if (!mounted) return;
    final message = offlineSaved
        ? 'Saved on this device as ${draft.tempNumber}. It will sync '
              'automatically when internet returns.'
        : 'Receipt ${receipt.receiptNumber} saved. Stock is updated.';

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiptDialog(
        title: offlineSaved ? 'Saved offline' : 'Sale saved',
        message: message,
        data: receipt,
        secondaryLabel: 'New sale',
        autoPrint: printAfter,
      ),
    );
    if (mounted) unawaited(_loadPending());
    assert(currency.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final online = ref.watch(isOnlineProvider).value ?? true;
    final syncState = ref.watch(syncControllerProvider);
    final shellPath = widget.adminMode ? '/admin/sale' : '/cashier';
    final effectiveShopId = widget.adminMode ? _shopId : profile?.shopId;

    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      if (prev?.pendingCount != next.pendingCount ||
          prev?.conflictCount != next.conflictCount) {
        Future.microtask(_loadPending);
      }
    });

    Widget body;
    if (profile == null) {
      body = const LoadingView();
    } else if (!widget.adminMode && profile.shopId == null) {
      body = const EmptyView(
        icon: Icons.storefront_outlined,
        title: 'No shop assigned',
        message:
            'Your account is not linked to a shop. Ask your admin to '
            'assign your shop, then sign in again.',
      );
    } else if (effectiveShopId == null || effectiveShopId.isEmpty) {
      body = _buildAdminNoShop(profile);
    } else {
      final catalogAsync = widget.adminMode
          ? ref.watch(saleCatalogForShopProvider(effectiveShopId))
          : ref.watch(saleCatalogProvider);
      body = AsyncValueView<SaleCatalog>(
        value: catalogAsync,
        onRetry: () => widget.adminMode
            ? ref.invalidate(saleCatalogForShopProvider(effectiveShopId))
            : ref.invalidate(saleCatalogProvider),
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
              final area = _buildPicker(
                context,
                catalog,
                profile,
                effectiveShopId,
                offline,
                syncState,
              );
              if (wide) {
                return Padding(
                  padding: pagePadding(context),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: SingleChildScrollView(child: area)),
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 410,
                        child: SingleChildScrollView(
                          child: _buildCart(catalog, profile, effectiveShopId),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    area,
                    Padding(
                      padding: pagePadding(context),
                      child: _buildCart(catalog, profile, effectiveShopId),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
    }

    return widget.adminMode
        ? AdminShell(currentPath: shellPath, child: body)
        : CashierShell(currentPath: shellPath, child: body);
  }

  Widget _buildAdminNoShop(AppProfile profile) {
    final shopsAsync = ref.watch(shopsProvider);
    return SingleChildScrollView(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New sale', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          shopsAsync.when(
            data: (shops) {
              final active = shops.where((s) => s.isActive).toList();
              if (active.isEmpty) {
                return EmptyView(
                  icon: Icons.storefront_outlined,
                  title: 'No shops yet',
                  message: 'Add a shop first, then sell for it.',
                  action: FilledButton.icon(
                    onPressed: () => context.go('/admin/shops'),
                    icon: const Icon(Icons.add),
                    label: const Text('Add shop'),
                  ),
                );
              }
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: DropdownButtonFormField<String>(
                    initialValue: _shopId,
                    decoration: const InputDecoration(
                      labelText: 'Choose the shop for this sale',
                      prefixIcon: Icon(Icons.storefront_outlined),
                    ),
                    items: [
                      for (final s in active)
                        DropdownMenuItem(value: s.id, child: Text(s.name)),
                    ],
                    onChanged: _selectShop,
                  ),
                ),
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const EmptyView(
              icon: Icons.cloud_off_outlined,
              title: 'Could not load shops',
              message: 'Check your internet and try again.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPicker(
    BuildContext context,
    SaleCatalog catalog,
    AppProfile profile,
    String shopId,
    bool offline,
    SyncState syncState,
  ) {
    final tags = catalog.products.where((t) => t.isActive).toList();
    final categories = catalog.categories.where((c) => c.isActive).toList();
    final selectedCategory = categories
        .where((c) => c.id == _categoryId)
        .firstOrNull;
    final visible =
        _pickMode == _PickMode.byPrice
              ? (tags.toList()..sort((a, b) => a.price.compareTo(b.price)))
              : tags
                    .where(
                      (t) => selectedCategory == null
                          ? true
                          : t.categoryId == selectedCategory.id,
                    )
                    .toList()
          ..sort((a, b) => a.price.compareTo(b.price));

    final searchControllerHeight = pagePadding(context).top;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline || syncState.hasPending || syncState.conflictCount > 0)
          _SyncBanner(
            offline: offline,
            sync: syncState,
            onSync: () => ref.read(syncControllerProvider.notifier).syncNow(),
            onOpenReceipts: () => showAppSnackBar(
              context,
              '${syncState.conflictCount} sale(s) need admin review. '
              'Open Receipts to see them.',
            ),
          ),
        Padding(
          padding: EdgeInsets.all(searchControllerHeight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.adminMode) ...[
                _AdminShopPicker(selected: shopId, onChanged: _selectShop),
                const SizedBox(height: 12),
              ],
              Text(
                widget.adminMode ? 'New sale' : 'Sell',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap a price tag to add it. Mix items from different '
                'categories in one sale.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              SegmentedButton<_PickMode>(
                segments: const [
                  ButtonSegment(
                    value: _PickMode.byCategory,
                    label: Text('By category'),
                  ),
                  ButtonSegment(
                    value: _PickMode.byPrice,
                    label: Text('By price'),
                  ),
                ],
                selected: {_pickMode},
                onSelectionChanged: (value) =>
                    setState(() => _pickMode = value.first),
                expandedInsets: EdgeInsets.zero,
              ),
              const SizedBox(height: 12),
              if (_pickMode == _PickMode.byCategory)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('All'),
                          selected: selectedCategory == null,
                          onSelected: (_) => setState(() => _categoryId = null),
                        ),
                      ),
                      for (final c in categories)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(c.name),
                            selected: selectedCategory?.id == c.id,
                            onSelected: (_) =>
                                setState(() => _categoryId = c.id),
                          ),
                        ),
                    ],
                  ),
                ),
              if (_pickMode == _PickMode.byCategory) const SizedBox(height: 12),
              if (widget.adminMode &&
                  tags.isNotEmpty &&
                  tags.every(
                    (t) =>
                        _baseRemainingMilli(catalog, t.id) -
                            _inCartMilli(t.id) <=
                        0,
                  ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    color: AppColors.primarySoft,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'This shop has no stock yet. Add stock first so '
                            'you can record a sale.',
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const Key('sale_add_stock'),
                            onPressed: () => context.go('/admin/stock'),
                            icon: const Icon(Icons.add_box_outlined),
                            label: const Text('Add stock'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (tags.isEmpty)
                EmptyView(
                  icon: Icons.sell_outlined,
                  title: 'No price tags for sale',
                  message:
                      'Ask your admin to add price tags and stock for your '
                      'shop.',
                  action: widget.adminMode
                      ? FilledButton.icon(
                          onPressed: () => context.go('/admin/categories'),
                          icon: const Icon(Icons.add),
                          label: const Text('Add price tags'),
                        )
                      : OutlinedButton.icon(
                          onPressed: () => ref.invalidate(saleCatalogProvider),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh'),
                        ),
                )
              else if (visible.isEmpty)
                const EmptyView(
                  icon: Icons.search_off,
                  title: 'No price tags in this category',
                  message: 'Choose another category.',
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 760 ? 3 : 2;
                    final width =
                        (constraints.maxWidth - 10 * (columns - 1)) / columns;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final tag in visible)
                          SizedBox(
                            width: width,
                            child: _PriceTagCard(
                              tag: tag,
                              remainingMilli:
                                  _baseRemainingMilli(catalog, tag.id) -
                                  _inCartMilli(tag.id),
                              currency: catalog.settings.currency,
                              byPrice: _pickMode == _PickMode.byPrice,
                              onTap: () => _addTag(catalog, tag),
                            ),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCart(SaleCatalog catalog, AppProfile profile, String shopId) {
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
                const Icon(
                  Icons.shopping_basket_outlined,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Sale lines',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                if (_lines.isNotEmpty)
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => _set(() {
                            unawaited(_deleteStoredPhoto(_photoPath));
                            _clearAll();
                          }),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            if (_lines.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'Tap an item to add it. Type the quantity; the amount '
                  'updates automatically.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textMuted),
                ),
              )
            else
              for (final line in _lines)
                _CartLineTile(
                  line: line,
                  currency: currency,
                  qtyController: _qtyControllerFor(line),
                  onQtyChanged: (text) =>
                      _onLineQtyChanged(catalog, line, text),
                  onDecrease: () {
                    if (line.qtyMilli <= 1000) {
                      _removeLine(line.productId);
                    } else {
                      _set(() {
                        final index = _lines.indexWhere(
                          (l) => l.productId == line.productId,
                        );
                        if (index >= 0) {
                          final next = _lines[index].qtyMilli - 1000;
                          _lines[index] = _lines[index].copyWith(
                            qtyMilli: next,
                          );
                          final c = _qtyControllers[line.productId];
                          if (c != null) c.text = Qty.milliToText(next);
                        }
                      });
                    }
                  },
                  onIncrease: () => _set(() {
                    final index = _lines.indexWhere(
                      (l) => l.productId == line.productId,
                    );
                    if (index >= 0) {
                      final next = _lines[index].qtyMilli + 1000;
                      final available = _baseRemainingMilli(
                        catalog,
                        line.productId,
                      );
                      if (next > available) {
                        showAppSnackBar(
                          context,
                          'Not enough stock for ${line.name}. '
                          '${Qty.milliToText(available)} ${line.unit} left.',
                          error: true,
                        );
                        return;
                      }
                      _lines[index] = _lines[index].copyWith(qtyMilli: next);
                      final c = _qtyControllers[line.productId];
                      if (c != null) c.text = Qty.milliToText(next);
                    }
                  }),
                  onRemove: () => _removeLine(line.productId),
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
                  labelText: 'Discount ($currency)',
                  isDense: true,
                  prefixIcon: const Icon(Icons.percent),
                ),
              ),
            ],
            if (totals.discountCents > 0) ...[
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
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Text('Payment', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _PaymentChoice(
                    label: 'Cash',
                    icon: Icons.payments_outlined,
                    selected: !_isTransfer,
                    onTap: () => _setMethod(PaymentMethod.cash),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PaymentChoice(
                    label: 'Transfer',
                    icon: Icons.account_balance_outlined,
                    selected: _isTransfer,
                    onTap: () => _setMethod(
                      _isTransfer ? _method : PaymentMethod.bankTransfer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_method.isCash) ...[
              TextField(
                key: const Key('sale_cash_input'),
                controller: _cash,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => _set(() {}),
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
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Bank'),
                    selected: _method == PaymentMethod.bankTransfer,
                    onSelected: (_) => _setMethod(PaymentMethod.bankTransfer),
                  ),
                  ChoiceChip(
                    label: const Text('Telebirr'),
                    selected: _method == PaymentMethod.telebirr,
                    onSelected: (_) => _setMethod(PaymentMethod.telebirr),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('sale_reference_input'),
                controller: _reference,
                textCapitalization: TextCapitalization.characters,
                onChanged: (_) => _set(() {}),
                decoration: const InputDecoration(
                  labelText: 'Reference number',
                  helperText: 'From the bank slip or Telebirr message',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              if (_photoName == null)
                OutlinedButton.icon(
                  key: const Key('sale_attach_photo'),
                  onPressed: _saving ? null : _pickPhoto,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Attach payment photo'),
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: _showPhotoFull,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          _photoBytes!,
                          width: 86,
                          height: 86,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.check_circle_outline,
                                color: AppColors.success,
                                size: 18,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _photoPath != null
                                    ? 'Photo saved'
                                    : 'Photo attached',
                                key: const Key('sale_photo_status'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _photoName!,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          TextButton(
                            onPressed: _saving ? null : _showPhotoFull,
                            child: const Text('View full photo'),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove photo',
                      onPressed: _saving ? null : _removePhoto,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  key: const Key('sale_change_photo'),
                  onPressed: _saving ? null : _pickPhoto,
                  icon: const Icon(Icons.cameraswitch_outlined),
                  label: const Text('Change payment photo'),
                ),
              ],
              const SizedBox(height: 6),
              const Text(
                'Add a reference number or a photo. The photo is kept in a '
                'private bucket.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('sale_preview_button'),
              onPressed: _saving || _lines.isEmpty
                  ? null
                  : () => _checkout(catalog, profile, shopId),
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.visibility_outlined),
              label: Text(
                _saving
                    ? 'Saving...'
                    : 'Preview receipt first  •  ${money(totals.totalCents)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _AdminShopPicker extends ConsumerWidget {
  const _AdminShopPicker({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider);
    return shops.when(
      data: (list) {
        final active = list.where((s) => s.isActive).toList();
        return DropdownButtonFormField<String>(
          initialValue: active.any((s) => s.id == selected) ? selected : null,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Shop for this sale',
            prefixIcon: Icon(Icons.storefront_outlined),
            isDense: true,
          ),
          items: [
            for (final s in active)
              DropdownMenuItem<String>(value: s.id, child: Text(s.name)),
          ],
          onChanged: onChanged,
        );
      },
      loading: () => const LinearProgressIndicator(),
      error: (_, _) => const Text('Could not load shops'),
    );
  }
}

class _PaymentChoice extends StatelessWidget {
  const _PaymentChoice({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 20,
              color: selected ? AppColors.primary : AppColors.textMuted,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: selected ? AppColors.primary : AppColors.text,
                ),
              ),
            ),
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
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Wrap(
        spacing: 20,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: parts,
      ),
    );
  }
}

class _PriceTagCard extends StatelessWidget {
  const _PriceTagCard({
    required this.tag,
    required this.remainingMilli,
    required this.currency,
    required this.byPrice,
    required this.onTap,
  });

  final Product tag;
  final int remainingMilli;
  final String currency;
  final bool byPrice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = remainingMilli < 0 ? 0 : remainingMilli;
    final out = remainingMilli <= 0;
    final low = !out && remainingMilli <= (tag.lowStockLevel * 1000).round();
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
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      byPrice
                          ? (tag.categoryName ?? '')
                          : priceTagAmount(tag.price, currency: currency),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accent,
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
              if (byPrice)
                Text(
                  priceTagAmount(tag.price, currency: currency),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                )
              else
                Text(
                  tag.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
                ),
              const SizedBox(height: 2),
              Text(
                byPrice ? tag.name : 'per ${tag.unit}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                out ? 'No stock' : 'Left: ${Qty.milliToText(left)} ${tag.unit}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: remainingColor,
                ),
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
    required this.qtyController,
    required this.onQtyChanged,
    required this.onDecrease,
    required this.onIncrease,
    required this.onRemove,
  });

  final CartLine line;
  final String currency;
  final TextEditingController qtyController;
  final ValueChanged<String> onQtyChanged;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;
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
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '${line.categoryName == null || line.categoryName!.isEmpty ? '' : '${line.categoryName}  ·  '}'
                  '${Formatters.money(line.priceCents / 100, currency: currency)}'
                  ' x ${Qty.milliToText(line.qtyMilli)} ${line.unit}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
          SizedBox(
            width: 72,
            child: TextField(
              key: Key('sale_line_qty_${line.productId}'),
              controller: qtyController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textAlign: TextAlign.center,
              onChanged: onQtyChanged,
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 8,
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
            width: 78,
            child: Text(
              Formatters.money(line.lineTotalCents / 100, currency: currency),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w800),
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

/// Shows a taken or chosen transfer photo and stores it when the user taps
/// Save photo. It returns the stored path, or null when the user cancels.
class _TransferPhotoSaveDialog extends ConsumerStatefulWidget {
  const _TransferPhotoSaveDialog({
    required this.bytes,
    required this.name,
    required this.extension,
  });

  final Uint8List bytes;
  final String name;
  final String extension;

  @override
  ConsumerState<_TransferPhotoSaveDialog> createState() =>
      _TransferPhotoSaveDialogState();
}

class _TransferPhotoSaveDialogState
    extends ConsumerState<_TransferPhotoSaveDialog> {
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final profile = ref.read(currentProfileProvider);
    if (profile == null) {
      setState(() => _error = 'Sign in again to save the photo.');
      return;
    }
    final online = ref.read(isOnlineProvider).value ?? true;
    if (!online) {
      setState(
        () => _error =
            'Photo upload needs internet. Try again when you are online.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final path = await ref
          .read(salesRepositoryProvider)
          .uploadTransferPhoto(
            userId: profile.id,
            bytes: widget.bytes,
            extension: widget.extension,
          );
      if (!mounted) return;
      Navigator.of(context).pop(path);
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
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.photo_camera_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Transfer photo',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Check the photo. Tap Save photo to store it with this sale.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Center(
                    child: InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 5,
                      child: Image.memory(
                        widget.bytes,
                        key: const Key('sale_photo_preview'),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    key: const Key('sale_photo_error'),
                    style: const TextStyle(color: AppColors.danger),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('sale_photo_cancel'),
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('sale_photo_save'),
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving photo...' : 'Save photo'),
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
