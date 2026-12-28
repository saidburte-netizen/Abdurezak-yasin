import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';
import '../data/cashier_repository.dart';

class CashierDetailScreen extends ConsumerWidget {
  const CashierDetailScreen({super.key, required this.cashierId});

  final String cashierId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cashier = ref.watch(cashierProvider(cashierId));
    final shops = ref.watch(shopsProvider);

    void retry() {
      ref.invalidate(cashierProvider(cashierId));
      ref.invalidate(shopsProvider);
    }

    Widget body;
    if (cashier.hasError) {
      body = ErrorView(failure: mapError(cashier.error!), onRetry: retry);
    } else if (shops.hasError) {
      body = ErrorView(failure: mapError(shops.error!), onRetry: retry);
    } else {
      final loaded = cashier.value;
      final shopList = shops.value;
      if (loaded == null || shopList == null) {
        body = const LoadingView();
      } else {
        body = _CashierDetail(cashier: loaded, shops: shopList);
      }
    }

    final name = cashier.value?.fullName;
    return AdminShell(
      currentPath: '/admin/cashiers',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: name ?? 'Cashier',
              subtitle: cashier.value?.email,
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

class _CashierDetail extends ConsumerStatefulWidget {
  const _CashierDetail({required this.cashier, required this.shops});

  final AppProfile cashier;
  final List<Shop> shops;

  @override
  ConsumerState<_CashierDetail> createState() => _CashierDetailState();
}

class _CashierDetailState extends ConsumerState<_CashierDetail> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  String? _shopId;
  bool _canDiscount = false;
  bool _canReprint = false;
  bool _canFillStock = false;
  bool _savingProfile = false;
  bool _changingAccess = false;
  bool _resetting = false;
  String? _error;

  AppProfile get _cashier => widget.cashier;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: _cashier.fullName);
    _shopId = _cashier.shopId;
    _canDiscount = _cashier.canDiscount;
    _canReprint = _cashier.canReprint;
    _canFillStock = _cashier.canFillStock;
  }

  @override
  void didUpdateWidget(covariant _CashierDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the form in sync after a successful save (the provider refetches).
    if (oldWidget.cashier.fullName != widget.cashier.fullName &&
        !_savingProfile) {
      _name.text = widget.cashier.fullName;
      _shopId = widget.cashier.shopId;
      _canDiscount = widget.cashier.canDiscount;
      _canReprint = widget.cashier.canReprint;
      _canFillStock = widget.cashier.canFillStock;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<Shop> get _shopChoices {
    final current = _cashier.shopId;
    return widget.shops.where((s) => s.isActive || s.id == current).toList();
  }

  Future<void> _saveProfile() async {
    if (_savingProfile) return;
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final shopId = _shopId;
    if (shopId == null) {
      setState(() => _error = 'Choose a shop for this cashier.');
      return;
    }
    setState(() {
      _savingProfile = true;
      _error = null;
    });
    try {
      await ref
          .read(cashierRepositoryProvider)
          .updateProfile(
            _cashier.id,
            fullName: _name.text,
            shopId: shopId,
            canDiscount: _canDiscount,
            canReprint: _canReprint,
            canFillStock: _canFillStock,
          );
      ref.invalidate(cashierProvider(_cashier.id));
      ref.invalidate(cashiersProvider);
      if (!mounted) return;
      showAppSnackBar(context, 'Cashier updated.');
    } catch (error) {
      if (mounted) setState(() => _error = mapError(error).message);
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _toggleActive() async {
    if (_changingAccess) return;
    final activate = !_cashier.isActive;
    if (!activate) {
      final ok = await showConfirmDialog(
        context,
        title: 'Disable ${_cashier.fullName}?',
        message:
            'The cashier is signed out and cannot sign in again until you '
            'enable the account. Their sales history stays the same.',
        confirmLabel: 'Disable account',
        destructive: true,
      );
      if (!ok) return;
    }
    setState(() {
      _changingAccess = true;
      _error = null;
    });
    try {
      await ref
          .read(cashierRepositoryProvider)
          .setActive(_cashier.id, activate);
      ref.invalidate(cashierProvider(_cashier.id));
      ref.invalidate(cashiersProvider);
      if (!mounted) return;
      showAppSnackBar(
        context,
        activate
            ? 'Account enabled.'
            : 'Account disabled. The cashier is blocked.',
      );
    } catch (error) {
      if (mounted) setState(() => _error = mapError(error).message);
    } finally {
      if (mounted) setState(() => _changingAccess = false);
    }
  }

  Future<void> _resetPassword() async {
    if (_resetting) return;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _ResetPasswordDialog(),
    );
    if (password == null || !mounted) return;
    setState(() {
      _resetting = true;
      _error = null;
    });
    try {
      await ref
          .read(cashierRepositoryProvider)
          .resetPassword(_cashier.id, password);
      if (!mounted) return;
      showAppSnackBar(
        context,
        'Password reset. Give the new password to the cashier.',
      );
    } catch (error) {
      if (mounted) setState(() => _error = mapError(error).message);
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _shopChoices;
    final shopValue = choices.any((s) => s.id == _shopId) ? _shopId : null;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Profile and permissions',
                      style: theme.textTheme.titleMedium,
                    ),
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
                      initialValue: _cashier.email,
                      enabled: false,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        helperText: 'The email cannot be changed here.',
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(
                        'shop-${shopValue ?? ''}-${choices.length}',
                      ),
                      initialValue: shopValue,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Shop'),
                      items: [
                        for (final shop in choices)
                          DropdownMenuItem(
                            value: shop.id,
                            child: Text(
                              shop.isActive
                                  ? shop.name
                                  : '${shop.name} (disabled)',
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() => _shopId = value),
                      validator: (value) =>
                          value == null ? 'Choose a shop.' : null,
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
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: _savingProfile ? null : _saveProfile,
                        icon: _savingProfile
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
                          _savingProfile ? 'Saving...' : 'Save changes',
                        ),
                      ),
                    ),
                  ],
                ),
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Account access',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      StatusBadge(
                        label: _cashier.isActive ? 'Active' : 'Disabled',
                        color: _cashier.isActive
                            ? AppColors.success
                            : AppColors.textMuted,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _cashier.isActive
                        ? 'The cashier can sign in and work in their shop.'
                        : 'The cashier is blocked now. Sales records are kept.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _changingAccess ? null : _toggleActive,
                    style: _cashier.isActive
                        ? OutlinedButton.styleFrom(
                            foregroundColor: AppColors.danger,
                          )
                        : null,
                    icon: Icon(
                      _cashier.isActive
                          ? Icons.block
                          : Icons.check_circle_outline,
                    ),
                    label: Text(
                      _cashier.isActive ? 'Disable account' : 'Enable account',
                    ),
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
                  Text('Password', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    'Set a new password when the cashier forgets it. Share the '
                    'new password with the cashier yourself.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _resetting ? null : _resetPassword,
                    icon: const Icon(Icons.key_outlined),
                    label: Text(_resetting ? 'Resetting...' : 'Reset password'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog();

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reset password'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _password,
                autofocus: true,
                obscureText: _obscure,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'New password',
                  helperText: 'At least 8 characters.',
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
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _confirm,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Repeat new password',
                ),
                validator: (value) {
                  if ((value ?? '').isEmpty) return 'Repeat the new password.';
                  if (value != _password.text) {
                    return 'The passwords do not match.';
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
        FilledButton(onPressed: _submit, child: const Text('Reset password')),
      ],
    );
  }
}
