import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../money/presentation/money_entries_card.dart';
import '../../shops/data/shop_repository.dart';
import '../data/report_export.dart';
import '../data/report_pdf_builder.dart';
import '../data/reports_repository.dart';
import '../domain/admin_report.dart';
import 'mini_bar_chart.dart';

enum ReportPeriod { daily, weekly, monthly, yearly }

extension on ReportPeriod {
  String get label {
    switch (this) {
      case ReportPeriod.daily:
        return 'Daily';
      case ReportPeriod.weekly:
        return 'Weekly';
      case ReportPeriod.monthly:
        return 'Monthly';
      case ReportPeriod.yearly:
        return 'Yearly';
    }
  }
}

/// Admin reports: per cashier, per shop and overall; daily, weekly, monthly
/// and yearly; PDF and CSV export.
class AdminReportsScreen extends ConsumerStatefulWidget {
  const AdminReportsScreen({super.key});

  @override
  ConsumerState<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends ConsumerState<AdminReportsScreen> {
  ReportPeriod _period = ReportPeriod.daily;
  String? _shopId;
  String? _cashierId;
  bool _exporting = false;

  DateTime get _today => Formatters.businessDate(DateTime.now());

  ({DateTime from, DateTime to}) get _range {
    final today = _today;
    switch (_period) {
      case ReportPeriod.daily:
        return (from: today, to: today);
      case ReportPeriod.weekly:
        final monday = today.subtract(Duration(days: today.weekday - 1));
        return (from: monday, to: today);
      case ReportPeriod.monthly:
        return (from: DateTime(today.year, today.month, 1), to: today);
      case ReportPeriod.yearly:
        return (from: DateTime(today.year, 1, 1), to: today);
    }
  }

  Future<void> _exportCsv(AdminReport report) async {
    setState(() => _exporting = true);
    try {
      await FilePicker.saveFile(
        fileName:
            'alfiya-report-${Formatters.isoDate(report.from)}-${Formatters.isoDate(report.to)}.csv',
        bytes: ReportExport.adminReportCsvBytes(report),
        mimeType: 'text/csv',
      );
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, 'Could not save the CSV file.', error: true);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportPdf(AdminReport report) async {
    setState(() => _exporting = true);
    try {
      final bytes = await ReportPdfBuilder.adminReport(report);
      await Printing.sharePdf(
        bytes: bytes,
        filename:
            'alfiya-report-${Formatters.isoDate(report.from)}-${Formatters.isoDate(report.to)}.pdf',
      );
    } catch (_) {
      if (mounted) {
        showAppSnackBar(context, 'Could not make the PDF file.', error: true);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _range;
    final query = AdminReportQuery(
      from: range.from,
      to: range.to,
      shopId: _shopId,
      cashierId: _cashierId,
    );
    final report = ref.watch(adminReportProvider(query));
    final shops = ref.watch(shopsProvider).value ?? const [];
    final cashiers = ref.watch(cashiersProvider).value ?? const [];

    return AdminShell(
      currentPath: '/admin/reports',
      child: SingleChildScrollView(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Reports',
              subtitle:
                  'Per cashier, per shop and overall. Daily, weekly, monthly '
                  'and yearly. Export as PDF or CSV.',
              actions: [
                OutlinedButton.icon(
                  key: const Key('report_money_button'),
                  onPressed: () => context.go('/admin/money'),
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('Money'),
                ),
                OutlinedButton.icon(
                  key: const Key('report_export_csv'),
                  onPressed: _exporting || !report.hasValue
                      ? null
                      : () => _exportCsv(report.requireValue),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: const Text('Export CSV'),
                ),
                FilledButton.icon(
                  key: const Key('report_export_pdf'),
                  onPressed: _exporting || !report.hasValue
                      ? null
                      : () => _exportPdf(report.requireValue),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Export PDF'),
                ),
              ],
            ),
            Wrap(
              key: const Key('report_period'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in ReportPeriod.values)
                  ChoiceChip(
                    key: Key('report_period_${p.name}'),
                    label: Text(p.label),
                    selected: _period == p,
                    onSelected: (_) => setState(() => _period = p),
                    avatar: _period == p
                        ? const Icon(Icons.check, size: 18)
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${Formatters.dateOnly(range.from)} to '
              '${Formatters.dateOnly(range.to)}',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    key: const Key('report_shop_filter'),
                    initialValue: _shopId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Shop'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All shops'),
                      ),
                      for (final s in shops)
                        DropdownMenuItem<String?>(
                          value: s.id,
                          child: Text(s.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) => setState(() => _shopId = value),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    key: const Key('report_cashier_filter'),
                    initialValue: _cashierId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Cashier'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All cashiers'),
                      ),
                      for (final c in cashiers)
                        DropdownMenuItem<String?>(
                          value: c.id,
                          child: Text(
                            c.fullName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() => _cashierId = value),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            AsyncValueView<AdminReport>(
              value: report,
              onRetry: () => ref.invalidate(adminReportProvider(query)),
              loadingLabel: 'Loading the report...',
              builder: (context, data) => _ReportView(report: data),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _ReportView extends StatelessWidget {
  const _ReportView({required this.report});

  final AdminReport report;

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    final cards = <_TileData>[
      _TileData(
        'Total sales',
        Formatters.money(s.total),
        Icons.payments_outlined,
        'report_total',
      ),
      _TileData(
        'Receipts',
        '${s.salesCount}',
        Icons.receipt_long_outlined,
        'report_receipts',
      ),
      _TileData(
        'Cash',
        Formatters.money(s.cashTotal),
        Icons.money_outlined,
        'report_cash',
      ),
      _TileData(
        'Bank',
        Formatters.money(s.bankTotal),
        Icons.account_balance_outlined,
        'report_bank',
      ),
      _TileData(
        'Telebirr',
        Formatters.money(s.telebirrTotal),
        Icons.phone_android_outlined,
        'report_telebirr',
      ),
      _TileData(
        'Transfer total',
        Formatters.money(s.transferTotal),
        Icons.swap_horiz,
        'report_transfer',
      ),
      _TileData(
        'Items sold',
        Formatters.quantity(s.itemsSold),
        Icons.inventory_outlined,
        'report_items',
      ),
      _TileData(
        'Voided',
        '${s.voidedCount}',
        Icons.assignment_return_outlined,
        'report_voided',
      ),
      _TileData(
        'Extra income',
        Formatters.money(s.incomeTotal),
        Icons.south_west,
        'report_income',
      ),
      _TileData(
        'Expenses',
        Formatters.money(s.expenseTotal),
        Icons.north_east,
        'report_expense',
      ),
      _TileData(
        'Net result',
        Formatters.money(s.netResult),
        Icons.balance,
        'report_net',
      ),
      _TileData(
        'Cash income',
        Formatters.money(s.cashIncome),
        Icons.money_outlined,
        'report_cash_income',
      ),
      _TileData(
        'Cash expenses',
        Formatters.money(s.cashExpense),
        Icons.money_off_outlined,
        'report_cash_expense',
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
                    child: _Tile(data: c),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        if (report.byDay.isNotEmpty) ...[
          _SectionCard(
            title: 'Sales by day',
            subtitle: 'Green bar is the latest day.',
            child: MiniBarChart(
              points: [
                for (final d in report.byDay)
                  MiniBarPoint(
                    label: d.date == null
                        ? d.name
                        : '${d.date!.day}/${d.date!.month}',
                    value: d.total,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        _GroupCard(
          title: 'Per shop',
          subtitle: 'Sales, cash and transfer for each shop.',
          groups: report.byShop,
          emptyText: 'No shop sales in this period.',
        ),
        const SizedBox(height: 16),
        _GroupCard(
          title: 'Per cashier',
          subtitle: 'Sales, cash and transfer for each cashier.',
          groups: report.byCashier,
          emptyText: 'No cashier sales in this period.',
        ),
        const SizedBox(height: 16),
        _PriceTagCard(tags: report.byPriceTag),
        const SizedBox(height: 16),
        MoneyEntriesCard(entries: report.entries, showShop: true),
      ],
    );
  }
}

class _TileData {
  const _TileData(this.label, this.value, this.icon, this.key);

  final String label;
  final String value;
  final IconData icon;
  final String key;
}

class _Tile extends StatelessWidget {
  const _Tile({required this.data});

  final _TileData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key(data.key),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(data.icon, size: 18, color: AppColors.primary),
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
              child: Text(data.value, style: theme.textTheme.titleLarge),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.title,
    required this.subtitle,
    required this.groups,
    required this.emptyText,
  });

  final String title;
  final String subtitle;
  final List<ReportGroup> groups;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _SectionCard(
      title: title,
      subtitle: subtitle,
      child: groups.isEmpty
          ? Text(emptyText)
          : Column(
              children: [
                for (final g in groups)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  g.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                Formatters.money(g.total),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${g.salesCount} receipts  ·  ${Formatters.quantity(g.itemsSold)} items  ·  '
                            'Cash ${Formatters.moneyPlain(g.cashTotal)}  ·  '
                            'Bank ${Formatters.moneyPlain(g.bankTotal)}  ·  '
                            'Telebirr ${Formatters.moneyPlain(g.telebirrTotal)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _PriceTagCard extends StatelessWidget {
  const _PriceTagCard({required this.tags});

  final List<ReportPriceTag> tags;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _SectionCard(
      title: 'Per price tag',
      subtitle: 'Quantity sold and amount for each price tag.',
      child: tags.isEmpty
          ? const Text('No items sold in this period.')
          : Column(
              children: [
                for (final t in tags)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t.name, style: theme.textTheme.titleSmall),
                              Text(
                                t.categoryName,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${Formatters.quantity(t.quantity)} ${t.unit}',
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 92,
                          child: Text(
                            Formatters.money(t.amount),
                            textAlign: TextAlign.right,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
