import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../printing/domain/receipt_data.dart';
import '../../printing/presentation/receipt_dialog.dart';
import '../../sales/data/offline_sales_store.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../sales/data/sales_repository.dart';
import '../../sales/data/sync_controller.dart';
import '../../sales/domain/pending_sale.dart';
import '../../sales/domain/sale.dart';
import '../../settings/data/settings_repository.dart';
import '../../shops/domain/shop.dart';

/// The cashier's own receipts: synced sales and sales waiting to sync.
class ReceiptsScreen extends ConsumerStatefulWidget {
  const ReceiptsScreen({super.key});

  @override
  ConsumerState<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends ConsumerState<ReceiptsScreen> {
  List<PendingSaleRow> _pending = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadPending());
  }

  Future<void> _loadPending() async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return;
    final rows = await ref
        .read(offlineSalesStoreProvider)
        .listForCashier(profile.id);
    if (!mounted) return;
    setState(() => _pending = rows);
  }

  Future<void> _openPending(PendingSaleRow row) async {
    final settings =
        await ref.read(settingsRepositoryProvider).readCached() ??
        (await ref.read(settingsRepositoryProvider).fetch());
    if (!mounted) return;
    final catalog = ref.read(saleCatalogProvider).value;
    final shop =
        catalog?.shop ??
        Shop(
          id: row.sale.shopId,
          name: row.sale.shopName,
          address: null,
          phone: null,
          isActive: true,
        );
    final receipt = ReceiptData.fromPending(
      sale: row.sale,
      settings: settings,
      shop: shop,
    );
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiptDialog(
        title: row.hasConflict ? 'Needs admin review' : 'Pending sale',
        message: row.hasConflict
            ? 'This sale is kept for the admin. Reason: '
                  '${row.lastError ?? row.sale.conflictReason ?? 'Sync failed.'}'
            : 'Saved on this device. It syncs automatically when internet '
                  'is back.',
        messageError: row.hasConflict,
        data: receipt,
        secondaryLabel: null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final sales = ref.watch(ownSalesProvider);
    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      if (prev?.pendingCount != next.pendingCount ||
          prev?.conflictCount != next.conflictCount) {
        Future.microtask(_loadPending);
      }
    });

    return CashierShell(
      currentPath: '/cashier/receipts',
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: 'My receipts',
              subtitle: 'Your sales, newest first. Tap a receipt to view it.',
              actions: [
                FilledButton.icon(
                  key: const Key('receipts_new_sale'),
                  onPressed: () => context.go('/cashier'),
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('New sale'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    ref.invalidate(ownSalesProvider);
                    unawaited(_loadPending());
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            Expanded(
              child: AsyncValueView<List<SaleWithItems>>(
                value: sales,
                onRetry: () => ref.invalidate(ownSalesProvider),
                builder: (context, list) {
                  if (list.isEmpty && _pending.isEmpty) {
                    return EmptyView(
                      icon: Icons.receipt_long_outlined,
                      title: 'No receipts yet',
                      message: 'Your sales will appear here after you sell.',
                      action: FilledButton.icon(
                        onPressed: () => context.go('/cashier'),
                        icon: const Icon(Icons.point_of_sale),
                        label: const Text('Create sale'),
                      ),
                    );
                  }
                  return ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      for (final row in _pending) ...[
                        _PendingCard(row: row, onTap: () => _openPending(row)),
                        const SizedBox(height: 10),
                      ],
                      for (final item in list) ...[
                        _SaleCard(
                          sale: item.sale,
                          onTap: () =>
                              context.push('/cashier/receipt/${item.sale.id}'),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (profile == null)
                        const Text('Sign in again to see your receipts.'),
                    ],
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

class _SaleCard extends StatelessWidget {
  const _SaleCard({required this.sale, required this.onTap});

  final Sale sale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FD),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.receipt_long, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sale.receiptNumber,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Formatters.dateTime(sale.createdAt)}  •  '
                      '${sale.paymentMethod.label}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    Formatters.money(sale.total, currency: 'ETB'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  StatusBadge(
                    label: sale.isVoided ? 'Voided' : 'Completed',
                    color: sale.isVoided ? AppColors.danger : AppColors.success,
                  ),
                ],
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.row, required this.onTap});

  final PendingSaleRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final PendingSale sale = row.sale;
    final theme = Theme.of(context);
    final flagged = row.hasConflict;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: flagged
                      ? const Color(0xFFFADAD7)
                      : const Color(0xFFFFF6E5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  flagged
                      ? Icons.report_problem_outlined
                      : Icons.cloud_upload_outlined,
                  color: flagged ? AppColors.danger : AppColors.warning,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(sale.tempNumber, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${Formatters.dateTime(sale.soldAt)}  •  '
                      '${sale.method.label}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    Formatters.money(sale.totalCents / 100, currency: 'ETB'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  StatusBadge(
                    label: flagged ? 'Needs review' : 'Pending',
                    color: flagged ? AppColors.danger : AppColors.warning,
                  ),
                ],
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
