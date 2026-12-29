import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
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
