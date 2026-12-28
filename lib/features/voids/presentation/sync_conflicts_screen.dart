import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../data/void_repository.dart';
import '../domain/void_request.dart';

/// Admin page: offline sales that the server refused during sync.
///
/// Nothing is dropped. The admin sees the reason, checks the shop, and marks
/// the conflict resolved (sale entered again) or dismissed.
class SyncConflictsScreen extends ConsumerStatefulWidget {
  const SyncConflictsScreen({super.key});

  @override
  ConsumerState<SyncConflictsScreen> createState() =>
      _SyncConflictsScreenState();
}

class _SyncConflictsScreenState extends ConsumerState<SyncConflictsScreen> {
  bool _showClosed = false;

  Future<void> _resolve(SyncConflict conflict, bool dismiss) async {
    final note = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dismiss ? 'Dismiss this conflict?' : 'Mark as resolved?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dismiss
                    ? 'Use this when the sale was not needed, for example the '
                          'customer left. The record stays in the audit log.'
                    : 'Use this when the sale was entered again in the app. '
                          'The record stays in the audit log.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                maxLength: 300,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(dismiss ? 'Dismiss' : 'Mark resolved'),
          ),
        ],
      ),
    );
    final noteText = note.text.trim();
    note.dispose();
    if (confirmed != true) return;
    try {
      await ref
          .read(voidRepositoryProvider)
          .resolveConflict(
            conflictId: conflict.id,
            dismiss: dismiss,
            note: noteText,
          );
      ref.invalidate(syncConflictsProvider);
      if (mounted) {
        showAppSnackBar(
          context,
          dismiss ? 'Conflict dismissed.' : 'Conflict marked resolved.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      showAppSnackBar(context, mapError(error).message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = ref.watch(syncConflictsProvider);

    return AdminShell(
      currentPath: '/admin/conflicts',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Sync conflicts',
              subtitle:
                  'Offline sales that could not sync. The server refused '
                  'them, for example because stock ran out.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => ref.invalidate(syncConflictsProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Open'),
                  selected: !_showClosed,
                  onSelected: (_) => setState(() => _showClosed = false),
                ),
                ChoiceChip(
                  label: const Text('Closed'),
                  selected: _showClosed,
                  onSelected: (_) => setState(() => _showClosed = true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: AsyncValueView<List<SyncConflict>>(
                value: conflicts,
                onRetry: () => ref.invalidate(syncConflictsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => const EmptyView(
                  icon: Icons.sync_problem_outlined,
                  title: 'No sync conflicts',
                  message:
                      'Offline sales that fail on sync appear here. Nothing '
                      'is deleted silently.',
                ),
                builder: (context, list) {
                  final filtered = list
                      .where((c) => _showClosed ? !c.isOpen : c.isOpen)
                      .toList();
                  if (filtered.isEmpty) {
                    return EmptyView(
                      icon: Icons.sync_problem_outlined,
                      title: _showClosed
                          ? 'No closed conflicts'
                          : 'No open conflicts',
                      message: _showClosed
                          ? 'Closed conflicts stay here for the record.'
                          : 'All offline sales synced.',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final c = filtered[index];
                      return _ConflictCard(
                        conflict: c,
                        onResolve: () => _resolve(c, false),
                        onDismiss: () => _resolve(c, true),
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

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.conflict,
    required this.onResolve,
    required this.onDismiss,
  });

  final SyncConflict conflict;
  final VoidCallback onResolve;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = conflict.payload['items'];
    final itemCount = items is List ? items.length : 0;
    final method = (conflict.payload['payment_method'] as String?) ?? '';
    final label = switch (conflict.status) {
      'resolved' => 'Resolved',
      'dismissed' => 'Dismissed',
      _ => 'Open',
    };
    final color = conflict.isOpen
        ? AppColors.danger
        : conflict.status == 'resolved'
        ? AppColors.success
        : AppColors.textMuted;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  conflict.shopName ?? 'Shop',
                  style: theme.textTheme.titleMedium,
                ),
                StatusBadge(label: label, color: color),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${conflict.cashierName ?? 'Cashier'}'
              '  •  ${Formatters.dateTime(conflict.createdAt)}'
              '  •  $itemCount item(s)'
              '${method.isEmpty ? '' : '  •  $method'}',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              'Sale id: ${conflict.saleId}',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            const Text(
              'Why the server refused it',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 2),
            Text(
              conflict.reason,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.danger,
              ),
            ),
            if (conflict.resolutionNote != null &&
                conflict.resolutionNote!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Note: ${conflict.resolutionNote}',
                style: const TextStyle(fontSize: 13.5),
              ),
            ],
            if (conflict.isOpen) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onResolve,
                    icon: const Icon(Icons.check),
                    label: const Text('Mark resolved'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onDismiss,
                    icon: const Icon(Icons.close),
                    label: const Text('Dismiss'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
