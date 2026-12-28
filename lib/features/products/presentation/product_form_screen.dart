import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';
import '../../categories/data/category_repository.dart';
import '../../categories/domain/category.dart';
import '../data/product_repository.dart';
import '../domain/product.dart';

class ProductFormScreen extends ConsumerWidget {
  const ProductFormScreen({super.key, this.productId});

  final String? productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    final id = productId;

    Widget body;
    if (id == null) {
      body = AsyncValueView<List<Category>>(
        value: categories,
        onRetry: () => ref.invalidate(categoriesProvider),
        builder: (context, list) =>
            _ProductForm(categories: list, product: null),
      );
    } else {
      final product = ref.watch(productProvider(id));
      void retry() {
        ref.invalidate(categoriesProvider);
        ref.invalidate(productProvider(id));
      }

      if (categories.hasError) {
        body = ErrorView(failure: mapError(categories.error!), onRetry: retry);
      } else if (product.hasError) {
        body = ErrorView(failure: mapError(product.error!), onRetry: retry);
      } else {
        final catList = categories.value;
        final loaded = product.value;
        if (catList == null || loaded == null) {
          body = const LoadingView();
        } else {
          body = _ProductForm(categories: catList, product: loaded);
        }
      }
    }

    return AdminShell(
      currentPath: '/admin/products',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: id == null ? 'Add product' : 'Edit product',
              subtitle:
                  'Prices are saved on the server. Price changes are kept.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back'),
                ),
              ],
            ),
            body,
          ],
        ),
      ),
    );
  }
}

class _ProductForm extends ConsumerStatefulWidget {
  const _ProductForm({required this.categories, required this.product});

  final List<Category> categories;
  final Product? product;

  @override
  ConsumerState<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends ConsumerState<_ProductForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _unit;
  late final TextEditingController _lowStock;
  String? _categoryId;
  bool _isActive = true;
  String? _imageUrl;
  Uint8List? _pickedBytes;
  String? _pickedName;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _price = TextEditingController(
      text: p == null ? '' : p.price.toStringAsFixed(2),
    );
    _unit = TextEditingController(text: p?.unit ?? 'piece');
    _lowStock = TextEditingController(
      text: p == null ? '0' : _trimZeros(p.lowStockLevel.toStringAsFixed(3)),
    );
    _categoryId = p?.categoryId;
    _isActive = p?.isActive ?? true;
    _imageUrl = p?.imageUrl;
  }

  static String _trimZeros(String value) {
    var text = value;
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      text = text.replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _unit.dispose();
    _lowStock.dispose();
    super.dispose();
  }

  List<Category> get _categoryChoices {
    final current = widget.product?.categoryId;
    return widget.categories
        .where((c) => c.isActive || c.id == current)
        .toList();
  }

  Future<void> _pickImage() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (files.isEmpty) return;
      final file = files.first;
      final Uint8List bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        if (!mounted) return;
        setState(() => _error = 'Could not read the image. Try another file.');
        return;
      }
      if (bytes.length > 5 * 1024 * 1024) {
        if (!mounted) return;
        setState(
          () => _error = 'This image is too large. Use an image under 5 MB.',
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _pickedBytes = bytes;
        _pickedName = file.name;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Could not open the image picker. Try again.');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final categoryId = _categoryId;
    if (categoryId == null) {
      setState(() => _error = 'Choose a category.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final repo = ref.read(productRepositoryProvider);
    final price = Validators.normalizeMoney(_price.text);
    final lowStock = Validators.normalizeQuantity(_lowStock.text);

    ProductInput buildInput(String? imageUrl) => ProductInput(
      categoryId: categoryId,
      name: _name.text,
      price: price,
      unit: _unit.text,
      imageUrl: imageUrl,
      lowStockLevel: lowStock,
      isActive: _isActive,
    );

    try {
      final existing = widget.product;
      Product saved;
      if (existing == null) {
        saved = await repo.create(buildInput(_imageUrl));
      } else {
        saved = await repo.update(existing.id, buildInput(_imageUrl));
      }

      var imageFailed = false;
      final bytes = _pickedBytes;
      if (bytes != null) {
        try {
          final url = await repo.uploadImage(
            productId: saved.id,
            bytes: bytes,
            fileName: _pickedName ?? 'image.jpg',
          );
          await repo.update(saved.id, buildInput(url));
        } catch (_) {
          imageFailed = true;
        }
      }

      ref.invalidate(productsProvider);
      ref.invalidate(productProvider(saved.id));
      ref.invalidate(priceHistoryProvider(saved.id));

      if (!mounted) return;
      Navigator.of(context).pop(imageFailed);
    } catch (error) {
      if (mounted) {
        setState(() => _error = mapError(error).message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.categories.isEmpty) {
      return EmptyView(
        icon: Icons.category_outlined,
        title: 'Add a category first',
        message: 'Products need a category, such as bread or cake.',
        action: FilledButton.icon(
          onPressed: () => context.go('/admin/categories'),
          icon: const Icon(Icons.category_outlined),
          label: const Text('Go to categories'),
        ),
      );
    }

    final choices = _categoryChoices;
    final categoryValue = choices.any((c) => c.id == _categoryId)
        ? _categoryId
        : null;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Product details', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _name,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Product name',
                        hintText: 'White bread, chocolate cake...',
                      ),
                      validator: (v) =>
                          Validators.requiredText(v, 'the product name'),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: categoryValue,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: [
                        for (final c in choices)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              c.isActive ? c.name : '${c.name} (disabled)',
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() => _categoryId = value),
                      validator: (value) =>
                          value == null ? 'Choose a category.' : null,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _price,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Price',
                              prefixText: 'ETB ',
                              hintText: '12.50',
                            ),
                            validator: (v) => Validators.money(v),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: TextFormField(
                            controller: _unit,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Unit',
                              hintText: 'piece, loaf, kg',
                            ),
                            validator: (v) =>
                                Validators.requiredText(v, 'the unit', max: 30),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _lowStock,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'Low stock alert level',
                        helperText: 'Show a low-stock warning at or below this quantity.',
                        hintText: '5',
                      ),
                      validator: (v) =>
                          Validators.quantity(v, label: 'low stock level'),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Active'),
                      subtitle: const Text(
                        'Cashiers can see and sell this product when it is active.',
                      ),
                      value: _isActive,
                      onChanged: (value) => setState(() => _isActive = value),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Product image', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Optional. PNG, JPG or WebP, up to 5 MB.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: 96,
                            height: 96,
                            child: _buildPreview(),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _saving ? null : _pickImage,
                                icon: const Icon(Icons.image_outlined),
                                label: Text(
                                  _pickedBytes == null &&
                                          (_imageUrl == null ||
                                              _imageUrl!.isEmpty)
                                      ? 'Choose image'
                                      : 'Change image',
                                ),
                              ),
                              if (_pickedBytes != null ||
                                  (_imageUrl != null && _imageUrl!.isNotEmpty))
                                TextButton(
                                  onPressed: _saving
                                      ? null
                                      : () => setState(() {
                                          _pickedBytes = null;
                                          _pickedName = null;
                                          _imageUrl = null;
                                        }),
                                  child: const Text('Remove image'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (widget.product != null) ...[
              const SizedBox(height: 16),
              _PriceHistoryCard(productId: widget.product!.id),
            ],
            const SizedBox(height: 20),
            if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDECEA),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFF2B8B5)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: AppColors.danger,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppColors.danger),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(
                  _saving
                      ? 'Saving...'
                      : widget.product == null
                      ? 'Add product'
                      : 'Save changes',
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview() {
    final bytes = _pickedBytes;
    if (bytes != null) {
      return Image.memory(bytes, fit: BoxFit.cover);
    }
    final url = _imageUrl;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const _PreviewPlaceholder(),
      );
    }
    return const _PreviewPlaceholder();
  }
}

class _PreviewPlaceholder extends StatelessWidget {
  const _PreviewPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFEAF2FD),
      child: Icon(Icons.bakery_dining, color: AppColors.primary, size: 36),
    );
  }
}

class _PriceHistoryCard extends ConsumerWidget {
  const _PriceHistoryCard({required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(priceHistoryProvider(productId));
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Price history', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            history.when(
              loading: () => const Text('Loading price history...'),
              error: (error, _) => Text(
                mapError(error).message,
                style: const TextStyle(color: AppColors.danger),
              ),
              data: (entries) {
                if (entries.isEmpty) {
                  return const Text(
                    'No price changes yet. Changes are recorded here automatically.',
                    style: TextStyle(color: AppColors.textMuted),
                  );
                }
                return Column(
                  children: [
                    for (final entry in entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${Formatters.money(entry.oldPrice)}  →  '
                                '${Formatters.money(entry.newPrice)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              [
                                Formatters.dateTime(entry.changedAt),
                                if ((entry.changedByName ?? '')
                                    .trim()
                                    .isNotEmpty)
                                  entry.changedByName!.trim(),
                              ].join('  •  '),
                              style: const TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
