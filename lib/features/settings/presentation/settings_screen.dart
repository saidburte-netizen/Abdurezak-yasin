import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/settings_repository.dart';
import '../domain/shop_settings.dart';

/// Admin settings: brand, logo, address, phone, TIN, receipt footer and tax.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _brand = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _tin = TextEditingController();
  final _footer = TextEditingController();
  final _taxRate = TextEditingController();
  bool _taxEnabled = false;
  String? _logoUrl;
  Uint8List? _logoBytes;
  String _logoExt = 'png';
  bool _loaded = false;
  bool _saving = false;
  bool _uploadingLogo = false;
  bool _changingPassword = false;

  @override
  void dispose() {
    _brand.dispose();
    _address.dispose();
    _phone.dispose();
    _tin.dispose();
    _footer.dispose();
    _taxRate.dispose();
    super.dispose();
  }

  void _fill(ShopSettings s) {
    if (_loaded) return;
    _loaded = true;
    _brand.text = s.brandName;
    _address.text = s.address ?? '';
    _phone.text = s.phone ?? '';
    _tin.text = s.tin ?? '';
    _footer.text = s.receiptFooter;
    _taxEnabled = s.taxEnabled;
    _taxRate.text = s.taxRate == 0 ? '' : '${s.taxRate}';
    _logoUrl = s.logoUrl;
  }

  Future<void> _pickLogo() async {
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          _logoBytes = bytes;
          _logoExt = file.extension ?? 'png';
        });
      }
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not open the image picker.',
          error: true,
        );
      }
    }
  }

  Future<void> _save() async {
    final brand = _brand.text.trim();
    if (brand.isEmpty) {
      showAppSnackBar(context, 'Enter the brand name.', error: true);
      return;
    }
    final rateText = _taxRate.text.trim();
    final rate = rateText.isEmpty ? 0.0 : double.tryParse(rateText);
    if (rate == null || rate < 0 || rate > 100) {
      showAppSnackBar(
        context,
        'Tax rate must be between 0 and 100.',
        error: true,
      );
      return;
    }
    String? text(TextEditingController c) {
      final t = c.text.trim();
      return t.isEmpty ? null : t;
    }

    setState(() => _saving = true);
    final repo = ref.read(settingsRepositoryProvider);
    try {
      var logoUrl = _logoUrl;
      if (_logoBytes != null) {
        setState(() => _uploadingLogo = true);
        logoUrl = await repo.uploadLogo(
          bytes: _logoBytes!,
          extension: _logoExt,
        );
        if (mounted) {
          setState(() {
            _logoUrl = logoUrl;
            _logoBytes = null;
            _uploadingLogo = false;
          });
        }
      }
      final saved = await repo.update(
        ShopSettings(
          brandName: brand,
          logoUrl: logoUrl,
          address: text(_address),
          phone: text(_phone),
          tin: text(_tin),
          receiptFooter: _footer.text.trim().isEmpty
              ? ShopSettings.defaults.receiptFooter
              : _footer.text.trim(),
          currency: 'ETB',
          taxEnabled: _taxEnabled,
          taxRate: rate,
        ),
      );
      if (!mounted) return;
      ref.invalidate(shopSettingsProvider);
      setState(() => _loaded = false);
      _fill(saved);
      showAppSnackBar(context, 'Settings saved.');
    } catch (error) {
      if (mounted) {
        setState(() => _uploadingLogo = false);
        showAppSnackBar(
          context,
          'Could not save the settings: $error',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changePassword() async {
    final result = await showDialog<({String current, String next})>(
      context: context,
      builder: (_) => const _ChangePasswordDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _changingPassword = true);
    try {
      await ref
          .read(authRepositoryProvider)
          .changePassword(
            currentPassword: result.current,
            newPassword: result.next,
          );
      if (!mounted) return;
      showAppSnackBar(
        context,
        'Password changed. Use it the next time you sign in.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    } finally {
      if (mounted) setState(() => _changingPassword = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = ref.watch(shopSettingsProvider);
    return AdminShell(
      currentPath: '/admin/settings',
      child: SingleChildScrollView(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Settings',
              subtitle:
                  'Brand, logo, address, phone, TIN, receipt footer and tax. '
                  'These show on receipts and in the app.',
            ),
            AsyncValueView<ShopSettings>(
              value: settings,
              onRetry: () => ref.invalidate(shopSettingsProvider),
              loadingLabel: 'Loading settings...',
              builder: (context, data) {
                _fill(data);
                final busy = _saving || _uploadingLogo;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Brand', style: theme.textTheme.titleMedium),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('settings_brand'),
                              controller: _brand,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Brand name',
                                prefixIcon: Icon(
                                  Icons.store_mall_directory_outlined,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Container(
                                  width: 72,
                                  height: 72,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: AppColors.primarySoft,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: _logoBytes != null
                                      ? Image.memory(
                                          _logoBytes!,
                                          fit: BoxFit.cover,
                                        )
                                      : _logoUrl != null && _logoUrl!.isNotEmpty
                                      ? Image.network(
                                          _logoUrl!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => const Icon(
                                            Icons.bakery_dining,
                                            color: AppColors.primary,
                                            size: 32,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.bakery_dining,
                                          color: AppColors.primary,
                                          size: 32,
                                        ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      OutlinedButton.icon(
                                        key: const Key('settings_logo_upload'),
                                        onPressed: busy ? null : _pickLogo,
                                        icon: const Icon(Icons.upload_outlined),
                                        label: Text(
                                          _logoBytes == null
                                              ? 'Upload logo'
                                              : 'Logo ready to upload',
                                        ),
                                      ),
                                      if (_logoUrl != null &&
                                          _logoBytes == null) ...[
                                        const SizedBox(height: 4),
                                        TextButton(
                                          onPressed: busy
                                              ? null
                                              : () => setState(
                                                  () => _logoUrl = null,
                                                ),
                                          child: const Text('Remove logo'),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'The logo is saved in the public branding bucket.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Receipt details',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('settings_address'),
                              controller: _address,
                              decoration: const InputDecoration(
                                labelText: 'Address',
                                prefixIcon: Icon(Icons.location_on_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('settings_phone'),
                              controller: _phone,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Phone',
                                prefixIcon: Icon(Icons.phone_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('settings_tin'),
                              controller: _tin,
                              decoration: const InputDecoration(
                                labelText: 'TIN',
                                prefixIcon: Icon(Icons.badge_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const Key('settings_footer'),
                              controller: _footer,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Receipt footer',
                                prefixIcon: Icon(Icons.notes_outlined),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Tax', style: theme.textTheme.titleMedium),
                            const SizedBox(height: 4),
                            SwitchListTile(
                              key: const Key('settings_tax_enabled'),
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Add tax to sales'),
                              subtitle: const Text(
                                'When on, tax is added on top of the subtotal.',
                              ),
                              value: _taxEnabled,
                              onChanged: (value) =>
                                  setState(() => _taxEnabled = value),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              key: const Key('settings_tax_rate'),
                              controller: _taxRate,
                              enabled: _taxEnabled,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Tax rate (%)',
                                prefixIcon: Icon(Icons.percent),
                                helperText: 'For example 15 for 15%.',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Login password',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Change the password you use to sign in to this '
                              'admin account.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                key: const Key('settings_change_password'),
                                onPressed: busy || _changingPassword
                                    ? null
                                    : _changePassword,
                                icon: const Icon(Icons.lock_reset_outlined),
                                label: Text(
                                  _changingPassword
                                      ? 'Changing password...'
                                      : 'Change password',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('settings_save'),
                      onPressed: busy ? null : _save,
                      icon: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(busy ? 'Saving...' : 'Save settings'),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop((current: _current.text, next: _next.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change password'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const Key('password_current'),
                  controller: _current,
                  autofocus: true,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Current password',
                  ),
                  validator: (value) {
                    if ((value ?? '').isEmpty) {
                      return 'Enter the current password.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('password_new'),
                  controller: _next,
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
                  key: const Key('password_confirm'),
                  controller: _confirm,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Repeat new password',
                  ),
                  validator: (value) {
                    if ((value ?? '').isEmpty) {
                      return 'Repeat the new password.';
                    }
                    if (value != _next.text) {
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
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('password_save'),
          onPressed: _submit,
          child: const Text('Change password'),
        ),
      ],
    );
  }
}
