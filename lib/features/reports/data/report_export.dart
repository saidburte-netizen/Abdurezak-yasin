import 'dart:convert';
import 'dart:typed_data';

import '../../../core/formatting/formatters.dart';
import '../domain/admin_report.dart';
import '../domain/day_report.dart';

/// CSV and PDF text helpers for reports.
class ReportExport {
  const ReportExport._();

  static String _cell(Object? value) {
    final text = '${value ?? ''}'.replaceAll('"', '""');
    if (text.contains(',') ||
        text.contains('"') ||
        text.contains('\n') ||
        text.contains('\r')) {
      return '"$text"';
    }
    return text;
  }

  static String _row(List<Object?> cells) => cells.map(_cell).join(',');

  static String _plain(num value) => value.toStringAsFixed(2);

  static String _qty(num value) => Formatters.quantity(value);

  /// CSV text for the admin period report. Includes overall totals, per day,
  /// per shop, per cashier and per price tag sections.
  static String adminReportCsv(AdminReport report) {
    final lines = <String>[
      _row([
        'Alfiya report',
        '${report.from.toIso8601String().substring(0, 10)} to ${report.to.toIso8601String().substring(0, 10)}',
      ]),
      '',
      _row(['Overall']),
      _row(['Metric', 'Value']),
      _row(['Receipts', report.summary.salesCount]),
      _row(['Items sold', _qty(report.summary.itemsSold)]),
      _row(['Subtotal', _plain(report.summary.subtotal)]),
      _row(['Discount', _plain(report.summary.discount)]),
      _row(['Tax', _plain(report.summary.tax)]),
      _row(['Total', _plain(report.summary.total)]),
      _row(['Cash', _plain(report.summary.cashTotal)]),
      _row(['Bank', _plain(report.summary.bankTotal)]),
      _row(['Telebirr', _plain(report.summary.telebirrTotal)]),
      _row(['Transfer total', _plain(report.summary.transferTotal)]),
      _row(['Extra income', _plain(report.summary.incomeTotal)]),
      _row(['Expenses', _plain(report.summary.expenseTotal)]),
      _row(['Net result', _plain(report.summary.netResult)]),
      _row(['Cash income', _plain(report.summary.cashIncome)]),
      _row(['Cash expenses', _plain(report.summary.cashExpense)]),
      _row(['Voided receipts', report.summary.voidedCount]),
      _row(['Voided total', _plain(report.summary.voidedTotal)]),
      '',
      _row(['Per day']),
      _row([
        'Date',
        'Receipts',
        'Items sold',
        'Cash',
        'Bank',
        'Telebirr',
        'Total',
      ]),
      for (final d in report.byDay)
        _row([
          d.date == null ? d.name : Formatters.isoDate(d.date!),
          d.salesCount,
          _qty(d.itemsSold),
          _plain(d.cashTotal),
          _plain(d.bankTotal),
          _plain(d.telebirrTotal),
          _plain(d.total),
        ]),
      '',
      _row(['Per shop']),
      _row([
        'Shop',
        'Receipts',
        'Items sold',
        'Cash',
        'Bank',
        'Telebirr',
        'Total',
      ]),
      for (final s in report.byShop)
        _row([
          s.name,
          s.salesCount,
          _qty(s.itemsSold),
          _plain(s.cashTotal),
          _plain(s.bankTotal),
          _plain(s.telebirrTotal),
          _plain(s.total),
        ]),
      '',
      _row(['Per cashier']),
      _row([
        'Cashier',
        'Receipts',
        'Items sold',
        'Cash',
        'Bank',
        'Telebirr',
        'Total',
      ]),
      for (final c in report.byCashier)
        _row([
          c.name,
          c.salesCount,
          _qty(c.itemsSold),
          _plain(c.cashTotal),
          _plain(c.bankTotal),
          _plain(c.telebirrTotal),
          _plain(c.total),
        ]),
      '',
      _row(['Per price tag']),
      _row(['Price tag', 'Category', 'Quantity', 'Amount']),
      for (final p in report.byPriceTag)
        _row([p.name, p.categoryName, _qty(p.quantity), _plain(p.amount)]),
      '',
      _row(['Expenses and extra income entries']),
      _row([
        'Time',
        'Type',
        'Reason',
        'Amount',
        'Paid by',
        'Recorded by',
        'Shop',
        'Status',
        'Void reason',
      ]),
      for (final e in report.entries)
        _row([
          e.recordedAt.toIso8601String(),
          e.entryType.label,
          e.reason,
          _plain(e.amount),
          e.paidBy.label,
          e.recordedByName,
          e.shopName ?? '',
          e.isVoided ? 'VOIDED' : 'Active',
          e.voidReason ?? '',
        ]),
    ];
    return '${lines.join('\r\n')}\r\n';
  }

  static Uint8List adminReportCsvBytes(AdminReport report) =>
      Uint8List.fromList(utf8.encode(adminReportCsv(report)));

  /// CSV text for the cashier day report.
  static String dayReportCsv(DayReport report) {
    final lines = <String>[
      _row([
        'Alfiya day report',
        report.shopName,
        Formatters.isoDate(report.businessDate),
      ]),
      _row(['Cashier', report.cashierName ?? 'All cashiers']),
      '',
      _row(['Metric', 'Value']),
      _row(['Receipts', report.salesCount]),
      _row(['Items sold', _qty(report.itemsSold)]),
      _row(['Cash', _plain(report.cashTotal)]),
      _row(['Bank', _plain(report.bankTotal)]),
      _row(['Telebirr', _plain(report.telebirrTotal)]),
      _row(['Transfer total', _plain(report.transferTotal)]),
      _row(['Total', _plain(report.total)]),
      _row(['Extra income', _plain(report.incomeTotal)]),
      _row(['Expenses', _plain(report.expenseTotal)]),
      _row(['Net result', _plain(report.netResult)]),
      _row(['Cash income', _plain(report.cashIncome)]),
      _row(['Cash expenses', _plain(report.cashExpense)]),
      _row(['Expected cash', _plain(report.expectedCash)]),
      _row(['Counted cash', _plain(report.countedCash)]),
      _row(['Difference', _plain(report.difference)]),
      '',
      _row([
        'Price tag',
        'Category',
        'Received',
        'Sold',
        'Remaining',
        'Sold amount',
      ]),
      for (final item in report.items)
        _row([
          item.name,
          item.categoryName,
          _qty(item.received),
          _qty(item.sold),
          _qty(item.remaining),
          _plain(item.soldAmount),
        ]),
      '',
      _row(['Expenses and extra income entries']),
      _row([
        'Time',
        'Type',
        'Reason',
        'Amount',
        'Paid by',
        'Recorded by',
        'Status',
        'Void reason',
      ]),
      for (final e in report.entries)
        _row([
          e.recordedAt.toIso8601String(),
          e.entryType.label,
          e.reason,
          _plain(e.amount),
          e.paidBy.label,
          e.recordedByName,
          e.isVoided ? 'VOIDED' : 'Active',
          e.voidReason ?? '',
        ]),
    ];
    return '${lines.join('\r\n')}\r\n';
  }

  static Uint8List dayReportCsvBytes(DayReport report) =>
      Uint8List.fromList(utf8.encode(dayReportCsv(report)));
}
