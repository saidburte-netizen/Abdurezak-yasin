import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../categories/data/category_repository.dart';
import '../../categories/domain/category.dart';
import '../data/product_repository.dart';
import '../domain/product.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _categoryId;
  String? _statusFilter; // null = all, 'active', 'inactive'

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openForm({String? productId}) async {
    final imageFailed = await context.push<bool>(
      productId == null ? '/admin/products/new' : '/admin/products/$productId',
    );
    if (!mounted) return;
    if (imageFailed == true) {
      showAppSnackBar(
        context,
        'Product saved, but the image did not upload. Edit it to try again.',
        error: true,
      );
    } else if (imageFailed == false) {
      showAppSnackBar(
        context,
        productId == null ? 'Product added.' : 'Product updated.',
      );
    }
  }

  Future<void> _toggle(Product product) async {
    final repo = ref.read(productRepositoryProvider);
    final activate = !product.isActive;
    if (!activate) {
      final ok = await showConfirmDialog(
        context,
        title: 'Disable ${product.name}?',
        message:
            'Cashiers will not see this product while it is disabled. Past '
            'sales stay the same.',
        confirmLabel: 'Disable',
        destructive: true,
      );
      if (!ok) return;
    }
    try {
      await repo.setActive(product.id, activate);
      if (!mounted) return;
      ref.invalidate(productsProvider);
      showAppSnackBar(
        context,
        activate ? 'Product enabled.' : 'Product disabled.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  List<Product> _filter(List<Product> all) {
    final query = _query.trim().toLowerCase();
    return all.where((p) {
      if (_categoryId != null && p.categoryId != _categoryId) return false;
      if (_statusFilter == 'active' && !p.isActive) return false;
      if (_statusFilter == 'inactive' && p.isActive) return false;
      if (query.isNotEmpty && !p.name.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];

    return AdminShell(
      currentPath: '/admin/products',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Products',
              subtitle:
                  'Breads, cakes and other items with prices and stock levels.',
              actions: [
                FilledButton.icon(
                  onPressed: () => _openForm(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add product'),
                ),
              ],
            ),
            _FilterBar(
              searchController: _searchController,
              categories: categories,
              categoryId: _categoryId,
              statusFilter: _statusFilter,
              onQueryChanged: (value) => setState(() => _query = value),
              onCategoryChanged: (value) => setState(() => _categoryId = value),
              onStatusChanged: (value) => setState(() => _statusFilter = value),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: AsyncValueView<List<Product>>(
                value: products,
                onRetry: () => ref.invalidate(productsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.inventory_2_outlined,
                  title: 'No products yet',
                  message: 'Add a category first, then add your products.',
                  action: FilledButton.icon(
                    onPressed: () => _openForm(),
                    icon: const Icon(Icons.add),
                    label: const Text('Add product'),
                  ),
                ),
                builder: (context, list) {
                  final filtered = _filter(list);
                  if (filtered.isEmpty) {
                    return EmptyView(
                      icon: Icons.search_off,
                      title: 'No products match',
                      message: 'Clear the search or change the filters.',
                      action: OutlinedButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _categoryId = null;
                            _statusFilter = null;
                          });
                        },
                        child: const Text('Clear filters'),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final product = filtered[index];
                      return _ProductCard(
                        product: product,
                        onTap: () => _openForm(productId: product.id),
                        onToggle: () => _toggle(product),
                      );
                    },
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

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.searchController,
    required this.categories,
    required this.categoryId,
    required this.statusFilter,
    required this.onQueryChanged,
    required this.onCategoryChanged,
    required this.onStatusChanged,
  });

  final TextEditingController searchController;
  final List<Category> categories;
  final String? categoryId;
  final String? statusFilter;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String?> onCategoryChanged;
  final ValueChanged<String?> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    final categoryValue = categories.any((c) => c.id == categoryId)
        ? categoryId
        : null;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        SizedBox(
          width: 280,
          child: TextField(
            controller: searchController,
            onChanged: onQueryChanged,
            decoration: const InputDecoration(
              labelText: 'Search products',
              prefixIcon: Icon(Icons.search),
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          width: 200,
          child: DropdownButtonFormField<String?>(
            initialValue: categoryValue,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Category',
              isDense: true,
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('All categories'),
              ),
              for (final c in categories)
                DropdownMenuItem<String?>(
                  value: c.id,
                  child: Text(c.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: onCategoryChanged,
          ),
        ),
        SizedBox(
          width: 170,
          child: DropdownButtonFormField<String?>(
            initialValue: statusFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Status',
              isDense: true,
            ),
            items: const [
              DropdownMenuItem<String?>(value: null, child: Text('All')),
              DropdownMenuItem<String?>(value: 'active', child: Text('Active')),
              DropdownMenuItem<String?>(
                value: 'inactive',
                child: Text('Disabled'),
              ),
            ],
            onChanged: onStatusChanged,
          ),
        ),
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.onTap,
    required this.onToggle,
  });

  final Product product;
  final VoidCallback onTap;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = product.imageUrl;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: imageUrl != null && imageUrl.isNotEmpty
                      ? Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const _ImagePlaceholder(),
                        )
                      : const _ImagePlaceholder(),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(product.name, style: theme.textTheme.titleMedium),
                        StatusBadge(
                          label: product.isActive ? 'Active' : 'Disabled',
                          color: product.isActive
                              ? AppColors.success
                              : AppColors.textMuted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${product.categoryName ?? 'No category'}  •  '
                      '${Formatters.money(product.price)} / ${product.unit}',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Low stock alert at ${Formatters.quantity(product.lowStockLevel)} ${product.unit}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: product.isActive
                    ? 'Disable product'
                    : 'Enable product',
                onPressed: onToggle,
                icon: Icon(
                  product.isActive ? Icons.block : Icons.check_circle_outline,
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFEAF2FD),
      child: Icon(Icons.bakery_dining, color: AppColors.primary, size: 28),
    );
  }
}
