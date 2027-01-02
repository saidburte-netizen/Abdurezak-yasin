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
import '../data/sales_person_repository.dart';

class SalesPersonsScreen extends ConsumerWidget {
  const SalesPersonsScreen({super.key});

  Future<void> _add(BuildContext context) async {
    final created = await context.push<bool>('/admin/sales-persons/new');
    if (!context.mounted) return;
    if (created == true) {
      showAppSnackBar(context, 'Sales person created. They can sign in now.');
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    AppProfile person,
  ) async {
    final me = ref.read(currentProfileProvider);
    if (me?.id == person.id) {
      showAppSnackBar(
        context,
        'You cannot delete your own account.',
        error: true,
      );
      return;
    }
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${person.fullName}?',
      message:
          'This sales person can no longer sign in and leaves the list. '
          'The outdoor deliveries and payments they added stay. They stay in '
          'History and can be restored.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref.read(salesPersonRepositoryProvider).delete(person.id, reason);
      if (!context.mounted) return;
      ref.invalidate(salesPersonsProvider);
      showAppSnackBar(
        context,
        'Sales person deleted. They can no longer sign in.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(salesPersonsProvider);
    return AdminShell(
      currentPath: '/admin/sales-persons',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Sales persons',
              subtitle:
                  'Each sales person signs in with their own email and '
                  'password. They can use only the outdoor interface and read '
                  'receipts. You see what each one added.',
              actions: [
                FilledButton.icon(
                  key: const Key('sales_person_add'),
                  onPressed: () => _add(context),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Add sales person'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<AppProfile>>(
                value: people,
                onRetry: () => ref.invalidate(salesPersonsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.badge_outlined,
                  title: 'No sales persons yet',
                  message:
                      'Create an account for each person who works on outdoor '
                      'shops.',
                  action: FilledButton.icon(
                    onPressed: () => _add(context),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Add sales person'),
                  ),
                ),
                builder: (context, list) {
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final person = list[index];
                      return _SalesPersonCard(
                        person: person,
                        onTap: () =>
                            context.push('/admin/sales-persons/${person.id}'),
                        onEdit: () =>
                            context.push('/admin/sales-persons/${person.id}'),
                        onDelete: () => _delete(context, ref, person),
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

class _SalesPersonCard extends StatelessWidget {
  const _SalesPersonCard({
    required this.person,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final AppProfile person;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key('sales_person_${person.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                child: Text(
                  _initials(person.fullName),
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
                          person.fullName,
                          style: theme.textTheme.titleMedium,
                        ),
                        StatusBadge(
                          label: person.isActive ? 'Active' : 'Disabled',
                          color: person.isActive
                              ? AppColors.success
                              : AppColors.textMuted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      person.email,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Outdoor interface and receipts',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              RecordMenuButton(
                menuKey: Key('sales_person_menu_${person.id}'),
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
