import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/sales_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../history/data/history_repository.dart';
import '../data/outdoor_repository.dart';
import '../domain/outdoor.dart';
import 'outdoor_dialogs.dart';

/// Outdoor shops: independent admin-only section for outside shops that
/// receive bread and cake and pay over time. Never part of branch sales,
/// cash, stock or reports.
class OutdoorShopsScreen extends ConsumerWidget {
  const OutdoorShopsScreen({super.key, this.salesMode = false});

  /// Sales person mode: outdoor interface only. Admin-only actions are hidden
  /// and the server also blocks them.
  final bool salesMode;

  void _refresh(WidgetRef ref) {
    ref.invalidate(outdoorOverviewProvider);
    ref.invalidate(outdoorStatementProvider);
    ref.invalidate(outdoorReportProvider);
  }

  Future<void> _addShop(BuildContext context, WidgetRef ref) async {
    final message = await showOutdoorShopDialog(context, ref);
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _addDelivery(BuildContext context, WidgetRef ref) async {
    final message = await showOutdoorDeliveryDialog(context, ref);
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _addPayment(BuildContext context, WidgetRef ref) async {
    final message = await showOutdoorPaymentDialog(context, ref);
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _editShop(
    BuildContext context,
    WidgetRef ref,
    OutdoorShopSummary shop,
  ) async {
    final message = await showOutdoorShopDialog(context, ref, shop: shop);
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _editPaid(
    BuildContext context,
    WidgetRef ref,
    OutdoorShopSummary shop,
  ) async {
    final message = await showOutdoorEditPaidDialog(context, ref, shop: shop);
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _deleteShop(
    BuildContext context,
    WidgetRef ref,
    OutdoorShopSummary shop,
  ) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete ${shop.name}?',
      message:
          'This outdoor shop and its deliveries and payments leave the list '
          'and totals. They stay in History.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref
          .read(historyRepositoryProvider)
          .deleteRecord('outdoor_shop', shop.id, reason);
      if (!context.mounted) return;
      _refresh(ref);
      showAppSnackBar(
        context,
        '${shop.name} deleted. You can restore it from History.',
      );
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shops = ref.watch(outdoorOverviewProvider);
    final basePath = salesMode ? '/sales' : '/admin/outdoor';
    final body = _buildBody(context, ref, shops, basePath);
    return salesMode
        ? SalesShell(currentPath: '/sales', child: body)
        : AdminShell(currentPath: '/admin/outdoor', child: body);
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<OutdoorShopSummary>> shops,
    String basePath,
  ) {
    return Padding(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeader(
            title: 'Outdoor shops',
            subtitle:
                'Outside shops that receive bread and cake and pay over '
                'time. This section is separate from branch shops, stock '
                'and reports.',
            actions: [
              if (!salesMode)
                FilledButton.icon(
                  key: const Key('outdoor_add_shop'),
                  onPressed: () => _addShop(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('Add outdoor shop'),
                ),
              FilledButton.icon(
                key: const Key('outdoor_add_delivery'),
                onPressed: () => _addDelivery(context, ref),
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('Add delivery'),
              ),
              FilledButton.icon(
                key: const Key('outdoor_add_payment'),
                onPressed: () => _addPayment(context, ref),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Add payment'),
              ),
              OutlinedButton.icon(
                key: const Key('outdoor_open_report'),
                onPressed: () => context.push('$basePath/report'),
                icon: const Icon(Icons.bar_chart_outlined),
                label: const Text('Report'),
              ),
            ],
          ),
          Expanded(
            child: AsyncValueView<List<OutdoorShopSummary>>(
              value: shops,
              onRetry: () => ref.invalidate(outdoorOverviewProvider),
              isEmpty: (list) => list.isEmpty,
              emptyBuilder: (context) => EmptyView(
                icon: Icons.store_mall_directory_outlined,
                title: 'No outdoor shops yet',
                message: salesMode
                    ? 'Your admin has not added an outdoor shop yet.'
                    : 'Add an outside shop, then record its deliveries and '
                          'payments.',
                action: salesMode
                    ? null
                    : FilledButton.icon(
                        onPressed: () => _addShop(context, ref),
                        icon: const Icon(Icons.add),
                        label: const Text('Add outdoor shop'),
                      ),
              ),
              builder: (context, list) {
                final delivered = list.fold<num>(0, (s, e) => s + e.delivered);
                final paid = list.fold<num>(0, (s, e) => s + e.paid);
                final owed = list.fold<num>(0, (s, e) => s + e.balanceOwed);
                final advance = list.fold<num>(0, (s, e) => s + e.advance);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _TotalTile(
                          label: 'Delivered',
                          value: Formatters.money(delivered),
                          icon: Icons.local_shipping_outlined,
                          color: AppColors.primary,
                        ),
                        _TotalTile(
                          label: 'Paid',
                          value: Formatters.money(paid),
                          icon: Icons.south_west,
                          color: AppColors.accent,
                        ),
                        _TotalTile(
                          label: 'Balance owed',
                          value: Formatters.money(owed),
                          icon: Icons.account_balance_wallet_outlined,
                          color: AppColors.danger,
                        ),
                        _TotalTile(
                          label: 'Advance payments',
                          value: Formatters.money(advance),
                          icon: Icons.savings_outlined,
                          color: AppColors.success,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final shop = list[index];
                          return _OutdoorShopCard(
                            shop: shop,
                            onTap: () => context.push('$basePath/${shop.id}'),
                            onDelivery: () async {
                              final message = await showOutdoorDeliveryDialog(
                                context,
                                ref,
                                initialShopId: shop.id,
                              );
                              if (message != null && context.mounted) {
                                _refresh(ref);
                                showAppSnackBar(context, message);
                              }
                            },
                            onPayment: () async {
                              final message = await showOutdoorPaymentDialog(
                                context,
                                ref,
                                initialShopId: shop.id,
                              );
                              if (message != null && context.mounted) {
                                _refresh(ref);
                                showAppSnackBar(context, message);
                              }
                            },
                            onEditPaid: salesMode
                                ? null
                                : () => _editPaid(context, ref, shop),
                            onEdit: salesMode
                                ? null
                                : () => _editShop(context, ref, shop),
                            onDelete: salesMode
                                ? null
                                : () => _deleteShop(context, ref, shop),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 160),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(value, style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _OutdoorShopCard extends StatelessWidget {
  const _OutdoorShopCard({
    required this.shop,
    required this.onTap,
    required this.onDelivery,
    required this.onPayment,
    required this.onEditPaid,
    required this.onEdit,
    required this.onDelete,
  });

  final OutdoorShopSummary shop;
  final VoidCallback onTap;
  final VoidCallback onDelivery;
  final VoidCallback onPayment;
  final VoidCallback? onEditPaid;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = [
      if ((shop.ownerContact ?? '').trim().isNotEmpty)
        'Contact: ${shop.ownerContact!.trim()}',
      if ((shop.phone ?? '').trim().isNotEmpty) shop.phone!.trim(),
      if ((shop.address ?? '').trim().isNotEmpty) shop.address!.trim(),
    ].join('  •  ');
    return Card(
      key: Key('outdoor_shop_${shop.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF2FD),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.store_mall_directory,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(shop.name, style: theme.textTheme.titleMedium),
                            StatusBadge(
                              label: shop.advance > 0
                                  ? 'Advance ${Formatters.money(shop.advance)}'
                                  : 'Owes ${Formatters.money(shop.balanceOwed)}',
                              color: shop.advance > 0
                                  ? AppColors.success
                                  : AppColors.danger,
                            ),
                          ],
                        ),
                        if (info.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            info,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (onEdit != null && onDelete != null)
                    RecordMenuButton(
                      menuKey: Key('outdoor_shop_menu_${shop.id}'),
                      onEdit: onEdit!,
                      onDelete: onDelete!,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  Text('Opening: ${Formatters.money(shop.openingBalance)}'),
                  Text('Delivered: ${Formatters.money(shop.delivered)}'),
                  Text('Paid: ${Formatters.money(shop.paid)}'),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: onDelivery,
                    icon: const Icon(Icons.local_shipping_outlined, size: 18),
                    label: const Text('Delivery'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onPayment,
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: const Text('Payment'),
                  ),
                  if (onEditPaid != null)
                    OutlinedButton.icon(
                      key: Key('outdoor_shop_edit_paid_${shop.id}'),
                      onPressed: onEditPaid,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Edit paid'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
