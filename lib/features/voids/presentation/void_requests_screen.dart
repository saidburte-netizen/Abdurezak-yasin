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
import '../../sales/data/sale_catalog_repository.dart';
import '../../stock/data/stock_repository.dart';
import '../data/void_repository.dart';
import '../domain/void_request.dart';

/// Admin page: approve or reject cashier void requests. Approval marks the
/// sale voided and restores stock.
class VoidRequestsScreen extends ConsumerStatefulWidget {
  const VoidRequestsScreen({super.key});

  @override
  ConsumerState<VoidRequestsScreen> createState() => _VoidRequestsScreenState();
}

class _VoidRequestsScreenState extends ConsumerState<VoidRequestsScreen> {
  VoidStatus? _filter = VoidStatus.pending;

  Future<void> _review(VoidRequest request, bool approve) async {
    final note = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          approve
              ? 'Approve void for ${request.receiptNumber}?'
              : 'Reject void for ${request.receiptNumber}?',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                approve
                    ? 'The sale is marked voided and the stock goes back to '
                          'the shop. The action is written to the audit log.'
                    : 'The sale stays completed and stock does not change. '
                          'The cashier sees your note.',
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
            style: approve
                ? null
                : FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(approve ? 'Approve void' : 'Reject request'),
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
          .review(requestId: request.id, approve: approve, note: noteText);
      ref.invalidate(voidRequestsProvider);
      ref.invalidate(syncConflictsProvider);
      ref.invalidate(shopStockProvider);
      ref.invalidate(dayStockProvider);
      ref.invalidate(stockMovementsProvider);
      ref.invalidate(saleCatalogProvider);
      if (mounted) {
        showAppSnackBar(
          context,
          approve
              ? 'Void approved. Stock is restored.'
              : 'Void request rejected.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      showAppSnackBar(context, mapError(error).message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final requests = ref.watch(voidRequestsProvider);

    return AdminShell(
      currentPath: '/admin/voids',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'Void requests',
              subtitle:
                  'Cashiers ask to void a sale with a reason. Approve to '
                  'cancel the sale and restore stock.',
              actions: [
                OutlinedButton.icon(
                  onPressed: () => ref.invalidate(voidRequestsProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final option in const <VoidStatus?>[
                  VoidStatus.pending,
                  VoidStatus.approved,
                  VoidStatus.rejected,
                  null,
                ])
                  ChoiceChip(
                    label: Text(option?.label ?? 'All'),
                    selected: _filter == option,
                    onSelected: (_) => setState(() => _filter = option),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: AsyncValueView<List<VoidRequest>>(
                value: requests,
                onRetry: () => ref.invalidate(voidRequestsProvider),
                isEmpty: (list) => list.isEmpty,
                emptyBuilder: (context) => EmptyView(
                  icon: Icons.assignment_return_outlined,
                  title: _filter == VoidStatus.pending
                      ? 'No void requests waiting'
                      : 'No void requests',
                  message: 'Cashier void requests appear here for review.',
                ),
                builder: (context, list) {
                  final filtered = _filter == null
                      ? list
                      : list.where((r) => r.status == _filter).toList();
                  if (filtered.isEmpty) {
                    return EmptyView(
                      icon: Icons.assignment_return_outlined,
                      title: 'Nothing here',
                      message: 'No void requests match this filter.',
                      action: TextButton(
                        onPressed: () => setState(() => _filter = null),
                        child: const Text('Show all'),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final r = filtered[index];
                      return _RequestCard(
                        request: r,
                        onApprove: () => _review(r, true),
                        onReject: () => _review(r, false),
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

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.onApprove,
    required this.onReject,
  });

  final VoidRequest request;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = switch (request.status) {
      VoidStatus.pending => AppColors.warning,
      VoidStatus.approved => AppColors.success,
      VoidStatus.rejected => AppColors.danger,
    };
    final pending = request.status == VoidStatus.pending;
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
                  'Receipt ${request.receiptNumber}',
                  style: theme.textTheme.titleMedium,
                ),
                StatusBadge(label: request.status.label, color: statusColor),
                StatusBadge(
                  label: Formatters.money(request.saleTotal),
                  color: AppColors.primary,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${request.requestedByName ?? 'Cashier'}'
              '${request.shopName == null ? '' : '  •  ${request.shopName}'}'
              '  •  ${Formatters.dateTime(request.createdAt)}',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            const Text(
              'Reason from the cashier',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 2),
            Text(request.reason, style: const TextStyle(fontSize: 15)),
            if (request.reviewNote != null &&
                request.reviewNote!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Admin note: ${request.reviewNote}',
                style: const TextStyle(fontSize: 13.5),
              ),
            ],
            if (pending) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onApprove,
                    icon: const Icon(Icons.check),
                    label: const Text('Approve void'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onReject,
                    icon: const Icon(Icons.close),
                    label: const Text('Reject'),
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
