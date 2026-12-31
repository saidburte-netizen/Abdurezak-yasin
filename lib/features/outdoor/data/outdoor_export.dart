import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/formatting/formatters.dart';
import '../domain/outdoor.dart';

/// CSV and PDF export for outdoor shops: period report, shop statement and
/// delivery slip. Outdoor data is never mixed with branch reports.
class OutdoorExport {
  OutdoorExport._();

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

  static String _date(DateTime date) => Formatters.isoDate(date);

  static String reportCsv(OutdoorReport report) {
    final lines = <String>[
      _row([
        'Outdoor shops report',
        '${_date(report.from)} to ${_date(report.to)}',
      ]),
      '',
      _row(['Overall']),
      _row(['Metric', 'Value']),
      _row(['Opening balance', _m(report.summary.openingBalance)]),
      _row(['Delivered', _m(report.summary.delivered)]),
      _row(['Paid', _m(report.summary.paid)]),
      _row(['Balance owed', _m(report.summary.balanceOwed)]),
      _row(['Advance payment', _m(report.summary.advance)]),
      '',
      _row(['Per shop']),
      _row([
        'Shop',
        'Opening balance',
        'Delivered',
        'Paid',
        'Balance owed',
        'Advance',
      ]),
      for (final s in report.byShop)
        _row([
          s.name,
          _m(s.openingBalance),
          _m(s.delivered),
          _m(s.paid),
          _m(s.balanceOwed),
          _m(s.advance),
        ]),
      '',
      _row(['Per day']),
      _row(['Date', 'Delivered', 'Paid']),
      for (final d in report.byDay)
        _row([_date(d.date), _m(d.delivered), _m(d.paid)]),
      '',
      _row(['Deliveries and payments']),
      _row([
        'Date',
        'Shop',
        'Type',
        'Description',
        'Method',
        'Reference',
        'Amount',
      ]),
      for (final e in report.entries)
        _row([
          _date(e.businessDate),
          e.shopName,
          e.isDelivery ? 'Delivery' : 'Payment',
          e.description,
          e.method?.label ?? '',
          e.reference ?? '',
          _m(e.amount),
        ]),
    ];
    return lines.join('\n');
  }

  static Uint8List reportCsvBytes(OutdoorReport report) =>
      Uint8List.fromList(utf8.encode(reportCsv(report)));

  static String statementCsv(OutdoorStatement statement) {
    final lines = <String>[
      _row(['Statement', statement.shop.name]),
      _row(['Opening balance', _m(statement.openingBalance)]),
      '',
      _row([
        'Date',
        'Type',
        'Description',
        'Method',
        'Reference',
        'Amount',
        'Running balance',
      ]),
      for (final e in statement.entries)
        _row([
          _date(e.businessDate),
          e.isDelivery ? 'Delivery' : 'Payment',
          e.description,
          e.method?.label ?? '',
          e.reference ?? '',
          _m(e.amount),
          _m(e.runningBalance),
        ]),
      '',
      _row(['Delivered', _m(statement.delivered)]),
      _row(['Paid', _m(statement.paid)]),
      _row(['Balance owed', _m(statement.balanceOwed)]),
      if (statement.advance > 0)
        _row(['Advance payment', _m(statement.advance)]),
    ];
    return lines.join('\n');
  }

  static Uint8List statementCsvBytes(OutdoorStatement statement) =>
      Uint8List.fromList(utf8.encode(statementCsv(statement)));

  static pw.Widget _table(
    pw.Context context, {
    required List<String> headers,
    required List<List<String>> rows,
  }) {
    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      headerStyle: pw.TextStyle(
        fontWeight: pw.FontWeight.bold,
        fontSize: 9,
        color: PdfColors.white,
      ),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.blue800),
      cellStyle: const pw.TextStyle(fontSize: 9),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
    );
  }

  static Future<Uint8List> reportPdf(OutdoorReport report) async {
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
            'Outdoor shops report',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            '${Formatters.dateOnly(report.from)} to '
            '${Formatters.dateOnly(report.to)}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Delivered: ${_m(s.delivered)} ETB   |   '
            'Paid: ${_m(s.paid)} ETB   |   '
            'Balance owed: ${_m(s.balanceOwed)} ETB'
            '${s.advance > 0 ? '   |   Advance: ${_m(s.advance)} ETB' : ''}',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Per shop',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          _table(
            context,
            headers: const [
              'Shop',
              'Opening',
              'Delivered',
              'Paid',
              'Balance owed',
              'Advance',
            ],
            rows: [
              for (final sh in report.byShop)
                [
                  sh.name,
                  _m(sh.openingBalance),
                  _m(sh.delivered),
                  _m(sh.paid),
                  _m(sh.balanceOwed),
                  _m(sh.advance),
                ],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Deliveries and payments',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          _table(
            context,
            headers: const [
              'Date',
              'Shop',
              'Type',
              'Description',
              'Method',
              'Amount',
            ],
            rows: [
              for (final e in report.entries)
                [
                  Formatters.dateOnly(e.businessDate),
                  e.shopName,
                  e.isDelivery ? 'Delivery' : 'Payment',
                  e.description,
                  e.method?.label ?? '',
                  _m(e.amount),
                ],
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> statementPdf(OutdoorStatement statement) async {
    final fonts = await _fonts();
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fonts.regular,
        bold: fonts.bold,
        fontFallback: [_ethiopicR!, _ethiopicB!],
      ),
    );
    final shop = statement.shop;
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            'Statement  |  ${shop.name}',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            [
              if ((shop.ownerContact ?? '').trim().isNotEmpty)
                'Contact: ${shop.ownerContact!.trim()}',
              if ((shop.phone ?? '').trim().isNotEmpty)
                'Phone: ${shop.phone!.trim()}',
              if ((shop.address ?? '').trim().isNotEmpty)
                'Address: ${shop.address!.trim()}',
            ].join('   |   '),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Opening balance: ${_m(statement.openingBalance)} ETB   |   '
            'Delivered: ${_m(statement.delivered)} ETB   |   '
            'Paid: ${_m(statement.paid)} ETB',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            statement.advance > 0
                ? 'Advance payment: ${_m(statement.advance)} ETB'
                : 'Balance owed: ${_m(statement.balanceOwed)} ETB',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          _table(
            context,
            headers: const [
              'Date',
              'Type',
              'Description',
              'Method',
              'Amount',
              'Running balance',
            ],
            rows: [
              for (final e in statement.entries)
                [
                  Formatters.dateOnly(e.businessDate),
                  e.isDelivery ? 'Delivery' : 'Payment',
                  e.description,
                  e.method?.label ?? '',
                  _m(e.amount),
                  _m(e.runningBalance),
                ],
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> deliverySlipPdf({
    required OutdoorDelivery delivery,
    required OutdoorShopSummary shop,
    num? balanceAfter,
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
            'Delivery slip  |  ${shop.name}',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Date: ${Formatters.dateOnly(delivery.businessDate)}'
            '${(delivery.place ?? '').trim().isEmpty ? '' : '   |   Place: ${delivery.place!.trim()}'}'
            '${(shop.phone ?? '').trim().isEmpty ? '' : '   |   Phone: ${shop.phone!.trim()}'}'
            '${(shop.address ?? '').trim().isEmpty ? '' : '   |   ${shop.address!.trim()}'}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 12),
          _table(
            context,
            headers: const [
              'Category',
              'Price tag',
              'Quantity',
              'Unit',
              'Unit price',
              'Line total',
            ],
            rows: [
              for (final line in delivery.items)
                [
                  line.categoryName,
                  line.priceTag,
                  _q(line.quantity),
                  line.unit,
                  _m(line.unitPrice),
                  _m(line.lineTotal),
                ],
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Delivery total: ${_m(delivery.total)} ETB',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
          ),
          if (balanceAfter != null) ...[
            pw.SizedBox(height: 4),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                balanceAfter < 0
                    ? 'Advance payment after this delivery: ${_m(-balanceAfter)} ETB'
                    : 'Balance owed after this delivery: ${_m(balanceAfter)} ETB',
                style: const pw.TextStyle(fontSize: 11),
              ),
            ),
          ],
          if ((delivery.note ?? '').trim().isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text('Note: ${delivery.note!.trim()}'),
          ],
          pw.SizedBox(height: 30),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Received by: ______________________'),
              pw.Text('Delivered by: ______________________'),
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }
}
