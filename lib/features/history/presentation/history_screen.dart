import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../data/history_repository.dart';
import '../domain/history_entry.dart';

/// Admin History screen: edits with old and new values, and soft deletes
/// with who, when and why. Deleted records can be restored from here.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  String _filter = 'all';
  bool _busy = false;

  Future<void> _restore(HistoryEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(historyRepositoryProvider).restore(entry.id);
      if (!mounted) return;
      ref.invalidate(historyProvider);
      showAppSnackBar(
        context,
        '${entry.entityLabel} restored. It is back in lists and totals.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _purge(HistoryEntry entry) async {
    if (_busy) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${entry.entityLabel.toLowerCase()} forever?',
      message:
          '${entry.recordName} is removed from the app and from History. '
          'This cannot be undone.',
      confirmLabel: 'Delete forever',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(historyRepositoryProvider).purge(entry.id);
      if (!mounted) return;
      ref.invalidate(historyProvider);
      showAppSnackBar(context, '${entry.entityLabel} deleted forever.');
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(historyProvider);
    return AdminShell(
      currentPath: '/admin/history',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'History',
              subtitle:
                  'Every edit keeps the old and new values. Every delete '
                  'keeps who, when and why. Restore a deleted record, or '
                  'delete it forever to remove it from the app.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => ref.invalidate(historyProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const [
                  ('all', 'All'),
                  ('delete', 'Deleted'),
                  ('edit', 'Edited'),
                  ('restore', 'Restored'),
                ])
                  ChoiceChip(
                    key: Key('history_filter_${option.$1}'),
                    label: Text(option.$2),
                    selected: _filter == option.$1,
                    onSelected: (_) => setState(() => _filter = option.$1),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: AsyncValueView<List<HistoryEntry>>(
                value: history,
                onRetry: () => ref.invalidate(historyProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => const EmptyView(
                  icon: Icons.history,
                  title: 'No history yet',
                  message: 'Edits, deletes and restores will appear here.',
                ),
                builder: (context, list) {
                  final filtered = _filter == 'all'
                      ? list
                      : list.where((e) => e.action == _filter).toList();
                  if (filtered.isEmpty) {
                    return const EmptyView(
                      icon: Icons.history,
                      title: 'Nothing matches this filter',
                      message: 'Choose All to see every history row.',
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final entry = filtered[index];
                      return _HistoryCard(
                        entry: entry,
                        busy: _busy,
                        onRestore: () => _restore(entry),
                        onPurge: () => _purge(entry),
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

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.entry,
    required this.busy,
    required this.onRestore,
    required this.onPurge,
  });

  final HistoryEntry entry;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onPurge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = entry.action == 'delete'
        ? AppColors.danger
        : entry.action == 'restore'
        ? AppColors.success
        : AppColors.primary;
    final change = entry.changeSummary;
    return Card(
      key: Key('history_${entry.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusBadge(label: entry.actionLabel, color: color),
                      Text(
                        entry.entityLabel,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        entry.recordName,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'By ${entry.actorName}  •  '
                    '${Formatters.dateTime(entry.createdAt)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  if ((entry.reason ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Reason: ${entry.reason}',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                  if (change != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      change,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (entry.isDelete)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.tonalIcon(
                    key: Key('history_restore_${entry.id}'),
                    onPressed: busy ? null : onRestore,
                    icon: const Icon(Icons.restore, size: 18),
                    label: const Text('Restore'),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    key: Key('history_purge_${entry.id}'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    onPressed: busy ? null : onPurge,
                    icon: const Icon(Icons.delete_forever_outlined, size: 18),
                    label: const Text('Delete forever'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
