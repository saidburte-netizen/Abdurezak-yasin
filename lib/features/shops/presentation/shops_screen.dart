import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../data/shop_repository.dart';
import '../domain/shop.dart';

class ShopsScreen extends ConsumerWidget {
  const ShopsScreen({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(shopRepositoryProvider);
    final input = await showDialog<ShopInput>(
      context: context,
      builder: (_) => const _ShopFormDialog(),
    );
    if (input == null) return;
    try {
      await repo.create(input);
      if (!context.mounted) return;
      ref.invalidate(shopsProvider);
      showAppSnackBar(context, 'Shop added.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Shop shop) async {
    final repo = ref.read(shopRepositoryProvider);
    final input = await showDialog<ShopInput>(
      context: context,
      builder: (_) => _ShopFormDialog(shop: shop),
    );
    if (input == null) return;
    try {
      await repo.update(shop.id, input);
      if (!context.mounted) return;
      ref.invalidate(shopsProvider);
      showAppSnackBar(context, 'Shop updated.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Shop shop) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${shop.name}?',
      message:
          'This shop leaves lists and selection. Old receipts keep the shop '
          'name. It stays in History and can be restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref.read(shopRepositoryProvider).deleteShop(shop.id, reason);
      if (!context.mounted) return;
      ref.invalidate(shopsProvider);
      showAppSnackBar(
        context,
        'Shop deleted. You can restore it from History.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, Shop shop) async {
    final repo = ref.read(shopRepositoryProvider);
    final activate = !shop.isActive;
    if (!activate) {
      final ok = await showConfirmDialog(
        context,
        title: 'Disable ${shop.name}?',
        message:
            'Cashiers of this shop cannot sign in to a disabled shop. You can '
            'enable it again later.',
        confirmLabel: 'Disable',
        destructive: true,
      );
      if (!ok) return;
    }
    try {
      await repo.setActive(shop.id, activate);
      if (!context.mounted) return;
      ref.invalidate(shopsProvider);
      showAppSnackBar(context, activate ? 'Shop enabled.' : 'Shop disabled.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider);
    return AdminShell(
      currentPath: '/admin/shops',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Shops',
              subtitle: 'Branches of Alfiya. Each cashier belongs to one shop.',
              actions: [
                FilledButton.icon(
                  onPressed: () => _add(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('Add shop'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<Shop>>(
                value: shops,
                onRetry: () => ref.invalidate(shopsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.storefront_outlined,
                  title: 'No shops yet',
                  message: 'Add your first shop or branch to get started.',
                  action: FilledButton.icon(
                    onPressed: () => _add(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('Add shop'),
                  ),
                ),
                builder: (context, list) {
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final shop = list[index];
                      return _ShopCard(
                        shop: shop,
                        onEdit: () => _edit(context, ref, shop),
                        onDelete: () => _delete(context, ref, shop),
                        onToggle: () => _toggle(context, ref, shop),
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

class _ShopCard extends StatelessWidget {
  const _ShopCard({
    required this.shop,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
  });

  final Shop shop;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF2FD),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.storefront, color: AppColors.primary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(shop.name, style: theme.textTheme.titleMedium),
                          StatusBadge(
                            label: shop.isActive ? 'Active' : 'Disabled',
                            color: shop.isActive
                                ? AppColors.success
                                : AppColors.textMuted,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if ((shop.address ?? '').trim().isNotEmpty)
                            shop.address!.trim(),
                          if ((shop.phone ?? '').trim().isNotEmpty)
                            shop.phone!.trim(),
                        ].join('  •  ').ifEmpty('No address or phone yet'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                RecordMenuButton(
                  menuKey: Key('shop_menu_${shop.id}'),
                  onEdit: onEdit,
                  onDelete: onDelete,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: onToggle,
                  icon: Icon(
                    shop.isActive ? Icons.block : Icons.check_circle_outline,
                    size: 18,
                  ),
                  label: Text(shop.isActive ? 'Disable' : 'Enable'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => trim().isEmpty ? fallback : this;
}

class _ShopFormDialog extends StatefulWidget {
  const _ShopFormDialog({this.shop});

  final Shop? shop;

  @override
  State<_ShopFormDialog> createState() => _ShopFormDialogState();
}

class _ShopFormDialogState extends State<_ShopFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.shop?.name ?? '');
    _address = TextEditingController(text: widget.shop?.address ?? '');
    _phone = TextEditingController(text: widget.shop?.phone ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    Navigator.of(context).pop(
      ShopInput(name: _name.text, address: _address.text, phone: _phone.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.shop != null;
    return AlertDialog(
      title: Text(editing ? 'Edit shop' : 'Add shop'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Shop name'),
                validator: (v) => Validators.requiredText(v, 'the shop name'),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _address,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Address (optional)',
                ),
                validator: (v) =>
                    Validators.optionalText(v, 'The address', max: 300),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Phone (optional)',
                ),
                validator: Validators.phone,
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
          child: Text(editing ? 'Save changes' : 'Add shop'),
        ),
      ],
    );
  }
}
