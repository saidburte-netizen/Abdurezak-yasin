import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../data/category_repository.dart';
import '../domain/category.dart';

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
            'Products in this category stay in the system, but cashiers will '
            'not see them while the category is disabled.',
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    return AdminShell(
      currentPath: '/admin/categories',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Categories',
              subtitle:
                  'Groups for your products, such as bread, cake and others.',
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
                  message: 'Add a category before you add products.',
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
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final category = list[index];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.category_outlined,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      category.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    StatusBadge(
                                      label: category.isActive
                                          ? 'Active'
                                          : 'Disabled',
                                      color: category.isActive
                                          ? AppColors.success
                                          : AppColors.textMuted,
                                    ),
                                    Text(
                                      'Order ${category.sortOrder}',
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit category',
                                onPressed: () => _edit(context, ref, category),
                                icon: const Icon(Icons.edit_outlined),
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
