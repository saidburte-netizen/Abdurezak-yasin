import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../money/presentation/money_entries_card.dart';
import '../../sales/domain/money.dart';
import '../data/report_export.dart';
import '../data/report_pdf_builder.dart';
import '../data/reports_repository.dart';
import '../domain/day_report.dart';

/// Cashier day report: cash, bank, Telebirr, receipts, items sold, received,
/// remaining, counted cash and difference.
class DayReportScreen extends ConsumerStatefulWidget {
  const DayReportScreen({super.key});

  @override
  ConsumerState<DayReportScreen> createState() => _DayReportScreenState();
}

class _DayReportScreenState extends ConsumerState<DayReportScreen> {
  late DateTime _date;
  final _counted = TextEditingController();
  final _note = TextEditingController();
  bool _saving = false;
  bool _exporting = false;
  String? _loadedKey;

  @override
  void initState() {
    super.initState();
    _date = Formatters.businessDate(DateTime.now());
  }

  @override
  void dispose() {
    _counted.dispose();
    _note.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _moveDay(int days) {
    setState(() {
      final now = Formatters.businessDate(DateTime.now());
      final next = _date.add(Duration(days: days));
      if (next.isAfter(now)) return;
      _date = next;
    });
  }

  Future<void> _save(DayReport report) async {
    final text = _counted.text.trim();
    if (text.isEmpty) {
      showAppSnackBar(context, 'Enter the counted cash first.', error: true);
      return;
    }
    if (Money.tryParseCents(text) == null) {
      showAppSnackBar(
        context,
        'Enter a valid counted cash amount.',
        error: true,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref
          .read(reportsRepositoryProvider)
          .saveDayReport(
            shopId: report.shopId,
            date: _date,
            countedCash: text,
            note: _note.text,
          );
      if (!mounted) return;
      final query = DayReportQuery(shopId: report.shopId, date: _date);
      ref.invalidate(dayReportProvider(query));
      setState(() => _loadedKey = null);
      showAppSnackBar(
        context,
        'Day report saved. Difference: ${Formatters.money(saved.difference)}.',
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not save the day report: $error',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _exportCsv(DayReport report) async {
    setState(() => _exporting = true);
    try {
      await FilePicker.saveFile(
        fileName: 'alfiya-day-${Formatters.isoDate(_date)}.csv',
        bytes: ReportExport.dayReportCsvBytes(report),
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

  Future<void> _exportPdf(DayReport report) async {
    setState(() => _exporting = true);
    try {
      final bytes = await ReportPdfBuilder.dayReport(report);
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'alfiya-day-${Formatters.isoDate(_date)}.pdf',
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
    final profile = ref.watch(currentProfileProvider);
    final shopId = profile?.shopId;
    return CashierShell(
      currentPath: '/cashier/report',
      child: SingleChildScrollView(
        padding: pagePadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Day report',
              subtitle:
                  'Cash, bank, Telebirr, receipts, items sold, received, '
                  'remaining, counted cash and difference.',
              actions: [
                OutlinedButton.icon(
                  key: const Key('day_money_button'),
                  onPressed: () => context.go('/cashier/money'),
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('Money'),
                ),
                _DateBar(
                  date: _date,
                  onPrevious: () => _moveDay(-1),
                  onNext:
                      _date.isBefore(Formatters.businessDate(DateTime.now()))
                      ? () => _moveDay(1)
                      : null,
                ),
              ],
            ),
            if (shopId == null || shopId.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: EmptyView(
                    icon: Icons.storefront_outlined,
                    title: 'No shop assigned',
                    message: 'Ask your admin to link your account to a shop.',
                  ),
                ),
              )
            else
              _ReportBody(shopId: shopId, date: _date, state: this),
          ],
        ),
      ),
    );
  }
}

class _ReportBody extends ConsumerWidget {
  const _ReportBody({
    required this.shopId,
    required this.date,
    required this.state,
  });

  final String shopId;
  final DateTime date;
  final _DayReportScreenState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = DayReportQuery(shopId: shopId, date: date);
    final report = ref.watch(dayReportProvider(query));
    return AsyncValueView<DayReport>(
      value: report,
      onRetry: () => ref.invalidate(dayReportProvider(query)),
      loadingLabel: 'Loading the day report...',
      builder: (context, data) {
        state._syncControllers(data);
        final countedCents =
            Money.tryParseCents(state._counted.text) ??
            (data.isClosed ? (data.countedCash * 100).round() : null);
        final expectedCents = (data.expectedCash * 100).round();
        final difference = countedCents == null
            ? null
            : (countedCents - expectedCents) / 100;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SummaryGrid(report: data, difference: difference),
            const SizedBox(height: 16),
            _ClosingCard(
              report: data,
              counted: state._counted,
              note: state._note,
              difference: difference,
              saving: state._saving,
              onSave: () => state._save(data),
              onChanged: state._refresh,
            ),
            const SizedBox(height: 16),
            _ItemsCard(report: data),
            const SizedBox(height: 16),
            MoneyEntriesCard(entries: data.entries),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton.icon(
                  key: const Key('day_export_csv'),
                  onPressed: state._exporting
                      ? null
                      : () => state._exportCsv(data),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: const Text('Export CSV'),
                ),
                FilledButton.icon(
                  key: const Key('day_export_pdf'),
                  onPressed: state._exporting
                      ? null
                      : () => state._exportPdf(data),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Export PDF'),
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }
}

extension on _DayReportScreenState {
  /// Fills the counted cash and note boxes once for each report that loads,
  /// so typing is never overwritten by a rebuild.
  void _syncControllers(DayReport data) {
    final key =
        '${data.shopId}|${data.businessDate.toIso8601String()}|'
        '${data.closedAt?.toIso8601String()}|${data.countedCash}';
    if (_loadedKey == key) return;
    _loadedKey = key;
    final countedText = data.isClosed && data.countedCash > 0
        ? Money.centsToText((data.countedCash * 100).round())
        : '';
    final noteText = data.note ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _counted.text = countedText;
      _note.text = noteText;
    });
  }
}

class _DateBar extends StatelessWidget {
  const _DateBar({required this.date, required this.onPrevious, this.onNext});

  final DateTime date;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.outlined(
          key: const Key('day_prev_date'),
          tooltip: 'Previous day',
          onPressed: onPrevious,
          icon: const Icon(Icons.chevron_left),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            Formatters.dateOnly(date),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton.outlined(
          key: const Key('day_next_date'),
          tooltip: 'Next day',
          onPressed: onNext,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({required this.report, required this.difference});

  final DayReport report;
  final num? difference;

  @override
  Widget build(BuildContext context) {
    final cards = <_SummaryData>[
      _SummaryData(
        'Total sales',
        Formatters.money(report.total),
        Icons.payments_outlined,
        AppColors.primary,
        key: 'day_total',
      ),
      _SummaryData(
        'Receipts',
        '${report.salesCount}',
        Icons.receipt_long_outlined,
        AppColors.accent,
        key: 'day_receipts',
      ),
      _SummaryData(
        'Cash',
        Formatters.money(report.cashTotal),
        Icons.money_outlined,
        AppColors.accent,
        key: 'day_cash',
      ),
      _SummaryData(
        'Bank',
        Formatters.money(report.bankTotal),
        Icons.account_balance_outlined,
        AppColors.primary,
        key: 'day_bank',
      ),
      _SummaryData(
        'Telebirr',
        Formatters.money(report.telebirrTotal),
        Icons.phone_android_outlined,
        AppColors.primary,
        key: 'day_telebirr',
      ),
      _SummaryData(
        'Items sold',
        Formatters.quantity(report.itemsSold),
        Icons.inventory_outlined,
        AppColors.accent,
        key: 'day_items_sold',
      ),
      _SummaryData(
        'Extra income',
        Formatters.money(report.incomeTotal),
        Icons.south_west,
        AppColors.accent,
        key: 'day_income',
      ),
      _SummaryData(
        'Expenses',
        Formatters.money(report.expenseTotal),
        Icons.north_east,
        AppColors.danger,
        key: 'day_expense',
      ),
      _SummaryData(
        'Net result',
        Formatters.money(report.netResult),
        Icons.balance,
        AppColors.primary,
        key: 'day_net',
      ),
      _SummaryData(
        'Expected cash',
        Formatters.money(report.expectedCash),
        Icons.account_balance_wallet_outlined,
        AppColors.primary,
        key: 'day_expected_cash',
      ),
      _SummaryData(
        'Cash income',
        Formatters.money(report.cashIncome),
        Icons.money_outlined,
        AppColors.accent,
        key: 'day_cash_income',
      ),
      _SummaryData(
        'Cash expenses',
        Formatters.money(report.cashExpense),
        Icons.money_off_outlined,
        AppColors.danger,
        key: 'day_cash_expense',
      ),
      _SummaryData(
        'Difference',
        difference == null ? '--' : Formatters.money(difference!),
        Icons.compare_arrows,
        difference != null && difference! < 0
            ? AppColors.danger
            : AppColors.accent,
        key: 'day_difference',
      ),
    ];
    return LayoutBuilder(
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
                child: _SummaryCard(data: c),
              ),
          ],
        );
      },
    );
  }
}

class _SummaryData {
  const _SummaryData(
    this.label,
    this.value,
    this.icon,
    this.color, {
    required this.key,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String key;
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data});

  final _SummaryData data;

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
                Icon(data.icon, size: 18, color: data.color),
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

class _ClosingCard extends StatelessWidget {
  const _ClosingCard({
    required this.report,
    required this.counted,
    required this.note,
    required this.difference,
    required this.saving,
    required this.onSave,
    required this.onChanged,
  });

  final DayReport report;
  final TextEditingController counted;
  final TextEditingController note;
  final num? difference;
  final bool saving;
  final VoidCallback onSave;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final diff = difference;
    final diffColor = diff == null
        ? AppColors.textMuted
        : diff < 0
        ? AppColors.danger
        : diff > 0
        ? AppColors.warning
        : AppColors.accent;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Cash count', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              report.isClosed
                  ? 'Saved ${Formatters.dateTime(report.closedAt!)}. '
                        'You can update the count.'
                  : 'Count the cash in the drawer and enter it here.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Expected cash',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                Text(
                  Formatters.money(report.expectedCash),
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('day_counted_cash'),
              controller: counted,
              onChanged: (_) => onChanged(),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Counted cash (ETB)',
                prefixIcon: Icon(Icons.money_outlined),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceTint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Difference',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    diff == null ? '--' : Formatters.money(diff),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: diffColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: note,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                counterText: '',
                prefixIcon: Icon(Icons.notes_outlined),
              ),
            ),
            const SizedBox(height: 6),
            FilledButton.icon(
              key: const Key('day_save_button'),
              onPressed: saving ? null : onSave,
              icon: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(saving ? 'Saving...' : 'Save cash count'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemsCard extends StatelessWidget {
  const _ItemsCard({required this.report});

  final DayReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Price tags', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              'Received, sold and remaining for this day.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            if (report.items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No stock or sales for this day.'),
              )
            else
              for (final item in report.items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${item.name}  ·  ${item.categoryName}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _MetricChip(
                            label: 'Received',
                            value: Formatters.quantity(item.received),
                          ),
                          _MetricChip(
                            label: 'Sold',
                            value:
                                '${Formatters.quantity(item.sold)} '
                                '(${Formatters.moneyPlain(item.soldAmount)})',
                          ),
                          _MetricChip(
                            label: 'Remaining',
                            value: Formatters.quantity(item.remaining),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: theme.textTheme.titleSmall),
          ),
        ],
      ),
    );
  }
}
