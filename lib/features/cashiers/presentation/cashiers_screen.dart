import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/cashier_repository.dart';

class CashiersScreen extends ConsumerWidget {
  const CashiersScreen({super.key});

  Future<void> _add(BuildContext context) async {
    final created = await context.push<bool>('/admin/cashiers/new');
    if (!context.mounted) return;
    if (created == true) {
      showAppSnackBar(context, 'Cashier created. They can sign in now.');
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    AppProfile cashier,
  ) async {
    final me = ref.read(currentProfileProvider);
    if (me?.id == cashier.id) {
      showAppSnackBar(
        context,
        'You cannot delete your own account.',
        error: true,
      );
      return;
    }
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${cashier.fullName}?',
      message:
          'This cashier can no longer sign in and leaves the list. Old '
          'receipts keep their name. They stay in History and can be '
          'restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref
          .read(cashierRepositoryProvider)
          .deleteCashier(cashier.id, reason);
      if (!context.mounted) return;
      ref.invalidate(cashiersProvider);
      showAppSnackBar(context, 'Cashier deleted. They can no longer sign in.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cashiers = ref.watch(cashiersProvider);
    return AdminShell(
      currentPath: '/admin/cashiers',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Cashiers',
              subtitle:
                  'Each cashier signs in with their own email and password. '
                  'Each one belongs to one shop.',
              actions: [
                FilledButton.icon(
                  onPressed: () => _add(context),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Add cashier'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<AppProfile>>(
                value: cashiers,
                onRetry: () => ref.invalidate(cashiersProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.people_outline,
                  title: 'No cashiers yet',
                  message: 'Create an account for each person who sells at the counter.',
                  action: FilledButton.icon(
                    onPressed: () => _add(context),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Add cashier'),
                  ),
                ),
                builder: (context, list) {
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final cashier = list[index];
                      return _CashierCard(
                        cashier: cashier,
                        onTap: () =>
                            context.push('/admin/cashiers/${cashier.id}'),
                        onEdit: () =>
                            context.push('/admin/cashiers/${cashier.id}'),
                        onDelete: () => _delete(context, ref, cashier),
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

class _CashierCard extends StatelessWidget {
  const _CashierCard({
    required this.cashier,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final AppProfile cashier;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final permissions = <String>[
      if (cashier.canDiscount) 'Discount',
      if (cashier.canReprint) 'Reprint',
      if (cashier.canFillStock) 'Fill stock',
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                child: Text(
                  _initials(cashier.fullName),
                  style: const TextStyle(fontWeight: FontWeight.w700),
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
                        Text(
                          cashier.fullName,
                          style: theme.textTheme.titleMedium,
                        ),
                        StatusBadge(
                          label: cashier.isActive ? 'Active' : 'Disabled',
                          color: cashier.isActive
                              ? AppColors.success
                              : AppColors.textMuted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      cashier.email,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Shop: ${cashier.shopName ?? 'Not assigned'}',
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (permissions.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final p in permissions)
                            StatusBadge(
                              label: p,
                              color: AppColors.primary,
                              icon: Icons.check,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              RecordMenuButton(
                menuKey: Key('cashier_menu_${cashier.id}'),
                onEdit: onEdit,
                onDelete: onDelete,
              ),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return '?';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }
}
