import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/async_value_view.dart';
import '../../../core/widgets/sales_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../../core/widgets/snackbar.dart';
import '../data/outdoor_export.dart';
import '../data/outdoor_repository.dart';
import '../domain/outdoor.dart';

/// Outdoor shops report: day, week, month, year or custom range, per shop
/// and all outdoor shops. Delivered, paid and balance owed. PDF and CSV.
class OutdoorReportScreen extends ConsumerStatefulWidget {
  const OutdoorReportScreen({
    super.key,
    this.initialShopId,
    this.salesMode = false,
  });

  final String? initialShopId;
  final bool salesMode;

  @override
  ConsumerState<OutdoorReportScreen> createState() =>
      _OutdoorReportScreenState();
}

class _OutdoorReportScreenState extends ConsumerState<OutdoorReportScreen> {
  String _period = 'day';
  DateTime _anchor = DateTime.now();
  DateTimeRange? _customRange;
  String? _shopId;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _shopId = widget.initialShopId;
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  ({DateTime from, DateTime to}) get _range {
    final day = DateTime(_anchor.year, _anchor.month, _anchor.day);
    switch (_period) {
      case 'week':
        final monday = day.subtract(Duration(days: day.weekday - 1));
        return (from: monday, to: monday.add(const Duration(days: 6)));
      case 'month':
        return (
          from: DateTime(day.year, day.month, 1),
          to: DateTime(day.year, day.month + 1, 0),
        );
      case 'year':
        return (from: DateTime(day.year, 1, 1), to: DateTime(day.year, 12, 31));
      case 'custom':
        final range = _customRange;
        if (range == null) return (from: _today, to: _today);
        return (from: range.start, to: range.end);
      default:
        return (from: day, to: day);
    }
  }

  Future<void> _pickCustom() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 366)),
      initialDateRange: _customRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _customRange = range;
      _period = 'custom';
    });
  }

  Future<void> _exportCsv(OutdoorReport report) async {
    setState(() => _exporting = true);
    try {
      await FilePicker.saveFile(
        fileName:
            'outdoor-report-${Formatters.isoDate(report.from)}-'
            '${Formatters.isoDate(report.to)}.csv',
        bytes: OutdoorExport.reportCsvBytes(report),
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

  Future<void> _exportPdf(OutdoorReport report) async {
    setState(() => _exporting = true);
    try {
      final bytes = await OutdoorExport.reportPdf(report);
      await Printing.sharePdf(
        bytes: bytes,
        filename:
            'outdoor-report-${Formatters.isoDate(report.from)}-'
            '${Formatters.isoDate(report.to)}.pdf',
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
    final filter = OutdoorReportFilter(
      from: range.from,
      to: range.to,
      shopId: _shopId,
    );
    final report = ref.watch(outdoorReportProvider(filter));
    final shops = ref.watch(outdoorOverviewProvider).value ?? const [];
    final shopItems = [
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('All outdoor shops'),
      ),
      for (final s in shops)
        DropdownMenuItem<String?>(
          value: s.id,
          child: Text(s.name, overflow: TextOverflow.ellipsis),
        ),
    ];
    final selectedShop = shopItems.any((i) => i.value == _shopId)
        ? _shopId
        : null;

    final body = Padding(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Outdoor shops report',
            subtitle:
                'Delivered, paid and balance owed for outside shops only. '
                'Branch sales and stock are never included.',
            actions: [
              OutlinedButton.icon(
                key: const Key('outdoor_report_csv'),
                onPressed: _exporting || !report.hasValue
                    ? null
                    : () => _exportCsv(report.requireValue),
                icon: const Icon(Icons.table_chart_outlined),
                label: const Text('CSV'),
              ),
              OutlinedButton.icon(
                key: const Key('outdoor_report_pdf'),
                onPressed: _exporting || !report.hasValue
                    ? null
                    : () => _exportPdf(report.requireValue),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('PDF'),
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final option in const [
                ('day', 'Day'),
                ('week', 'Week'),
                ('month', 'Month'),
                ('year', 'Year'),
                ('custom', 'Custom'),
              ])
                ChoiceChip(
                  key: Key('outdoor_report_period_${option.$1}'),
                  label: Text(option.$2),
                  selected: _period == option.$1,
                  onSelected: (_) {
                    if (option.$1 == 'custom') {
                      _pickCustom();
                    } else {
                      setState(() => _period = option.$1);
                    }
                  },
                ),
              if (_period != 'custom') ...[
                IconButton(
                  tooltip: 'Previous',
                  onPressed: () => setState(() {
                    _anchor = _period == 'year'
                        ? DateTime(_anchor.year - 1, 1, 1)
                        : _period == 'month'
                        ? DateTime(_anchor.year, _anchor.month - 1, 1)
                        : _anchor.subtract(const Duration(days: 1));
                  }),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(Formatters.dateOnly(_anchor)),
                IconButton(
                  tooltip: 'Next',
                  onPressed: () => setState(() {
                    _anchor = _period == 'year'
                        ? DateTime(_anchor.year + 1, 1, 1)
                        : _period == 'month'
                        ? DateTime(_anchor.year, _anchor.month + 1, 1)
                        : _anchor.add(const Duration(days: 1));
                  }),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
              const SizedBox(width: 8),
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String?>(
                  key: ValueKey('outdoor_report_shop_$selectedShop'),
                  initialValue: selectedShop,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Shop',
                    isDense: true,
                  ),
                  items: shopItems,
                  onChanged: (v) => setState(() => _shopId = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${Formatters.isoDate(range.from)} to '
            '${Formatters.isoDate(range.to)}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: AsyncValueView<OutdoorReport>(
              value: report,
              onRetry: () => ref.invalidate(outdoorReportProvider(filter)),
              builder: (context, data) {
                final s = data.summary;
                return ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _ReportTile(
                          keyName: 'outdoor_report_delivered',
                          label: 'Delivered in this period',
                          value: Formatters.money(s.delivered),
                          color: AppColors.primary,
                        ),
                        _ReportTile(
                          keyName: 'outdoor_report_paid',
                          label: 'Paid in this period',
                          value: Formatters.money(s.paid),
                          color: AppColors.accent,
                        ),
                        _ReportTile(
                          keyName: 'outdoor_report_owed',
                          label: 'Balance owed',
                          value: Formatters.money(s.balanceOwed),
                          color: AppColors.danger,
                        ),
                        _ReportTile(
                          keyName: 'outdoor_report_advance',
                          label: 'Advance payments',
                          value: Formatters.money(s.advance),
                          color: AppColors.success,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Per shop',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            if (data.byShop.isEmpty)
                              const Text('No outdoor shops for this range.')
                            else
                              for (final shop in data.byShop)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              shop.name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              'Delivered '
                                              '${Formatters.money(shop.delivered)}'
                                              '  •  Paid '
                                              '${Formatters.money(shop.paid)}',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        shop.advance > 0
                                            ? 'Advance '
                                                  '${Formatters.money(shop.advance)}'
                                            : 'Owes '
                                                  '${Formatters.money(shop.balanceOwed)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Deliveries and payments',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            if (data.entries.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  'No outdoor deliveries or payments for '
                                  'this period.',
                                ),
                              )
                            else
                              for (final e in data.entries)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${Formatters.dateOnly(e.businessDate)}'
                                              '  •  ${e.shopName}'
                                              '  •  ${e.isDelivery ? 'Delivery' : 'Payment'}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (e.items.isNotEmpty)
                                              for (final item in e.items)
                                                Text(
                                                  '${item.priceTag}  •  '
                                                  '${Formatters.quantity(item.quantity)} ${item.unit}'
                                                  '  x  ${Formatters.money(item.unitPrice)}'
                                                  '  =  ${Formatters.money(item.lineTotal)}',
                                                  style: const TextStyle(
                                                    fontSize: 12.5,
                                                  ),
                                                )
                                            else
                                              Text(
                                                e.description,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                            if ((e.place ?? '')
                                                .trim()
                                                .isNotEmpty)
                                              Text(
                                                'Place: ${e.place!.trim()}',
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                            if ((e.createdByName ?? '')
                                                .trim()
                                                .isNotEmpty)
                                              Text(
                                                'Added by ${e.createdByName!.trim()}',
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                            if (e.method != null ||
                                                (e.reference ?? '')
                                                    .trim()
                                                    .isNotEmpty)
                                              Text(
                                                [
                                                  if (e.method != null)
                                                    e.method!.label,
                                                  if ((e.reference ?? '')
                                                      .trim()
                                                      .isNotEmpty)
                                                    e.reference!.trim(),
                                                ].join('  •  '),
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppColors.textMuted,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        '${e.isDelivery ? '+' : '-'}'
                                        '${Formatters.money(e.amount)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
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
              },
            ),
          ),
        ],
      ),
    );
    return widget.salesMode
        ? SalesShell(currentPath: '/sales', child: body)
        : AdminShell(currentPath: '/admin/outdoor', child: body);
  }
}

class _ReportTile extends StatelessWidget {
  const _ReportTile({
    required this.keyName,
    required this.label,
    required this.value,
    required this.color,
  });

  final String keyName;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key(keyName),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 180),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
