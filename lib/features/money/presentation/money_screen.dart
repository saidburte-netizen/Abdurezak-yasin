import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/connectivity/connectivity_providers.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/uuid.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/record_menu.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/domain/app_profile.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../sales/data/sync_controller.dart';
import '../../sales/domain/money.dart';
import '../../shops/data/shop_repository.dart';
import '../../shops/domain/shop.dart';
import '../data/money_repository.dart';
import '../data/offline_money_store.dart';
import '../domain/money_entry.dart';

enum _MoneyPeriod { day, week, month, year, custom }

extension on _MoneyPeriod {
  String get label {
    switch (this) {
      case _MoneyPeriod.day:
        return 'Day';
      case _MoneyPeriod.week:
        return 'Week';
      case _MoneyPeriod.month:
        return 'Month';
      case _MoneyPeriod.year:
        return 'Year';
      case _MoneyPeriod.custom:
        return 'Custom';
    }
  }
}

/// Money screen: record expenses and extra income, see the entries and
/// totals. Cashiers see only their own entries. Admins see all entries and
/// filter by shop, cashier, type and period.
class MoneyScreen extends ConsumerStatefulWidget {
  const MoneyScreen({super.key, this.adminMode = false});

  final bool adminMode;

  @override
  ConsumerState<MoneyScreen> createState() => _MoneyScreenState();
}

class _MoneyScreenState extends ConsumerState<MoneyScreen> {
  String? _shopId;
  String? _cashierId;
  MoneyEntryType? _type;
  _MoneyPeriod _period = _MoneyPeriod.day;
  DateTimeRange? _customRange;
  List<PendingMoneyRow> _pending = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadPending());
    ref.read(syncControllerProvider.notifier).start();
  }

  Future<void> _loadPending() async {
    final rows = await ref.read(offlineMoneyStoreProvider).listAll();
    if (!mounted) return;
    setState(() => _pending = rows);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  ({DateTime from, DateTime to}) get _range {
    final today = _today;
    switch (_period) {
      case _MoneyPeriod.day:
        return (from: today, to: today);
      case _MoneyPeriod.week:
        return (
          from: today.subtract(Duration(days: today.weekday - 1)),
          to: today,
        );
      case _MoneyPeriod.month:
        return (from: DateTime(today.year, today.month, 1), to: today);
      case _MoneyPeriod.year:
        return (from: DateTime(today.year, 1, 1), to: today);
      case _MoneyPeriod.custom:
        final range = _customRange;
        if (range == null) return (from: today, to: today);
        return (from: range.start, to: range.end);
    }
  }

  MoneyFilter get _filter {
    final range = _range;
    return MoneyFilter(
      shopId: widget.adminMode ? _shopId : null,
      cashierId: widget.adminMode ? _cashierId : null,
      type: _type,
      from: range.from,
      to: range.to,
    );
  }

  Future<void> _pickCustomRange() async {
    final today = _today;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(today.year - 2),
      lastDate: DateTime(today.year + 1, 12, 31),
      initialDateRange: _customRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _customRange = range;
      _period = _MoneyPeriod.custom;
    });
  }

  Future<void> _addEntry(MoneyEntryType type) async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return;
    final shops = ref.read(shopsProvider).value ?? const <Shop>[];
    final message = await showDialog<String>(
      context: context,
      builder: (_) => _AddMoneyDialog(
        type: type,
        profile: profile,
        adminMode: widget.adminMode,
        shops: shops,
        defaultShopId: _shopId,
      ),
    );
    if (!mounted) return;
    if (message != null) showAppSnackBar(context, message);
    ref.invalidate(moneyEntriesProvider(_filter));
    await _loadPending();
  }

  Future<void> _editEntry(MoneyEntry entry) async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return;
    final shops = ref.read(shopsProvider).value ?? const <Shop>[];
    final message = await showDialog<String>(
      context: context,
      builder: (_) => _AddMoneyDialog(
        type: entry.entryType,
        profile: profile,
        adminMode: widget.adminMode,
        shops: shops,
        defaultShopId: entry.shopId,
        entry: entry,
      ),
    );
    if (!mounted) return;
    if (message != null) showAppSnackBar(context, message);
    ref.invalidate(moneyEntriesProvider);
    await _loadPending();
  }

  Future<void> _deleteEntry(MoneyEntry entry) async {
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete this ${entry.entryType.label.toLowerCase()}?',
      message:
          '${entry.reason}  •  ${Formatters.money(entry.amount)}. It leaves '
          'lists and totals and stays in History.',
    );
    if (reason == null || !mounted) return;
    try {
      await ref.read(moneyRepositoryProvider).deleteEntry(entry.id, reason);
      if (!mounted) return;
      ref.invalidate(moneyEntriesProvider);
      showAppSnackBar(
        context,
        'Entry deleted. You can restore it from History.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _voidEntry(MoneyEntry entry) async {
    final controller = TextEditingController();
    String? errorText;
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Void this entry?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.entryType.label}: ${entry.reason}  ·  '
                '${Formatters.money(entry.amount)}',
              ),
              const SizedBox(height: 8),
              const Text(
                'The entry stays visible and is marked VOIDED. It no longer '
                'counts in totals.',
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('money_void_reason'),
                controller: controller,
                autofocus: true,
                maxLines: 2,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: 'Void reason',
                  errorText: errorText,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('money_void_confirm'),
              onPressed: () {
                final text = controller.text.trim();
                if (text.length < 3) {
                  setDialogState(
                    () =>
                        errorText = 'Write a reason with 3 characters or more.',
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(text);
              },
              child: const Text('Void entry'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (reason == null || !mounted) return;
    try {
      await ref.read(moneyRepositoryProvider).voidEntry(entry.id, reason);
      if (!mounted) return;
      ref.invalidate(moneyEntriesProvider(_filter));
      showAppSnackBar(context, 'Entry voided. It stays visible as VOIDED.');
    } catch (error) {
      if (mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  bool _matchesFilter(MoneyEntry entry) {
    final filter = _filter;
    if (filter.shopId != null &&
        filter.shopId!.isNotEmpty &&
        entry.shopId != filter.shopId) {
      return false;
    }
    if (filter.cashierId != null &&
        filter.cashierId!.isNotEmpty &&
        entry.recordedBy != filter.cashierId) {
      return false;
    }
    if (filter.type != null && entry.entryType != filter.type) return false;
    final day = DateTime(
      entry.recordedAt.toLocal().year,
      entry.recordedAt.toLocal().month,
      entry.recordedAt.toLocal().day,
    );
    if (filter.from != null &&
        day.isBefore(
          DateTime(filter.from!.year, filter.from!.month, filter.from!.day),
        )) {
      return false;
    }
    if (filter.to != null &&
        day.isAfter(
          DateTime(filter.to!.year, filter.to!.month, filter.to!.day),
        )) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final shops = ref.watch(shopsProvider).value ?? const <Shop>[];
    final cashiers = widget.adminMode
        ? (ref.watch(cashiersProvider).value ?? const [])
        : const [];
    final filter = _filter;
    final entries = ref.watch(moneyEntriesProvider(filter));
    final range = _range;

    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      if (prev?.pendingCount != next.pendingCount || next.syncing != true) {
        Future.microtask(_loadPending);
      }
    });

    final body = SingleChildScrollView(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Money',
            subtitle:
                'Record expenses and extra income. Extra income is separate '
                'from sales and is never counted twice.',
            actions: [
              FilledButton.icon(
                key: const Key('money_add_expense'),
                onPressed: () => _addEntry(MoneyEntryType.expense),
                icon: const Icon(Icons.remove_circle_outline),
                label: const Text('Add expense'),
              ),
              FilledButton.icon(
                key: const Key('money_add_income'),
                onPressed: () => _addEntry(MoneyEntryType.income),
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('Add income'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  ref.invalidate(moneyEntriesProvider(filter));
                  unawaited(_loadPending());
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
          if (widget.adminMode)
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: 200,
                  child: DropdownButtonFormField<String?>(
                    key: const Key('money_shop_filter'),
                    initialValue: _shopId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Shop',
                      isDense: true,
                    ),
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
                    onChanged: (v) => setState(() => _shopId = v),
                  ),
                ),
                SizedBox(
                  width: 200,
                  child: DropdownButtonFormField<String?>(
                    key: const Key('money_cashier_filter'),
                    initialValue: _cashierId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Cashier',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All cashiers'),
                      ),
                      for (final c in cashiers)
                        DropdownMenuItem<String?>(
                          value: c.id,
                          child: Text(c.fullName),
                        ),
                    ],
                    onChanged: (v) => setState(() => _cashierId = v),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'all', label: Text('All')),
                  ButtonSegment(value: 'expense', label: Text('Expense')),
                  ButtonSegment(value: 'income', label: Text('Income')),
                ],
                selected: {
                  _type == null
                      ? 'all'
                      : _type == MoneyEntryType.expense
                      ? 'expense'
                      : 'income',
                },
                onSelectionChanged: (s) => setState(() {
                  _type = s.first == 'all'
                      ? null
                      : s.first == 'expense'
                      ? MoneyEntryType.expense
                      : MoneyEntryType.income;
                }),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in _MoneyPeriod.values)
                    ChoiceChip(
                      key: Key('money_period_${p.name}'),
                      label: Text(p.label),
                      selected: _period == p,
                      onSelected: (_) {
                        if (p == _MoneyPeriod.custom) {
                          _pickCustomRange();
                        } else {
                          setState(() => _period = p);
                        }
                      },
                    ),
                ],
              ),
              Text(
                '${Formatters.isoDate(range.from)} to '
                '${Formatters.isoDate(range.to)}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AsyncValueView<List<MoneyEntry>>(
            value: entries,
            onRetry: () => ref.invalidate(moneyEntriesProvider(filter)),
            loadingLabel: 'Loading money entries...',
            builder: (context, list) {
              final serverIds = list.map((e) => e.id).toSet();
              final pending = _pending
                  .where(
                    (r) =>
                        !serverIds.contains(r.entry.id) &&
                        _matchesFilter(r.entry),
                  )
                  .map((r) => r.entry)
                  .toList();
              final all = [...pending, ...list];
              final active = all.where((e) => e.isActive);
              final income = active
                  .where((e) => e.entryType == MoneyEntryType.income)
                  .fold<num>(0, (sum, e) => sum + e.amount);
              final expense = active
                  .where((e) => e.entryType == MoneyEntryType.expense)
                  .fold<num>(0, (sum, e) => sum + e.amount);
              final cashIncome = active
                  .where(
                    (e) =>
                        e.entryType == MoneyEntryType.income &&
                        e.paidBy == MoneyPaidBy.cash,
                  )
                  .fold<num>(0, (sum, e) => sum + e.amount);
              final cashExpense = active
                  .where(
                    (e) =>
                        e.entryType == MoneyEntryType.expense &&
                        e.paidBy == MoneyPaidBy.cash,
                  )
                  .fold<num>(0, (sum, e) => sum + e.amount);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _MoneyTile(
                        keyName: 'money_total_income',
                        label: 'Extra income',
                        value: Formatters.money(income),
                        icon: Icons.south_west,
                        color: AppColors.accent,
                      ),
                      _MoneyTile(
                        keyName: 'money_total_expense',
                        label: 'Expenses',
                        value: Formatters.money(expense),
                        icon: Icons.north_east,
                        color: AppColors.danger,
                      ),
                      _MoneyTile(
                        keyName: 'money_total_net',
                        label: 'Net (income - expenses)',
                        value: Formatters.money(income - expense),
                        icon: Icons.balance,
                        color: AppColors.primary,
                      ),
                      _MoneyTile(
                        keyName: 'money_cash_income',
                        label: 'Cash income',
                        value: Formatters.money(cashIncome),
                        icon: Icons.money_outlined,
                        color: AppColors.accent,
                      ),
                      _MoneyTile(
                        keyName: 'money_cash_expense',
                        label: 'Cash expenses',
                        value: Formatters.money(cashExpense),
                        icon: Icons.money_off_outlined,
                        color: AppColors.danger,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (all.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: EmptyView(
                        icon: Icons.savings_outlined,
                        title: 'No money entries',
                        message:
                            'Use Add expense or Add income to record the '
                            'first entry.',
                        action: FilledButton.icon(
                          onPressed: () => _addEntry(MoneyEntryType.expense),
                          icon: const Icon(Icons.remove_circle_outline),
                          label: const Text('Add expense'),
                        ),
                      ),
                    )
                  else
                    for (final entry in all)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _MoneyEntryCard(
                          entry: entry,
                          showShop: widget.adminMode,
                          canVoid:
                              widget.adminMode &&
                              !entry.isVoided &&
                              !entry.isPending,
                          onVoid: () => _voidEntry(entry),
                          onEdit: widget.adminMode && !entry.isPending
                              ? () => _editEntry(entry)
                              : null,
                          onDelete: widget.adminMode && !entry.isPending
                              ? () => _deleteEntry(entry)
                              : null,
                        ),
                      ),
                  if (profile == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Sign in again to see the entries.'),
                    ),
                  const SizedBox(height: 24),
                ],
              );
            },
          ),
        ],
      ),
    );

    return widget.adminMode
        ? AdminShell(currentPath: '/admin/money', child: body)
        : CashierShell(currentPath: '/cashier/money', child: body);
  }
}

class _MoneyTile extends StatelessWidget {
  const _MoneyTile({
    required this.keyName,
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String keyName;
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key(keyName),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 170),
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
                  Flexible(
                    child: Text(
                      label,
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
              Text(value, style: theme.textTheme.titleLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoneyEntryCard extends StatelessWidget {
  const _MoneyEntryCard({
    required this.entry,
    required this.showShop,
    required this.canVoid,
    required this.onVoid,
    this.onEdit,
    this.onDelete,
  });

  final MoneyEntry entry;
  final bool showShop;
  final bool canVoid;
  final VoidCallback onVoid;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isIncome = entry.entryType == MoneyEntryType.income;
    final amountText =
        '${isIncome ? '+' : '-'}${Formatters.money(entry.amount)}';
    return Card(
      key: Key('money_entry_${entry.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: entry.isVoided
                    ? const Color(0xFFF0F1F3)
                    : isIncome
                    ? const Color(0xFFD7EFE3)
                    : const Color(0xFFFADAD7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                entry.isVoided
                    ? Icons.block
                    : isIncome
                    ? Icons.south_west
                    : Icons.north_east,
                color: entry.isVoided
                    ? AppColors.textMuted
                    : isIncome
                    ? AppColors.accent
                    : AppColors.danger,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.reason,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      if (entry.isVoided)
                        const StatusBadge(
                          label: 'VOIDED',
                          color: AppColors.danger,
                        )
                      else if (entry.isPending)
                        const StatusBadge(
                          label: 'Pending sync',
                          color: AppColors.warning,
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${Formatters.dateTime(entry.recordedAt)}  ·  '
                    '${entry.paidBy.label}  ·  By ${entry.recordedByName}'
                    '${showShop && (entry.shopName ?? '').isNotEmpty ? '  ·  ${entry.shopName}' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                  if (entry.isVoided && (entry.voidReason ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        'Void reason: ${entry.voidReason}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  if (entry.pendingError != null &&
                      entry.pendingError!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        'Not synced: ${entry.pendingError}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  amountText,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: entry.isVoided
                        ? AppColors.textMuted
                        : isIncome
                        ? AppColors.accent
                        : AppColors.danger,
                    decoration: entry.isVoided
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (canVoid)
                  TextButton(
                    key: Key('money_void_${entry.id}'),
                    onPressed: onVoid,
                    child: const Text('Void'),
                  ),
                if (onEdit != null && onDelete != null)
                  RecordMenuButton(
                    menuKey: Key('money_menu_${entry.id}'),
                    onEdit: onEdit!,
                    onDelete: onDelete!,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AddMoneyDialog extends ConsumerStatefulWidget {
  const _AddMoneyDialog({
    required this.type,
    required this.profile,
    required this.adminMode,
    required this.shops,
    this.defaultShopId,
    this.entry,
  });

  final MoneyEntryType type;
  final AppProfile profile;
  final bool adminMode;
  final List<Shop> shops;
  final String? defaultShopId;
  final MoneyEntry? entry;

  @override
  ConsumerState<_AddMoneyDialog> createState() => _AddMoneyDialogState();
}

class _AddMoneyDialogState extends ConsumerState<_AddMoneyDialog> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  MoneyPaidBy _paidBy = MoneyPaidBy.cash;
  String? _shopId;
  String? _error;
  bool _saving = false;
  DateTime? _date;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    if (entry != null) {
      _amount.text = entry.amount == entry.amount.roundToDouble()
          ? entry.amount.toInt().toString()
          : '${entry.amount}';
      _reason.text = entry.reason;
      _paidBy = entry.paidBy;
      _date = DateTime(
        entry.businessDate.year,
        entry.businessDate.month,
        entry.businessDate.day,
      );
    }
    final active = widget.shops.where((s) => s.isActive).toList();
    if (widget.adminMode) {
      _shopId =
          widget.defaultShopId ?? (active.isNotEmpty ? active.first.id : null);
    } else {
      _shopId = widget.profile.shopId;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cents = Money.tryParseCents(_amount.text.trim());
    if (cents == null || cents <= 0) {
      setState(() => _error = 'Enter an amount more than zero.');
      return;
    }
    final reason = _reason.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'Write a reason.');
      return;
    }
    if (reason.length > 300) {
      setState(() => _error = 'The reason must be 300 characters or less.');
      return;
    }
    final shopId = _shopId;
    if (shopId == null || shopId.isEmpty) {
      setState(
        () => _error = widget.adminMode
            ? 'Choose a shop.'
            : 'Ask your admin to link your account to a shop.',
      );
      return;
    }
    final profile = widget.profile;
    final payload = <String, dynamic>{
      'id': generateUuid(),
      'shop_id': shopId,
      'recorded_by': profile.id,
      'entry_type': widget.type.dbValue,
      'amount': Money.centsToText(cents),
      'reason': reason,
      'paid_by': _paidBy.dbValue,
      'recorded_at': DateTime.now().toUtc().toIso8601String(),
    };
    String? shopName;
    for (final s in widget.shops) {
      if (s.id == shopId) {
        shopName = s.name;
        break;
      }
    }
    final editing = widget.entry;
    if (editing != null) {
      final day = _date ?? DateTime.now();
      final dateText =
          '${day.year.toString().padLeft(4, '0')}-'
          '${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      setState(() {
        _saving = true;
        _error = null;
      });
      try {
        await ref.read(moneyRepositoryProvider).editEntry({
          'id': editing.id,
          'shop_id': shopId,
          'entry_type': widget.type.dbValue,
          'amount': Money.centsToText(cents),
          'reason': reason,
          'paid_by': _paidBy.dbValue,
          'business_date': dateText,
        });
        if (!mounted) return;
        Navigator.of(context).pop('Entry updated.');
      } catch (error) {
        if (mounted) {
          setState(() {
            _saving = false;
            _error = mapError(error).message;
          });
        }
      }
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final online = ref.read(isOnlineProvider).value ?? true;
    var offline = !online;
    if (!offline) {
      try {
        await ref
            .read(moneyRepositoryProvider)
            .recordEntry(
              payload,
              recordedByName: profile.fullName,
              shopName: shopName,
            );
        if (!mounted) return;
        Navigator.of(context).pop('${widget.type.label} saved.');
        return;
      } catch (error) {
        final failure = mapError(error);
        if (failure.isNetwork) {
          offline = true;
        } else {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = failure.message;
            });
          }
          return;
        }
      }
    }
    if (offline) {
      await ref
          .read(offlineMoneyStoreProvider)
          .enqueue(
            payload: payload,
            recordedByName: profile.fullName,
            shopName: shopName,
          );
      unawaited(ref.read(syncControllerProvider.notifier).syncNow());
      if (!mounted) return;
      Navigator.of(context).pop(
        'Saved on this device with the time it was made. '
        'It will sync when internet returns.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final shops = widget.shops.where((s) => s.isActive).toList();
    return AlertDialog(
      title: Text(
        widget.type == MoneyEntryType.expense ? 'Add expense' : 'Add income',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'The date and time are saved automatically. Extra income is '
              'separate from sales.',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            if (widget.entry != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('money_edit_date'),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 366)),
                  );
                  if (picked != null && mounted) setState(() => _date = picked);
                },
                icon: const Icon(Icons.event, size: 18),
                label: Text(
                  'Date: ${Formatters.dateOnly(_date ?? DateTime.now())}',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('money_amount'),
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Amount (ETB)',
                prefixIcon: Icon(Icons.payments_outlined),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('money_reason'),
              controller: _reason,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'Reason',
                prefixIcon: Icon(Icons.notes_outlined),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Paid by',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            SegmentedButton<MoneyPaidBy>(
              key: const Key('money_paid_by'),
              segments: [
                for (final p in MoneyPaidBy.values)
                  ButtonSegment(value: p, label: Text(p.label)),
              ],
              selected: {_paidBy},
              onSelectionChanged: (s) => setState(() => _paidBy = s.first),
            ),
            if (widget.adminMode) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                key: const Key('money_form_shop'),
                initialValue: _shopId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Shop'),
                items: [
                  for (final s in shops)
                    DropdownMenuItem<String?>(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => _shopId = v),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('money_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}
