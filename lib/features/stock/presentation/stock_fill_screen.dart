import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/data/category_repository.dart';
import '../../categories/domain/category.dart';
import '../../products/data/product_repository.dart';
import '../../products/domain/product.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../sales/domain/money.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';
import '../data/stock_repository.dart';
import '../domain/stock.dart';
import 'daily_stock_view.dart';

class _StockDraft {
  _StockDraft(this.tag, String initial)
    : qty = TextEditingController(text: initial);

  final Product tag;
  final TextEditingController qty;
}

/// Add stock for a cashier (own shop) or an admin (any shop): choose a
/// category, choose a price tag, enter the quantity received, add several
/// lines, edit or remove them, then save.
class StockFillScreen extends ConsumerStatefulWidget {
  const StockFillScreen({super.key, this.adminMode = false});

  final bool adminMode;

  @override
  ConsumerState<StockFillScreen> createState() => _StockFillScreenState();
}

class _StockFillScreenState extends ConsumerState<StockFillScreen> {
  final List<_StockDraft> _lines = [];
  final TextEditingController _note = TextEditingController();
  String? _shopId;
  String? _categoryId;
  bool _saving = false;

  @override
  void dispose() {
    for (final line in _lines) {
      line.qty.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.adminMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final shops = ref.read(shopsProvider).value ?? const <Shop>[];
        if (mounted && _shopId == null && shops.isNotEmpty) {
          setState(() => _shopId = shops.first.id);
        }
      });
    }
  }

  void _addLine(Product tag) {
    final index = _lines.indexWhere((l) => l.tag.id == tag.id);
    if (index >= 0) {
      final current = Qty.tryParseMilli(_lines[index].qty.text) ?? 0;
      _lines[index].qty.text = Qty.milliToText(current + 1000);
    } else {
      _lines.add(_StockDraft(tag, '1'));
    }
    setState(() {});
  }

  void _removeLine(int index) {
    setState(() {
      final removed = _lines.removeAt(index);
      removed.qty.dispose();
    });
  }

  Future<void> _save(String shopId) async {
    if (_saving) return;
    final lines = <Map<String, String>>[];
    for (final line in _lines) {
      final milli = Qty.tryParseMilli(line.qty.text);
      if (milli == null || milli <= 0) {
        showAppSnackBar(
          context,
          'Enter a received quantity more than zero for ${line.tag.name}.',
          error: true,
        );
        return;
      }
      lines.add({
        'product_id': line.tag.id,
        'quantity': Qty.milliToText(milli),
      });
    }
    if (lines.isEmpty) {
      showAppSnackBar(
        context,
        'Add at least one price tag line before you save.',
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
      for (final line in _lines) {
        line.qty.dispose();
      }
      _lines.clear();
      _note.clear();
      ref.invalidate(shopStockProvider(shopId));
      ref.invalidate(dayStockProvider);
      ref.invalidate(stockMovementsProvider);
      ref.invalidate(saleCatalogProvider);
      ref.invalidate(saleCatalogForShopProvider);
      if (mounted) {
        showAppSnackBar(
          context,
          'Stock saved. ${lines.length} price tag line(s) added.',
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
    final shellPath = widget.adminMode ? '/admin/stock' : '/cashier/stock';
    final shopId = widget.adminMode ? _shopId : profile?.shopId;

    Widget body;
    if (!widget.adminMode && profile?.shopId == null) {
      body = const EmptyView(
        icon: Icons.storefront_outlined,
        title: 'No shop assigned',
        message: 'Ask your admin to assign your shop.',
      );
    } else if (!widget.adminMode && !(profile?.canFillStock ?? false)) {
      body = const EmptyView(
        icon: Icons.lock_outline,
        title: 'Stock filling is not allowed',
        message:
            'Your admin has not given you permission to fill stock. '
            'Ask your admin if you need it.',
      );
    } else if (shopId == null || shopId.isEmpty) {
      body = EmptyView(
        icon: Icons.storefront_outlined,
        title: 'No shops yet',
        message: 'Add a shop first, then add stock for it.',
        action: FilledButton.icon(
          onPressed: () => context.go('/admin/shops'),
          icon: const Icon(Icons.add),
          label: const Text('Add shop'),
        ),
      );
    } else {
      body = _buildEditor(context, shopId);
    }

    final content = SingleChildScrollView(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Add stock',
            subtitle:
                'Choose a category and a price tag, enter the number received, '
                'and add more lines if you need them.',
          ),
          if (widget.adminMode) ...[
            _ShopPicker(
              selected: _shopId,
              onChanged: (value) {
                setState(() {
                  _shopId = value;
                  for (final line in _lines) {
                    line.qty.dispose();
                  }
                  _lines.clear();
                });
              },
            ),
            const SizedBox(height: 12),
          ] else ...[
            const CashierStockTabs(selected: 0),
            const SizedBox(height: 12),
          ],
          body,
        ],
      ),
    );

    return widget.adminMode
        ? AdminShell(currentPath: shellPath, child: content)
        : CashierShell(currentPath: shellPath, child: content);
  }

  Widget _buildEditor(BuildContext context, String shopId) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final tagsAsync = ref.watch(productsProvider);
    final stockAsync = ref.watch(shopStockProvider(shopId));

    return AsyncValueView<List<Category>>(
      value: categoriesAsync,
      onRetry: () => ref.invalidate(categoriesProvider),
      isEmpty: (list) => list.isEmpty,
      emptyBuilder: (context) => EmptyView(
        icon: Icons.category_outlined,
        title: 'No categories yet',
        message: widget.adminMode
            ? 'Add a category, then add price tags to it.'
            : 'Ask your admin to add categories and price tags first.',
        action: widget.adminMode
            ? FilledButton.icon(
                onPressed: () => context.go('/admin/categories'),
                icon: const Icon(Icons.add),
                label: const Text('Add category'),
              )
            : OutlinedButton.icon(
                onPressed: () => ref.invalidate(categoriesProvider),
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
      ),
      builder: (context, categories) {
        final active = categories.where((c) => c.isActive).toList();
        final selectedCategory =
            active.where((c) => c.id == _categoryId).firstOrNull ??
            active.firstOrNull;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AsyncValueView<List<Product>>(
              value: tagsAsync,
              onRetry: () => ref.invalidate(productsProvider),
              isEmpty: (list) => list.where((p) => p.isActive).isEmpty,
              emptyBuilder: (context) => EmptyView(
                icon: Icons.sell_outlined,
                title: 'No price tags yet',
                message: widget.adminMode
                    ? 'Add a price tag to a category first.'
                    : 'Ask your admin to add price tags to each category.',
                action: widget.adminMode
                    ? FilledButton.icon(
                        onPressed: () => context.go('/admin/categories'),
                        icon: const Icon(Icons.add),
                        label: const Text('Add price tag'),
                      )
                    : null,
              ),
              builder: (context, tags) {
                final activeTags = tags.where((p) => p.isActive).toList();
                final stockByTag = <String, num>{
                  for (final s in stockAsync.value ?? const <StockLine>[])
                    s.productId: s.remaining,
                };
                final inCategory =
                    selectedCategory == null
                          ? activeTags
                          : activeTags
                                .where(
                                  (t) => t.categoryId == selectedCategory.id,
                                )
                                .toList()
                      ..sort((a, b) => a.price.compareTo(b.price));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final c in active)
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
                    const SizedBox(height: 12),
                    if (inCategory.isEmpty)
                      EmptyView(
                        icon: Icons.sell_outlined,
                        title: 'No price tags in this category',
                        message: widget.adminMode
                            ? 'Add a price tag to this category first.'
                            : 'Ask your admin to add a price tag first.',
                        action: widget.adminMode
                            ? FilledButton.icon(
                                onPressed: () =>
                                    context.go('/admin/categories'),
                                icon: const Icon(Icons.add),
                                label: const Text('Add price tag'),
                              )
                            : null,
                      )
                    else
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final columns = constraints.maxWidth >= 700 ? 3 : 2;
                          final width =
                              (constraints.maxWidth - 10 * (columns - 1)) /
                              columns;
                          return Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final tag in inCategory)
                                SizedBox(
                                  width: width,
                                  child: _PriceTagTile(
                                    tag: tag,
                                    remaining: stockByTag[tag.id] ?? 0,
                                    onTap: () => _addLine(tag),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.playlist_add_check,
                                  color: AppColors.accent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Received lines (${_lines.length})',
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                if (_lines.isNotEmpty)
                                  TextButton(
                                    onPressed: _saving
                                        ? null
                                        : () => setState(() {
                                            for (final l in _lines) {
                                              l.qty.dispose();
                                            }
                                            _lines.clear();
                                          }),
                                    child: const Text('Clear'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            if (_lines.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                  'Tap a price tag above to add a line. '
                                  'Edit the number received before you save.',
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                              )
                            else
                              for (var i = 0; i < _lines.length; i++)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _lines[i].tag.name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              '${_lines[i].tag.categoryName ?? ''}'
                                              '  •  '
                                              '${Formatters.money(_lines[i].tag.price)}'
                                              ' / ${_lines[i].tag.unit}',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      SizedBox(
                                        width: 104,
                                        child: TextField(
                                          key: Key('stock_qty_$i'),
                                          controller: _lines[i].qty,
                                          keyboardType:
                                              const TextInputType.numberWithOptions(
                                                decimal: true,
                                              ),
                                          textAlign: TextAlign.center,
                                          decoration: InputDecoration(
                                            labelText: 'Received',
                                            suffixText: _lines[i].tag.unit,
                                            isDense: true,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Remove line',
                                        onPressed: _saving
                                            ? null
                                            : () => _removeLine(i),
                                        icon: const Icon(
                                          Icons.close,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            const SizedBox(height: 8),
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
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _saving || _lines.isEmpty
                                  ? null
                                  : () => _save(shopId),
                              icon: _saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.save_outlined),
                              label: Text(
                                _saving
                                    ? 'Saving...'
                                    : 'Save received stock'
                                          '${_lines.isEmpty ? '' : ' (${_lines.length})'}',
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
      },
    );
  }
}

class _ShopPicker extends ConsumerWidget {
  const _ShopPicker({required this.selected, required this.onChanged});

  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider);
    return shops.when(
      data: (list) {
        final active = list.where((s) => s.isActive).toList();
        return DropdownButtonFormField<String>(
          initialValue: active.any((s) => s.id == selected)
              ? selected
              : (active.isNotEmpty ? active.first.id : null),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Shop',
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

class _PriceTagTile extends StatelessWidget {
  const _PriceTagTile({
    required this.tag,
    required this.remaining,
    required this.onTap,
  });

  final Product tag;
  final num remaining;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final out = remaining <= 0;
    final low = !out && remaining <= tag.lowStockLevel;
    final color = out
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
              Text(
                tag.categoryName ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                tag.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      Formatters.money(tag.price),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.add,
                      color: AppColors.primary,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                out
                    ? 'No stock left'
                    : 'Left: ${Formatters.quantity(remaining)} ${tag.unit}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
