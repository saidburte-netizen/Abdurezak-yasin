import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/formatting/formatters.dart';
import '../domain/admin_report.dart';
import '../domain/day_report.dart';

/// Builds an A4 PDF for reports. Uses the bundled Ethiopic font so Amharic
/// names print correctly.
class ReportPdfBuilder {
  ReportPdfBuilder._();

  static const String _regularAsset = 'assets/fonts/Roboto-Regular.ttf';
  static const String _boldAsset = 'assets/fonts/Roboto-Bold.ttf';
  static const String _ethiopicRegular =
      'assets/fonts/NotoSansEthiopic-Regular.ttf';
  static const String _ethiopicBold = 'assets/fonts/NotoSansEthiopic-Bold.ttf';

  static pw.Font? _regular;
  static pw.Font? _bold;
  static pw.Font? _ethiopicR;
  static pw.Font? _ethiopicB;

  static Future<({pw.Font regular, pw.Font bold})> _fonts() async {
    _regular ??= pw.Font.ttf(await rootBundle.load(_regularAsset));
    _bold ??= pw.Font.ttf(await rootBundle.load(_boldAsset));
    _ethiopicR ??= pw.Font.ttf(await rootBundle.load(_ethiopicRegular));
    _ethiopicB ??= pw.Font.ttf(await rootBundle.load(_ethiopicBold));
    return (regular: _regular!, bold: _bold!);
  }

  static String _m(num value) => Formatters.moneyPlain(value);
  static String _q(num value) => Formatters.quantity(value);

  static pw.Widget _table(
    pw.Context context, {
    required List<String> headers,
    required List<List<String>> rows,
    required List<int> flex,
  }) {
    pw.Widget cell(String text, {bool bold = false, bool header = false}) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: pw.Text(
          text,
          style: pw.TextStyle(
            font: header || bold ? _bold : _regular,
            fontSize: 8.5,
            color: header ? PdfColors.white : PdfColors.black,
          ),
        ),
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(
            color: PdfColor.fromInt(0xFF1456B8),
          ),
          children: [
            for (var i = 0; i < headers.length; i++)
              pw.Expanded(flex: flex[i], child: cell(headers[i], header: true)),
          ],
        ),
        for (final row in rows)
          pw.TableRow(
            children: [
              for (var i = 0; i < row.length; i++)
                pw.Expanded(flex: flex[i], child: cell(row[i])),
            ],
          ),
      ],
    );
  }

  static pw.Widget _section(
    pw.Context context,
    String title,
    List<pw.Widget> children,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.SizedBox(height: 12),
        pw.Text(
          title,
          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 4),
        ...children,
      ],
    );
  }

  /// PDF bytes for the admin period report.
  static Future<Uint8List> adminReport(
    AdminReport report, {
    String brandName = 'Alfiya',
    String? shopLabel,
  }) async {
    final fonts = await _fonts();
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fonts.regular,
        bold: fonts.bold,
        fontFallback: [_ethiopicR!, _ethiopicB!],
      ),
    );
    final s = report.summary;
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            '$brandName report',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            '${Formatters.dateOnly(report.from)} to ${Formatters.dateOnly(report.to)}'
            '${shopLabel == null ? '' : '  |  $shopLabel'}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          _section(context, 'Overall', [
            _table(
              context,
              headers: const [
                'Receipts',
                'Items sold',
                'Cash',
                'Bank',
                'Telebirr',
                'Total',
              ],
              rows: [
                [
                  '${s.salesCount}',
                  _q(s.itemsSold),
                  _m(s.cashTotal),
                  _m(s.bankTotal),
                  _m(s.telebirrTotal),
                  _m(s.total),
                ],
              ],
              flex: const [10, 10, 14, 12, 12, 14],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Subtotal ${_m(s.subtotal)}   Discount ${_m(s.discount)}   '
              'Tax ${_m(s.tax)}   Voided ${s.voidedCount} (${_m(s.voidedTotal)})',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              'Extra income ${_m(s.incomeTotal)}   Expenses '
              '${_m(s.expenseTotal)}   Net result ${_m(s.netResult)}   '
              'Expected cash ${_m(s.cashTotal + s.cashIncome - s.cashExpense)}',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          ]),
          _section(context, 'Per day', [
            _table(
              context,
              headers: const [
                'Date',
                'Receipts',
                'Items sold',
                'Cash',
                'Transfer',
                'Total',
              ],
              rows: [
                for (final d in report.byDay)
                  [
                    d.date == null ? d.name : Formatters.isoDate(d.date!),
                    '${d.salesCount}',
                    _q(d.itemsSold),
                    _m(d.cashTotal),
                    _m(d.transferTotal),
                    _m(d.total),
                  ],
              ],
              flex: const [14, 9, 9, 13, 13, 13],
            ),
          ]),
          _section(context, 'Per shop', [
            _table(
              context,
              headers: const [
                'Shop',
                'Receipts',
                'Items sold',
                'Cash',
                'Transfer',
                'Total',
              ],
              rows: [
                for (final sh in report.byShop)
                  [
                    sh.name,
                    '${sh.salesCount}',
                    _q(sh.itemsSold),
                    _m(sh.cashTotal),
                    _m(sh.transferTotal),
                    _m(sh.total),
                  ],
              ],
              flex: const [20, 9, 9, 13, 13, 13],
            ),
          ]),
          _section(context, 'Per cashier', [
            _table(
              context,
              headers: const [
                'Cashier',
                'Receipts',
                'Items sold',
                'Cash',
                'Transfer',
                'Total',
              ],
              rows: [
                for (final c in report.byCashier)
                  [
                    c.name,
                    '${c.salesCount}',
                    _q(c.itemsSold),
                    _m(c.cashTotal),
                    _m(c.transferTotal),
                    _m(c.total),
                  ],
              ],
              flex: const [20, 9, 9, 13, 13, 13],
            ),
          ]),
          _section(context, 'Per price tag', [
            _table(
              context,
              headers: const ['Price tag', 'Category', 'Quantity', 'Amount'],
              rows: [
                for (final p in report.byPriceTag)
                  [p.name, p.categoryName, _q(p.quantity), _m(p.amount)],
              ],
              flex: const [24, 14, 10, 14],
            ),
          ]),
          _section(context, 'Expenses and extra income entries', [
            _table(
              context,
              headers: const [
                'Time',
                'Type',
                'Reason',
                'Amount',
                'Paid by',
                'Recorded by',
                'Status',
              ],
              rows: [
                for (final e in report.entries)
                  [
                    Formatters.dateTime(e.recordedAt),
                    e.entryType.label,
                    e.reason,
                    _m(e.amount),
                    e.paidBy.label,
                    e.recordedByName,
                    e.isVoided ? 'VOIDED' : 'Active',
                  ],
              ],
              flex: const [16, 8, 24, 10, 9, 14, 9],
            ),
          ]),
        ],
      ),
    );
    return doc.save();
  }

  /// PDF bytes for the cashier day report.
  static Future<Uint8List> dayReport(
    DayReport report, {
    String brandName = 'Alfiya',
  }) async {
    final fonts = await _fonts();
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fonts.regular,
        bold: fonts.bold,
        fontFallback: [_ethiopicR!, _ethiopicB!],
      ),
    );
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            '$brandName day report',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            '${report.shopName} | ${Formatters.dateOnly(report.businessDate)}'
            '${report.cashierName == null ? '' : ' | ${report.cashierName}'}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          _section(context, 'Summary', [
            _table(
              context,
              headers: const [
                'Receipts',
                'Items sold',
                'Cash',
                'Bank',
                'Telebirr',
                'Transfer',
                'Total',
              ],
              rows: [
                [
                  '${report.salesCount}',
                  _q(report.itemsSold),
                  _m(report.cashTotal),
                  _m(report.bankTotal),
                  _m(report.telebirrTotal),
                  _m(report.transferTotal),
                  _m(report.total),
                ],
              ],
              flex: const [8, 9, 12, 11, 11, 11, 12],
            ),
            pw.SizedBox(height: 6),
            pw.SizedBox(height: 3),
            pw.Text(
              'Extra income ${_m(report.incomeTotal)}   Expenses '
              '${_m(report.expenseTotal)}   Net result '
              '${_m(report.netResult)}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              'Expected cash ${_m(report.expectedCash)}   '
              'Counted cash ${_m(report.countedCash)}   '
              'Difference ${_m(report.difference)}',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ]),
          _section(context, 'Price tags', [
            _table(
              context,
              headers: const [
                'Price tag',
                'Category',
                'Received',
                'Sold',
                'Remaining',
                'Sold amount',
              ],
              rows: [
                for (final item in report.items)
                  [
                    item.name,
                    item.categoryName,
                    _q(item.received),
                    _q(item.sold),
                    _q(item.remaining),
                    _m(item.soldAmount),
                  ],
              ],
              flex: const [22, 12, 10, 8, 10, 14],
            ),
          ]),
          _section(context, 'Expenses and extra income entries', [
            _table(
              context,
              headers: const [
                'Time',
                'Type',
                'Reason',
                'Amount',
                'Paid by',
                'Recorded by',
                'Status',
              ],
              rows: [
                for (final e in report.entries)
                  [
                    Formatters.dateTime(e.recordedAt),
                    e.entryType.label,
                    e.reason,
                    _m(e.amount),
                    e.paidBy.label,
                    e.recordedByName,
                    e.isVoided ? 'VOIDED' : 'Active',
                  ],
              ],
              flex: const [16, 8, 24, 10, 9, 14, 9],
            ),
          ]),
        ],
      ),
    );
    return doc.save();
  }
}
