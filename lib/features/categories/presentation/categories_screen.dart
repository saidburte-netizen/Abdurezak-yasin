import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../products/data/product_repository.dart';
import '../../products/domain/product.dart';
import '../data/category_repository.dart';
import '../domain/category.dart';

/// Categories with their price tags. Each category holds price tags such as
/// "Bread 20 ETB" and "Bread 50 ETB". The products table stores them
/// internally; the app shows them as price tags.
class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(categoryRepositoryProvider);
    final input = await showDialog<CategoryInput>(
      context: context,
      builder: (_) => const _CategoryFormDialog(),
    );
    if (input == null) return;
    try {
      await repo.create(input);
      if (!context.mounted) return;
      ref.invalidate(categoriesProvider);
      showAppSnackBar(context, 'Category added.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    Category category,
  ) async {
    final repo = ref.read(categoryRepositoryProvider);
    final input = await showDialog<CategoryInput>(
      context: context,
      builder: (_) => _CategoryFormDialog(category: category),
    );
    if (input == null) return;
    try {
      await repo.update(category.id, input);
      if (!context.mounted) return;
      ref.invalidate(categoriesProvider);
      showAppSnackBar(context, 'Category updated.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _deleteCategory(
    BuildContext context,
    WidgetRef ref,
    Category category,
  ) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${category.name}?',
      message:
          'This category leaves lists and selection. Old receipts keep the '
          'category name. It stays in History and can be restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref
          .read(categoryRepositoryProvider)
          .deleteCategory(category.id, reason);
      if (!context.mounted) return;
      ref.invalidate(categoriesProvider);
      ref.invalidate(productsProvider);
      showAppSnackBar(
        context,
        'Category deleted. You can restore it from History.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _deletePriceTag(
    BuildContext context,
    WidgetRef ref,
    Product tag,
  ) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${tag.name}?',
      message:
          'This price tag leaves selection. Old receipts keep its name. It '
          'stays in History and can be restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref.read(productRepositoryProvider).deleteProduct(tag.id, reason);
      if (!context.mounted) return;
      ref.invalidate(productsProvider);
      showAppSnackBar(
        context,
        'Price tag deleted. You can restore it from History.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    Category category,
  ) async {
    final repo = ref.read(categoryRepositoryProvider);
    final activate = !category.isActive;
    if (!activate) {
      final ok = await showConfirmDialog(
        context,
        title: 'Disable ${category.name}?',
        message:
            'Price tags in this category stay in the system, but cashiers '
            'will not see them while the category is disabled.',
        confirmLabel: 'Disable',
        destructive: true,
      );
      if (!ok) return;
    }
    try {
      await repo.setActive(category.id, activate);
      if (!context.mounted) return;
      ref.invalidate(categoriesProvider);
      showAppSnackBar(
        context,
        activate ? 'Category enabled.' : 'Category disabled.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _addPriceTag(
    BuildContext context,
    WidgetRef ref,
    Category category,
    List<Product> existing,
  ) async {
    final input = await showDialog<_PriceTagInput>(
      context: context,
      builder: (_) => _PriceTagDialog(categoryName: category.name),
    );
    if (input == null) return;
    final label = priceTagLabel(
      categoryName: category.name,
      price: input.price,
    );
    if (existing.any((t) => t.name.toLowerCase() == label.toLowerCase())) {
      if (context.mounted) {
        showAppSnackBar(
          context,
          '$label already exists in ${category.name}. Edit it instead.',
          error: true,
        );
      }
      return;
    }
    try {
      await ref
          .read(productRepositoryProvider)
          .create(
            ProductInput(
              categoryId: category.id,
              name: label,
              price: input.price.toStringAsFixed(2),
              unit: input.unit,
              imageUrl: null,
              lowStockLevel: '2.000',
              isActive: true,
            ),
          );
      if (!context.mounted) return;
      ref.invalidate(productsProvider);
      showAppSnackBar(context, 'Price tag $label added.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _editPriceTag(
    BuildContext context,
    WidgetRef ref,
    Category category,
    Product tag,
  ) async {
    final input = await showDialog<_PriceTagInput>(
      context: context,
      builder: (_) => _PriceTagDialog(categoryName: category.name, tag: tag),
    );
    if (input == null) return;
    final label = priceTagLabel(
      categoryName: category.name,
      price: input.price,
    );
    try {
      await ref
          .read(productRepositoryProvider)
          .update(
            tag.id,
            ProductInput(
              categoryId: category.id,
              name: label,
              price: input.price.toStringAsFixed(2),
              unit: input.unit,
              imageUrl: tag.imageUrl,
              lowStockLevel: '2.000',
              isActive: input.isActive,
            ),
          );
      if (!context.mounted) return;
      ref.invalidate(productsProvider);
      showAppSnackBar(context, 'Price tag $label updated.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _togglePriceTag(
    BuildContext context,
    WidgetRef ref,
    Product tag,
  ) async {
    try {
      await ref
          .read(productRepositoryProvider)
          .setActive(tag.id, !tag.isActive);
      if (!context.mounted) return;
      ref.invalidate(productsProvider);
      showAppSnackBar(
        context,
        tag.isActive ? '${tag.name} disabled.' : '${tag.name} enabled.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    final tagsAsync = ref.watch(productsProvider);
    final tags = tagsAsync.value ?? const <Product>[];

    return AdminShell(
      currentPath: '/admin/categories',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Categories & price tags',
              subtitle:
                  'Each category has price tags, for example Bread 20 ETB '
                  'and Bread 50 ETB. Stock is kept per shop and price tag.',
              actions: [
                FilledButton.icon(
                  onPressed: () => _add(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('Add category'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<Category>>(
                value: categories,
                onRetry: () => ref.invalidate(categoriesProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.category_outlined,
                  title: 'No categories yet',
                  message: 'Add a category, then add its price tags.',
                  action: FilledButton.icon(
                    onPressed: () => _add(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('Add category'),
                  ),
                ),
                builder: (context, list) {
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final category = list[index];
                      final categoryTags =
                          tags
                              .where((t) => t.categoryId == category.id)
                              .toList()
                            ..sort((a, b) => a.price.compareTo(b.price));
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 42,
                                    height: 42,
                                    decoration: BoxDecoration(
                                      color: category.isActive
                                          ? AppColors.primarySoft
                                          : AppColors.surfaceTint,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      Icons.category_outlined,
                                      color: category.isActive
                                          ? AppColors.primary
                                          : AppColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          category.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${categoryTags.length} price tag(s)'
                                          '  •  order ${category.sortOrder}',
                                          style: const TextStyle(
                                            color: AppColors.textMuted,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  StatusBadge(
                                    label: category.isActive
                                        ? 'Active'
                                        : 'Disabled',
                                    color: category.isActive
                                        ? AppColors.success
                                        : AppColors.textMuted,
                                  ),
                                  RecordMenuButton(
                                    menuKey: Key(
                                      'category_menu_${category.id}',
                                    ),
                                    onEdit: () => _edit(context, ref, category),
                                    onDelete: () =>
                                        _deleteCategory(context, ref, category),
                                  ),
                                  IconButton(
                                    tooltip: category.isActive
                                        ? 'Disable category'
                                        : 'Enable category',
                                    onPressed: () =>
                                        _toggle(context, ref, category),
                                    icon: Icon(
                                      category.isActive
                                          ? Icons.block
                                          : Icons.check_circle_outline,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              if (categoryTags.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'No price tags yet. Add one below.',
                                    style: TextStyle(
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                )
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final tag in categoryTags)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          InputChip(
                                            label: Text(tag.name),
                                            avatar: Icon(
                                              tag.isActive
                                                  ? Icons.sell_outlined
                                                  : Icons.block,
                                              size: 18,
                                              color: tag.isActive
                                                  ? AppColors.accent
                                                  : AppColors.textMuted,
                                            ),
                                            onPressed: () => _editPriceTag(
                                              context,
                                              ref,
                                              category,
                                              tag,
                                            ),
                                            onDeleted: () => _togglePriceTag(
                                              context,
                                              ref,
                                              tag,
                                            ),
                                            deleteButtonTooltipMessage:
                                                tag.isActive
                                                ? 'Disable price tag'
                                                : 'Enable price tag',
                                            deleteIcon: Icon(
                                              tag.isActive
                                                  ? Icons.remove_circle_outline
                                                  : Icons.add_circle_outline,
                                              size: 18,
                                            ),
                                          ),
                                          RecordMenuButton(
                                            menuKey: Key(
                                              'price_tag_menu_${tag.id}',
                                            ),
                                            onEdit: () => _editPriceTag(
                                              context,
                                              ref,
                                              category,
                                              tag,
                                            ),
                                            onDelete: () => _deletePriceTag(
                                              context,
                                              ref,
                                              tag,
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: () => _addPriceTag(
                                  context,
                                  ref,
                                  category,
                                  categoryTags,
                                ),
                                icon: const Icon(Icons.add),
                                label: Text(
                                  'Add price tag to ${category.name}',
                                ),
                              ),
                            ],
                          ),
                        ),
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

class _PriceTagInput {
  const _PriceTagInput({
    required this.price,
    required this.unit,
    this.isActive = true,
  });

  final num price;
  final String unit;
  final bool isActive;
}

class _PriceTagDialog extends StatefulWidget {
  const _PriceTagDialog({required this.categoryName, this.tag});

  final String categoryName;
  final Product? tag;

  @override
  State<_PriceTagDialog> createState() => _PriceTagDialogState();
}

class _PriceTagDialogState extends State<_PriceTagDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _price;
  late final TextEditingController _unit;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    final tag = widget.tag;
    _price = TextEditingController(
      text: tag == null
          ? ''
          : (tag.price == tag.price.roundToDouble()
                ? tag.price.toInt().toString()
                : tag.price.toString()),
    );
    _unit = TextEditingController(text: tag?.unit ?? 'piece');
    _active = tag?.isActive ?? true;
  }

  @override
  void dispose() {
    _price.dispose();
    _unit.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final price = num.parse(Validators.normalizeMoney(_price.text));
    Navigator.of(context).pop(
      _PriceTagInput(
        price: price,
        unit: _unit.text.trim().isEmpty ? 'piece' : _unit.text.trim(),
        isActive: _active,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.tag != null;
    return AlertDialog(
      title: Text(
        editing ? 'Edit price tag' : 'Add price tag to ${widget.categoryName}',
      ),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                editing
                    ? widget.tag!.name
                    : 'The label is made from the category and the price, '
                          'for example "${widget.categoryName} 20 ETB".',
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const Key('price_tag_price'),
                controller: _price,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Price (ETB)',
                  prefixText: 'ETB ',
                ),
                validator: (value) => Validators.money(value, allowZero: false),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _unit,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Unit',
                  hintText: 'piece, loaf, kg...',
                ),
                onFieldSubmitted: (_) => _submit(),
              ),
              if (editing) ...[
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active for sale'),
                  value: _active,
                  onChanged: (value) => setState(() => _active = value),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(editing ? 'Save price tag' : 'Add price tag'),
        ),
      ],
    );
  }
}

class _CategoryFormDialog extends StatefulWidget {
  const _CategoryFormDialog({this.category});

  final Category? category;

  @override
  State<_CategoryFormDialog> createState() => _CategoryFormDialogState();
}

class _CategoryFormDialogState extends State<_CategoryFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _sortOrder;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.category?.name ?? '');
    _sortOrder = TextEditingController(
      text: '${widget.category?.sortOrder ?? 0}',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _sortOrder.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      CategoryInput(
        name: _name.text,
        sortOrder: int.tryParse(_sortOrder.text.trim()) ?? 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.category != null;
    return AlertDialog(
      title: Text(editing ? 'Edit category' : 'Add category'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Category name',
                  hintText: 'Bread, Cake, Juice...',
                ),
                validator: (v) =>
                    Validators.requiredText(v, 'the category name'),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _sortOrder,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Display order',
                  helperText: 'Smaller numbers show first.',
                ),
                validator: (value) {
                  final text = (value ?? '').trim();
                  final number = int.tryParse(text);
                  if (number == null || number < 0 || number > 9999) {
                    return 'Enter a number from 0 to 9999.';
                  }
                  return null;
                },
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(editing ? 'Save changes' : 'Add category'),
        ),
      ],
    );
  }
}
