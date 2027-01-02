import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../money/presentation/money_entries_card.dart';
import '../../reports/data/reports_repository.dart';
import '../../reports/domain/admin_report.dart';
import '../../reports/domain/dashboard_snapshot.dart';
import '../../reports/presentation/mini_bar_chart.dart';
import '../../shops/data/shop_repository.dart';
import '../../voids/data/void_repository.dart';

/// Admin home: real-time dashboard. It refreshes automatically when sales,
/// stock, day closings or settings change (Supabase Realtime).
class AdminHomeScreen extends ConsumerStatefulWidget {
  const AdminHomeScreen({super.key});

  @override
  ConsumerState<AdminHomeScreen> createState() => _AdminHomeScreenState();
}

class _AdminHomeScreenState extends ConsumerState<AdminHomeScreen> {
  String? _shopId;
  RealtimeChannel? _channel;
  Timer? _debounce;
  DateTime? _updatedAt;
  bool _live = false;

  static const List<String> _realtimeTables = [
    'sales',
    'sale_items',
    'shop_stock',
    'daily_closings',
    'settings',
    'money_entries',
  ];

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  void _subscribe() {
    try {
      final client = ref.read(supabaseClientProvider);
      var channel = client.channel('admin-dashboard');
      for (final table in _realtimeTables) {
        channel = channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (_) => _onRealtimeEvent(),
        );
      }
      _channel = channel.subscribe((status, _) {
        if (mounted) {
          setState(() => _live = status == RealtimeSubscribeStatus.subscribed);
        }
      });
    } catch (_) {
      // Realtime is not available in tests or before Supabase starts.
    }
  }

  void _onRealtimeEvent() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      ref.invalidate(dashboardProvider(_shopId));
      setState(() => _updatedAt = DateTime.now());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    final channel = _channel;
    if (channel != null) {
      try {
        ref.read(supabaseClientProvider).removeChannel(channel);
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final shops = ref.watch(shopsProvider).value ?? const [];
    final snapshot = ref.watch(dashboardProvider(_shopId));

    return AdminShell(
      currentPath: '/admin',
      child: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(dashboardProvider(_shopId));
          await ref.read(dashboardProvider(_shopId).future);
          if (mounted) setState(() => _updatedAt = DateTime.now());
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: pagePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: profile == null
                    ? 'Dashboard'
                    : 'Welcome, ${profile.fullName}',
                subtitle:
                    'Live sales, extra income, expenses, net result, cash in '
                    'the drawer, stock and recent receipts.',
                actions: [
                  FilledButton.icon(
                    key: const Key('dashboard_new_sale'),
                    onPressed: () => context.go('/admin/sale'),
                    icon: const Icon(Icons.point_of_sale),
                    label: const Text('New sale'),
                  ),
                  _LiveBadge(
                    live: _live,
                    updatedAt: _updatedAt,
                    onRefresh: () {
                      ref.invalidate(dashboardProvider(_shopId));
                      setState(() => _updatedAt = DateTime.now());
                    },
                  ),
                  DropdownButton<String?>(
                    key: const Key('dashboard_shop_filter'),
                    value: _shopId,
                    underline: const SizedBox.shrink(),
                    borderRadius: BorderRadius.circular(12),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All shops'),
                      ),
                      for (final s in shops)
                        DropdownMenuItem<String?>(
                          value: s.id,
                          child: Text(s.name),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _shopId = value;
                      _updatedAt = DateTime.now();
                    }),
                  ),
                ],
              ),
              AsyncValueView<DashboardSnapshot>(
                value: snapshot,
                onRetry: () => ref.invalidate(dashboardProvider(_shopId)),
                loadingLabel: 'Loading the dashboard...',
                builder: (context, data) => _DashboardBody(snapshot: data),
              ),
              const SizedBox(height: 16),
              const _QuickActions(),
              const SizedBox(height: 16),
              _ManageCard(
                shopsCount: shops.length,
                cashiers: ref.watch(cashiersProvider),
                pendingVoids: ref.watch(voidRequestsProvider),
                openConflicts: ref.watch(syncConflictsProvider),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge({
    required this.live,
    required this.updatedAt,
    required this.onRefresh,
  });

  final bool live;
  final DateTime? updatedAt;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: const Key('dashboard_refresh'),
      borderRadius: BorderRadius.circular(20),
      onTap: onRefresh,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.primarySoft,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: live ? AppColors.accent : AppColors.textMuted,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              live
                  ? 'Live'
                  : updatedAt == null
                  ? 'Refresh'
                  : 'Updated ${Formatters.dateTime(updatedAt!).split(',').last.trim()}',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.refresh, size: 16, color: AppColors.primary),
          ],
        ),
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.snapshot});

  final DashboardSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final today = snapshot.today;
    final cards = <_DashTileData>[
      _DashTileData(
        'Sales today',
        Formatters.money(today.total),
        Icons.payments_outlined,
        'dash_sales',
      ),
      _DashTileData(
        'Receipts today',
        '${today.salesCount}',
        Icons.receipt_long_outlined,
        'dash_receipts',
      ),
      _DashTileData(
        'Cash today',
        Formatters.money(today.cashTotal),
        Icons.money_outlined,
        'dash_cash',
      ),
      _DashTileData(
        'Transfer today',
        Formatters.money(today.transferTotal),
        Icons.swap_horiz,
        'dash_transfer',
      ),
      _DashTileData(
        'Items sold today',
        Formatters.quantity(today.itemsSold),
        Icons.inventory_outlined,
        'dash_items',
      ),
      _DashTileData(
        'Extra income today',
        Formatters.money(snapshot.incomeTotal),
        Icons.south_west,
        'dash_income',
      ),
      _DashTileData(
        'Expenses today',
        Formatters.money(snapshot.expenseTotal),
        Icons.north_east,
        'dash_expense',
      ),
      _DashTileData(
        'Net result today',
        Formatters.money(snapshot.netResult),
        Icons.balance,
        'dash_net',
      ),
      _DashTileData(
        'Expected cash in drawer',
        Formatters.money(snapshot.expectedCash),
        Icons.account_balance_wallet_outlined,
        'dash_expected_cash',
      ),
      _DashTileData(
        'This month',
        Formatters.money(snapshot.monthTotal),
        Icons.calendar_month_outlined,
        'dash_month',
      ),
      _DashTileData(
        'Remaining stock',
        Formatters.quantity(snapshot.stockRemaining),
        Icons.warehouse_outlined,
        'dash_remaining',
      ),
      _DashTileData(
        'Low stock',
        '${snapshot.lowStockCount}',
        Icons.warning_amber_outlined,
        'dash_low',
        danger: snapshot.lowStockCount > 0,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 12.0;
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 560
                ? 3
                : 2;
            final width =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final c in cards)
                  SizedBox(
                    width: width,
                    child: _DashTile(data: c),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Cash vs transfer today',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _CashTransferSplit(
                  cash: today.cashTotal,
                  bank: today.bankTotal,
                  telebirr: today.telebirrTotal,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        MoneyEntriesCard(
          entries: snapshot.moneyEntries,
          title: 'Money today',
          subtitle:
              'Expenses and extra income today. Expected cash = cash sales + '
              'cash income - cash expenses.',
          showShop: true,
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sales trend (14 days)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  'Green bar is today.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                MiniBarChart(
                  points: [
                    for (final d in snapshot.trend)
                      MiniBarPoint(
                        label: d.date == null
                            ? d.name
                            : '${d.date!.day}/${d.date!.month}',
                        value: d.total,
                      ),
                  ],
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
                  'Per cashier today',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (snapshot.perCashier.isEmpty)
                  const Text('No sales yet today.')
                else
                  for (final c in snapshot.perCashier)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: _CashierRow(group: c),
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Low stock',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.go('/admin/stock'),
                      child: const Text('Add stock'),
                    ),
                  ],
                ),
                if (snapshot.lowStockItems.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('All price tags are above their low level.'),
                  )
                else
                  for (final item in snapshot.lowStockItems)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_outlined,
                            size: 20,
                            color: AppColors.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  '${item.shopName}  ·  low level ${Formatters.quantity(item.lowStockLevel)}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${Formatters.quantity(item.remaining)} ${item.unit}',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(color: AppColors.warning),
                          ),
                        ],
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recent receipts',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.go('/admin/receipts'),
                      child: const Text('See all'),
                    ),
                  ],
                ),
                if (snapshot.recentReceipts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('No receipts yet today.'),
                  )
                else
                  for (final r in snapshot.recentReceipts)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              r.paymentMethod == 'cash'
                                  ? Icons.money_outlined
                                  : Icons.account_balance_outlined,
                              size: 20,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.receiptNumber,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  '${r.cashierName}  ·  ${r.shopName}  ·  '
                                  '${r.paymentLabel}  ·  ${r.itemsCount} items',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                Formatters.money(r.total),
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              if (r.isVoided)
                                const Text(
                                  'Voided',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.danger,
                                    fontWeight: FontWeight.w700,
                                  ),
                                )
                              else
                                Text(
                                  Formatters.dateTime(r.createdAt)
                                      .split(',')
                                      .last
                                      .trim(),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppColors.textMuted),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DashTileData {
  const _DashTileData(
    this.label,
    this.value,
    this.icon,
    this.key, {
    this.danger = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final String key;
  final bool danger;
}

class _DashTile extends StatelessWidget {
  const _DashTile({required this.data});

  final _DashTileData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = data.danger ? AppColors.warning : AppColors.primary;
    return Card(
      key: Key(data.key),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(data.icon, size: 18, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    data.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                data.value,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: data.danger ? AppColors.warning : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CashTransferSplit extends StatelessWidget {
  const _CashTransferSplit({
    required this.cash,
    required this.bank,
    required this.telebirr,
  });

  final num cash;
  final num bank;
  final num telebirr;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = cash + bank + telebirr;
    final cashPart = total <= 0 ? 0.0 : cash / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 14,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: (cashPart * 1000).round().clamp(1, 1000),
                  child: const ColoredBox(color: AppColors.primary),
                ),
                Expanded(
                  flex: ((1 - cashPart) * 1000).round().clamp(1, 1000),
                  child: const ColoredBox(color: AppColors.accent),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const _LegendDot(color: AppColors.primary, label: 'Cash'),
            const SizedBox(width: 12),
            const _LegendDot(color: AppColors.accent, label: 'Transfer'),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Cash ${Formatters.money(cash)}  ·  Bank ${Formatters.money(bank)}  ·  '
          'Telebirr ${Formatters.money(telebirr)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _CashierRow extends StatelessWidget {
  const _CashierRow({required this.group});

  final ReportGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.primarySoft,
            shape: BoxShape.circle,
          ),
          child: Text(
            group.name.isEmpty
                ? '?'
                : group.name.characters.first.toUpperCase(),
            style: theme.textTheme.titleSmall?.copyWith(
              color: AppColors.primary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(group.name, style: theme.textTheme.titleSmall),
              Text(
                '${group.salesCount} receipts  ·  Cash ${Formatters.moneyPlain(group.cashTotal)}'
                '  ·  Transfer ${Formatters.moneyPlain(group.transferTotal)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          Formatters.money(group.total),
          style: theme.textTheme.titleSmall?.copyWith(color: AppColors.primary),
        ),
      ],
    );
  }
}

class _ManageCard extends StatelessWidget {
  const _ManageCard({
    required this.shopsCount,
    required this.cashiers,
    required this.pendingVoids,
    required this.openConflicts,
  });

  final int shopsCount;
  final AsyncValue<List<dynamic>> cashiers;
  final AsyncValue<List<dynamic>> pendingVoids;
  final AsyncValue<List<dynamic>> openConflicts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final links = <_ManageLink>[
      _ManageLink(
        'Money',
        'Expenses, extra income, void and totals.',
        Icons.savings_outlined,
        '/admin/money',
      ),
      _ManageLink(
        'Reports',
        'Per cashier, shop and period. CSV and PDF.',
        Icons.bar_chart_outlined,
        '/admin/reports',
      ),
      _ManageLink(
        'Settings',
        'Brand, logo, address, phone, TIN, footer, tax.',
        Icons.tune_outlined,
        '/admin/settings',
      ),
      _ManageLink(
        'Shops',
        '$shopsCount shops',
        Icons.storefront_outlined,
        '/admin/shops',
      ),
      _ManageLink(
        'Outdoor shops',
        'Outside deliveries, payments and balances',
        Icons.store_mall_directory_outlined,
        '/admin/outdoor',
      ),
      _ManageLink(
        'History',
        'Edited and deleted records. Restore or delete them forever',
        Icons.history,
        '/admin/history',
      ),
      _ManageLink(
        'Categories & price tags',
        'Bread 20 ETB, Bread 50 ETB and more',
        Icons.category_outlined,
        '/admin/categories',
      ),
      _ManageLink(
        'Cashiers',
        _count(cashiers, 'cashiers'),
        Icons.people_outline,
        '/admin/cashiers',
      ),
      _ManageLink(
        'Sales persons',
        'Outdoor accounts, activity and details',
        Icons.badge_outlined,
        '/admin/sales-persons',
      ),
      _ManageLink(
        'Day stock',
        'Received, sold, remaining and who filled stock',
        Icons.inventory_2_outlined,
        '/admin/deliveries',
      ),
      _ManageLink(
        'Void requests',
        _count(pendingVoids, 'waiting'),
        Icons.assignment_return_outlined,
        '/admin/voids',
      ),
      _ManageLink(
        'Sync conflicts',
        _count(openConflicts, 'open'),
        Icons.sync_problem_outlined,
        '/admin/conflicts',
      ),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Manage', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final link in links)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => context.go(link.path),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          link.icon,
                          color: AppColors.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(link.title, style: theme.textTheme.titleSmall),
                            Text(
                              link.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _count(AsyncValue<List<dynamic>> value, String word) {
    return value.when(
      data: (items) => '${items.length} $word',
      loading: () => 'Loading...',
      error: (_, _) => 'Could not load',
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('dashboard_quick_actions'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Create and add', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  key: const Key('quick_new_sale'),
                  onPressed: () => context.go('/admin/sale'),
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('Create sale'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_add_stock'),
                  onPressed: () => context.go('/admin/stock'),
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('Add stock'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_add_shop'),
                  onPressed: () => context.go('/admin/shops'),
                  icon: const Icon(Icons.add_business_outlined),
                  label: const Text('Add shop'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_add_price_tag'),
                  onPressed: () => context.go('/admin/categories'),
                  icon: const Icon(Icons.sell_outlined),
                  label: const Text('Add price tag'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_add_cashier'),
                  onPressed: () => context.go('/admin/cashiers'),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Add cashier'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_record_delivery'),
                  onPressed: () => context.go('/admin/deliveries'),
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: const Text('Record delivery'),
                ),
                OutlinedButton.icon(
                  key: const Key('quick_money'),
                  onPressed: () => context.go('/admin/money'),
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('Add expense or income'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ManageLink {
  const _ManageLink(this.title, this.subtitle, this.icon, this.path);

  final String title;
  final String subtitle;
  final IconData icon;
  final String path;
}
