import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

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
import '../../history/domain/history_entry.dart';
import '../data/outdoor_export.dart';
import '../data/outdoor_repository.dart';
import '../domain/outdoor.dart';
import 'outdoor_dialogs.dart';

/// One outdoor shop: statement with every delivery and payment, date and
/// running balance, add buttons, printable delivery slip and statement, and
/// PDF / CSV export.
class OutdoorShopDetailScreen extends ConsumerWidget {
  const OutdoorShopDetailScreen({
    super.key,
    required this.shopId,
    this.salesMode = false,
  });

  final String shopId;

  /// Sales person mode: can add deliveries and payments only.
  final bool salesMode;

  void _refresh(WidgetRef ref) {
    ref.invalidate(outdoorStatementProvider(shopId));
    ref.invalidate(outdoorOverviewProvider);
    ref.invalidate(outdoorReportProvider);
  }

  Future<void> _addDelivery(BuildContext context, WidgetRef ref) async {
    final message = await showOutdoorDeliveryDialog(
      context,
      ref,
      initialShopId: shopId,
    );
    if (message != null && context.mounted) {
      _refresh(ref);
      showAppSnackBar(context, message);
    }
  }

  Future<void> _addPayment(BuildContext context, WidgetRef ref) async {
    final message = await showOutdoorPaymentDialog(
      context,
      ref,
      initialShopId: shopId,
    );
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

  Future<void> _editEntry(
    BuildContext context,
    WidgetRef ref,
    OutdoorStatementEntry entry,
  ) async {
    final repo = ref.read(outdoorRepositoryProvider);
    try {
      String? message;
      if (entry.isDelivery) {
        final delivery = await repo.getDelivery(entry.id);
        if (delivery == null || !context.mounted) return;
        message = await showOutdoorDeliveryDialog(
          context,
          ref,
          delivery: delivery,
        );
      } else {
        final payment = await repo.getPayment(entry.id);
        if (payment == null || !context.mounted) return;
        message = await showOutdoorPaymentDialog(
          context,
          ref,
          payment: payment,
        );
      }
      if (message != null && context.mounted) {
        _refresh(ref);
        showAppSnackBar(context, message);
      }
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _deleteEntry(
    BuildContext context,
    WidgetRef ref,
    OutdoorStatementEntry entry,
  ) async {
    final label = entry.isDelivery ? 'delivery' : 'payment';
    final reason = await showDeleteReasonDialog(
      context,
      title: 'Delete this $label?',
      message:
          '${Formatters.dateOnly(entry.businessDate)}  •  '
          '${Formatters.money(entry.amount)}. It leaves the statement and '
          'totals and stays in History.',
    );
    if (reason == null || !context.mounted) return;
    try {
      await ref
          .read(historyRepositoryProvider)
          .deleteRecord(
            entry.isDelivery
                ? HistoryEntity.outdoorDelivery
                : HistoryEntity.outdoorPayment,
            entry.id,
            reason,
          );
      if (!context.mounted) return;
      _refresh(ref);
      showAppSnackBar(context, 'Deleted. You can restore it from History.');
    } catch (error) {
      if (context.mounted) {
        showAppSnackBar(context, mapError(error).message, error: true);
      }
    }
  }

  Future<void> _printStatement(
    BuildContext context,
    OutdoorStatement statement,
  ) async {
    try {
      await Printing.layoutPdf(
        onLayout: (_) => OutdoorExport.statementPdf(statement),
      );
    } catch (_) {
      if (context.mounted) {
        showAppSnackBar(context, 'Could not print the statement.', error: true);
      }
    }
  }

  Future<void> _shareStatementPdf(
    BuildContext context,
    OutdoorStatement statement,
  ) async {
    try {
      final bytes = await OutdoorExport.statementPdf(statement);
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'outdoor-statement-${statement.shop.name}.pdf',
      );
    } catch (_) {
      if (context.mounted) {
        showAppSnackBar(context, 'Could not make the PDF file.', error: true);
      }
    }
  }

  Future<void> _saveStatementCsv(
    BuildContext context,
    OutdoorStatement statement,
  ) async {
    try {
      await FilePicker.saveFile(
        fileName: 'outdoor-statement-${statement.shop.name}.csv',
        bytes: OutdoorExport.statementCsvBytes(statement),
        mimeType: 'text/csv',
      );
    } catch (_) {
      if (context.mounted) {
        showAppSnackBar(context, 'Could not save the CSV file.', error: true);
      }
    }
  }

  Future<void> _printSlip(
    BuildContext context,
    WidgetRef ref,
    OutdoorShopSummary shop,
    OutdoorStatementEntry entry,
  ) async {
    try {
      final delivery = await ref
          .read(outdoorRepositoryProvider)
          .getDelivery(entry.id);
      if (delivery == null) return;
      await Printing.layoutPdf(
        onLayout: (_) => OutdoorExport.deliverySlipPdf(
          delivery: delivery,
          shop: shop,
          balanceAfter: entry.runningBalance,
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showAppSnackBar(
          context,
          'Could not print the delivery slip.',
          error: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statementAsync = ref.watch(outdoorStatementProvider(shopId));
    final basePath = salesMode ? '/sales' : '/admin/outdoor';
    final body = Padding(
      padding: pagePadding(context),
      child: AsyncValueView<OutdoorStatement>(
        value: statementAsync,
        onRetry: () => ref.invalidate(outdoorStatementProvider(shopId)),
        builder: (context, statement) {
          final shop = statement.shop;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: shop.name,
                subtitle: [
                  if ((shop.ownerContact ?? '').trim().isNotEmpty)
                    'Contact: ${shop.ownerContact!.trim()}',
                  if ((shop.phone ?? '').trim().isNotEmpty) shop.phone!.trim(),
                  if ((shop.address ?? '').trim().isNotEmpty)
                    shop.address!.trim(),
                  if ((shop.notes ?? '').trim().isNotEmpty)
                    'Notes: ${shop.notes!.trim()}',
                ].join('  •  '),
                actions: [
                  FilledButton.icon(
                    key: const Key('outdoor_detail_add_delivery'),
                    onPressed: () => _addDelivery(context, ref),
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: const Text('Add delivery'),
                  ),
                  FilledButton.icon(
                    key: const Key('outdoor_detail_add_payment'),
                    onPressed: () => _addPayment(context, ref),
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('Add payment'),
                  ),
                  if (!salesMode)
                    OutlinedButton.icon(
                      key: const Key('outdoor_detail_edit_paid'),
                      onPressed: () => _editPaid(context, ref, shop),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit paid'),
                    ),
                  OutlinedButton.icon(
                    key: const Key('outdoor_detail_report'),
                    onPressed: () => context.push(
                      '$basePath/report?shop=${Uri.encodeQueryComponent(shop.id)}',
                    ),
                    icon: const Icon(Icons.bar_chart_outlined),
                    label: const Text('Report'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('outdoor_detail_print_statement'),
                    onPressed: () => _printStatement(context, statement),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('Print statement'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _shareStatementPdf(context, statement),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _saveStatementCsv(context, statement),
                    icon: const Icon(Icons.table_chart_outlined),
                    label: const Text('CSV'),
                  ),
                ],
              ),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _SummaryTile(
                    label: 'Opening balance',
                    value: Formatters.money(statement.openingBalance),
                  ),
                  _SummaryTile(
                    label: 'Delivered',
                    value: Formatters.money(statement.delivered),
                  ),
                  _SummaryTile(
                    label: 'Paid',
                    value: Formatters.money(statement.paid),
                  ),
                  _SummaryTile(
                    label: statement.advance > 0
                        ? 'Advance payment'
                        : 'Balance owed',
                    value: Formatters.money(
                      statement.advance > 0
                          ? statement.advance
                          : statement.balanceOwed,
                    ),
                    color: statement.advance > 0
                        ? AppColors.success
                        : AppColors.danger,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: statement.entries.isEmpty
                    ? EmptyView(
                        icon: Icons.receipt_long_outlined,
                        title: 'No entries yet',
                        message:
                            'Add a delivery or a payment to start the '
                            'statement.',
                        action: FilledButton.icon(
                          onPressed: () => _addDelivery(context, ref),
                          icon: const Icon(Icons.add),
                          label: const Text('Add delivery'),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: statement.entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final entry = statement.entries[index];
                          return _EntryCard(
                            entry: entry,
                            onPrintSlip: entry.isDelivery
                                ? () => _printSlip(context, ref, shop, entry)
                                : null,
                            onEdit: salesMode
                                ? null
                                : () => _editEntry(context, ref, entry),
                            onDelete: salesMode
                                ? null
                                : () => _deleteEntry(context, ref, entry),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
    return salesMode
        ? SalesShell(currentPath: '/sales', child: body)
        : AdminShell(currentPath: '/admin/outdoor', child: body);
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 170),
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

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.entry,
    required this.onPrintSlip,
    required this.onEdit,
    required this.onDelete,
  });

  final OutdoorStatementEntry entry;
  final VoidCallback? onPrintSlip;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final delivery = entry.isDelivery;
    return Card(
      key: Key('outdoor_entry_${entry.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: delivery
                    ? const Color(0xFFEAF2FD)
                    : const Color(0xFFD7EFE3),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                delivery
                    ? Icons.local_shipping_outlined
                    : Icons.payments_outlined,
                color: delivery ? AppColors.primary : AppColors.success,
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
                      StatusBadge(
                        label: delivery ? 'Delivery' : 'Payment',
                        color: delivery ? AppColors.primary : AppColors.success,
                      ),
                      Text(
                        Formatters.dateOnly(entry.businessDate),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (!delivery) Text(entry.method?.label ?? ''),
                    ],
                  ),
                  const SizedBox(height: 3),
                  if (entry.items.isNotEmpty)
                    for (final item in entry.items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '${item.priceTag}  •  '
                          '${Formatters.quantity(item.quantity)} ${item.unit}'
                          '  x  ${Formatters.money(item.unitPrice)}'
                          '  =  ${Formatters.money(item.lineTotal)}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      )
                  else
                    Text(
                      entry.description,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  if ((entry.place ?? '').trim().isNotEmpty)
                    Text(
                      'Place: ${entry.place!.trim()}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  if ((entry.createdByName ?? '').trim().isNotEmpty)
                    Text(
                      'Added by ${entry.createdByName!.trim()}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  if ((entry.reference ?? '').trim().isNotEmpty)
                    Text(
                      'Ref / note: ${entry.reference!.trim()}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textMuted,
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
                  '${delivery ? '+' : '-'}${Formatters.money(entry.amount)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: delivery ? AppColors.primary : AppColors.success,
                  ),
                ),
                Text(
                  entry.runningBalance < 0
                      ? 'Advance ${Formatters.money(-entry.runningBalance)}'
                      : 'Balance ${Formatters.money(entry.runningBalance)}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            if (onPrintSlip != null)
              IconButton(
                tooltip: 'Print delivery slip',
                onPressed: onPrintSlip,
                icon: const Icon(Icons.print_outlined),
              ),
            if (onEdit != null && onDelete != null)
              RecordMenuButton(
                menuKey: Key('outdoor_entry_menu_${entry.id}'),
                onEdit: onEdit!,
                onDelete: onDelete!,
              ),
          ],
        ),
      ),
    );
  }
}
