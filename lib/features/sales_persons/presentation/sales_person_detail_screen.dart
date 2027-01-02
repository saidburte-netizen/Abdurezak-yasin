import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/validation/validators.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../data/sales_person_repository.dart';
import '../domain/sales_person_activity.dart';

class SalesPersonDetailScreen extends ConsumerWidget {
  const SalesPersonDetailScreen({super.key, required this.salesPersonId});

  final String salesPersonId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final person = ref.watch(salesPersonProvider(salesPersonId));

    Widget body;
    if (person.hasError) {
      body = ErrorView(
        failure: mapError(person.error!),
        onRetry: () => ref.invalidate(salesPersonProvider(salesPersonId)),
      );
    } else if (person.value == null) {
      body = const LoadingView();
    } else {
      body = _SalesPersonDetail(person: person.value!);
    }

    return AdminShell(
      currentPath: '/admin/sales-persons',
      child: SingleChildScrollView(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: person.value?.fullName ?? 'Sales person',
              subtitle: person.value?.email,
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

class _SalesPersonDetail extends ConsumerStatefulWidget {
  const _SalesPersonDetail({required this.person});

  final AppProfile person;

  @override
  ConsumerState<_SalesPersonDetail> createState() => _SalesPersonDetailState();
}

class _SalesPersonDetailState extends ConsumerState<_SalesPersonDetail> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  bool _savingProfile = false;
  bool _changingAccess = false;
  bool _resetting = false;
  String? _error;

  AppProfile get _person => widget.person;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: _person.fullName);
  }

  @override
  void didUpdateWidget(covariant _SalesPersonDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.fullName != widget.person.fullName &&
        !_savingProfile) {
      _name.text = widget.person.fullName;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    if (_savingProfile) return;
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _savingProfile = true;
      _error = null;
    });
    try {
      await ref
          .read(salesPersonRepositoryProvider)
          .updateName(_person.id, _name.text);
      ref.invalidate(salesPersonProvider(_person.id));
      ref.invalidate(salesPersonsProvider);
      if (!mounted) return;
      showAppSnackBar(context, 'Sales person updated.');
    } catch (error) {
      if (mounted) setState(() => _error = mapError(error).message);
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _toggleActive() async {
    if (_changingAccess) return;
    final activate = !_person.isActive;
    if (!activate) {
      final ok = await showConfirmDialog(
        context,
        title: 'Disable ${_person.fullName}?',
        message:
            'The sales person is signed out and cannot sign in again until '
            'you enable the account. The records they added stay the same.',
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
          .read(salesPersonRepositoryProvider)
          .setActive(_person.id, activate);
      ref.invalidate(salesPersonProvider(_person.id));
      ref.invalidate(salesPersonsProvider);
      if (!mounted) return;
      showAppSnackBar(
        context,
        activate
            ? 'Account enabled.'
            : 'Account disabled. The sales person is blocked.',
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
          .read(salesPersonRepositoryProvider)
          .resetPassword(_person.id, password);
      if (!mounted) return;
      showAppSnackBar(
        context,
        'Password reset. Give the new password to the sales person.',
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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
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
                    Text('Profile', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Access: outdoor interface and receipts only.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('sales_person_detail_name'),
                      controller: _name,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(labelText: 'Full name'),
                      validator: (v) =>
                          Validators.requiredText(v, 'the full name'),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      initialValue: _person.email,
                      enabled: false,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        helperText: 'The email cannot be changed here.',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        key: const Key('sales_person_detail_save'),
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
                        label: _person.isActive ? 'Active' : 'Disabled',
                        color: _person.isActive
                            ? AppColors.success
                            : AppColors.textMuted,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _person.isActive
                        ? 'The sales person can sign in and use the outdoor '
                              'interface and receipts.'
                        : 'The sales person is blocked now. Records are kept.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('sales_person_toggle_active'),
                    onPressed: _changingAccess ? null : _toggleActive,
                    style: _person.isActive
                        ? OutlinedButton.styleFrom(
                            foregroundColor: AppColors.danger,
                          )
                        : null,
                    icon: Icon(
                      _person.isActive
                          ? Icons.block
                          : Icons.check_circle_outline,
                    ),
                    label: Text(
                      _person.isActive ? 'Disable account' : 'Enable account',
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
                    'Set a new password when the sales person forgets it. '
                    'Share the new password with the sales person yourself.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('sales_person_reset_password'),
                    onPressed: _resetting ? null : _resetPassword,
                    icon: const Icon(Icons.key_outlined),
                    label: Text(_resetting ? 'Resetting...' : 'Reset password'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _ActivityCard(salesPersonId: _person.id),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _ActivityCard extends ConsumerWidget {
  const _ActivityCard({required this.salesPersonId});

  final String salesPersonId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final activity = ref.watch(salesPersonActivityProvider(salesPersonId));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Activity', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        'What this sales person added on the outdoor interface '
                        'and their latest sign ins.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh activity',
                  onPressed: () => ref.invalidate(
                    salesPersonActivityProvider(salesPersonId),
                  ),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AsyncValueView<SalesPersonActivity>(
              value: activity,
              onRetry: () =>
                  ref.invalidate(salesPersonActivityProvider(salesPersonId)),
              builder: (context, data) => _ActivityBody(data: data),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityBody extends StatelessWidget {
  const _ActivityBody({required this.data});

  final SalesPersonActivity data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _Tile(
              keyName: 'sales_person_activity_delivered',
              label: 'Delivered',
              value: Formatters.money(data.delivered),
            ),
            _Tile(
              keyName: 'sales_person_activity_paid',
              label: 'Paid',
              value: Formatters.money(data.paid),
            ),
            _Tile(
              keyName: 'sales_person_activity_delivery_count',
              label: 'Deliveries',
              value: '${data.deliveryCount}',
            ),
            _Tile(
              keyName: 'sales_person_activity_payment_count',
              label: 'Payments',
              value: '${data.paymentCount}',
            ),
            _Tile(
              keyName: 'sales_person_activity_logins',
              label: 'Sign ins',
              value: '${data.loginsCount}',
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Deliveries added', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (data.deliveries.isEmpty)
          const Text(
            'No deliveries added yet.',
            style: TextStyle(color: AppColors.textMuted),
          )
        else
          for (final d in data.deliveries)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                key: Key('sales_activity_delivery_${d.id}'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${d.shopName}  •  '
                            '${Formatters.dateOnly(d.businessDate)}'
                            '${d.deleted ? '  •  Deleted' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          Formatters.money(d.total),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    for (final item in d.items)
                      Text(
                        '${item.priceTag}  •  '
                        '${Formatters.quantity(item.quantity)} ${item.unit}'
                        '  x  ${Formatters.money(item.unitPrice)}'
                        '  =  ${Formatters.money(item.lineTotal)}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    if ((d.place ?? '').trim().isNotEmpty)
                      Text(
                        'Place: ${d.place!.trim()}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    if ((d.note ?? '').trim().isNotEmpty)
                      Text(
                        'Note: ${d.note!.trim()}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    if (d.createdAt != null)
                      Text(
                        'Added ${Formatters.dateTime(d.createdAt!)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 12),
        Text('Payments added', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (data.payments.isEmpty)
          const Text(
            'No payments added yet.',
            style: TextStyle(color: AppColors.textMuted),
          )
        else
          for (final p in data.payments)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                key: Key('sales_activity_payment_${p.id}'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${p.shopName}  •  '
                            '${Formatters.dateOnly(p.businessDate)}'
                            '  •  ${p.method.label}'
                            '${p.deleted ? '  •  Deleted' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if ((p.reference ?? '').trim().isNotEmpty)
                            Text(
                              'Ref / note: ${p.reference!.trim()}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textMuted,
                              ),
                            ),
                          if (p.createdAt != null)
                            Text(
                              'Added ${Formatters.dateTime(p.createdAt!)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      Formatters.money(p.amount),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 12),
        Text('Latest sign ins and actions', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (data.logins.isEmpty && data.actions.isEmpty)
          const Text(
            'No sign ins recorded yet.',
            style: TextStyle(color: AppColors.textMuted),
          )
        else ...[
          for (final at in data.logins.take(10))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                'Signed in  •  ${at == null ? '' : Formatters.dateTime(at)}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          for (final a in data.actions.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${a.label}'
                '${a.at == null ? '' : '  •  ${Formatters.dateTime(a.at!)}'}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
        ],
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.keyName,
    required this.label,
    required this.value,
  });

  final String keyName;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key(keyName),
      constraints: const BoxConstraints(minWidth: 120),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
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
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirm,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                ),
                validator: (v) =>
                    v != _password.text ? 'The passwords do not match.' : null,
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
          key: const Key('sales_person_reset_save'),
          onPressed: _submit,
          child: const Text('Reset password'),
        ),
      ],
    );
  }
}
