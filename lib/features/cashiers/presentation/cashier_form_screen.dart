import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';
import '../data/cashier_repository.dart';

class CashierFormScreen extends ConsumerWidget {
  const CashierFormScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(shopsProvider);
    return AdminShell(
      currentPath: '/admin/cashiers',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Add cashier',
              subtitle:
                  'The cashier signs in with this email and password. You can '
                  'change these later.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back'),
                ),
              ],
            ),
            AsyncValueView<List<Shop>>(
              value: shops,
              onRetry: () => ref.invalidate(shopsProvider),
              builder: (context, list) {
                final activeShops = list.where((s) => s.isActive).toList();
                if (activeShops.isEmpty) {
                  return EmptyView(
                    icon: Icons.storefront_outlined,
                    title: 'Add a shop first',
                    message:
                        'Every cashier belongs to one shop. Add an active shop '
                        'before you create a cashier.',
                    action: FilledButton.icon(
                      onPressed: () => context.go('/admin/shops'),
                      icon: const Icon(Icons.storefront_outlined),
                      label: const Text('Go to shops'),
                    ),
                  );
                }
                return _CashierCreateForm(shops: activeShops);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _CashierCreateForm extends ConsumerStatefulWidget {
  const _CashierCreateForm({required this.shops});

  final List<Shop> shops;

  @override
  ConsumerState<_CashierCreateForm> createState() => _CashierCreateFormState();
}

class _CashierCreateFormState extends ConsumerState<_CashierCreateForm> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _shopId;
  bool _canDiscount = false;
  bool _canReprint = false;
  bool _canFillStock = false;
  bool _obscure = true;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final shopId = _shopId;
    if (shopId == null) {
      setState(() => _error = 'Choose a shop for this cashier.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await ref
          .read(cashierRepositoryProvider)
          .createCashier(
            CreateCashierInput(
              fullName: _name.text,
              email: _email.text,
              password: _password.text,
              shopId: shopId,
              canDiscount: _canDiscount,
              canReprint: _canReprint,
              canFillStock: _canFillStock,
            ),
          );
      ref.invalidate(cashiersProvider);
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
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
                    Text('Account', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _name,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Full name'),
                      validator: (v) =>
                          Validators.requiredText(v, 'the full name'),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: Validators.email,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _password,
                      obscureText: _obscure,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText:
                            'At least 8 characters. Share it with the cashier.',
                        suffixIcon: IconButton(
                          tooltip: _obscure ? 'Show password' : 'Hide password',
                          onPressed: () => setState(() => _obscure = !_obscure),
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: Validators.password,
                      onFieldSubmitted: (_) => _save(),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: _shopId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Shop'),
                      items: [
                        for (final shop in widget.shops)
                          DropdownMenuItem(
                            value: shop.id,
                            child: Text(shop.name),
                          ),
                      ],
                      onChanged: (value) => setState(() => _shopId = value),
                      validator: (value) =>
                          value == null ? 'Choose a shop.' : null,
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
                    Text('Permissions', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'You can change these at any time.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Give discounts'),
                      subtitle: const Text('Can reduce the price on a sale.'),
                      value: _canDiscount,
                      onChanged: (v) => setState(() => _canDiscount = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Reprint receipts'),
                      subtitle: const Text(
                        'Can print a copy of a past receipt.',
                      ),
                      value: _canReprint,
                      onChanged: (v) => setState(() => _canReprint = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Fill stock'),
                      subtitle: const Text(
                        'Can add received quantities for their shop.',
                      ),
                      value: _canFillStock,
                      onChanged: (v) => setState(() => _canFillStock = v),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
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
            ],
            const SizedBox(height: 20),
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
                    : const Icon(Icons.person_add_alt),
                label: Text(_saving ? 'Creating...' : 'Create cashier'),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
