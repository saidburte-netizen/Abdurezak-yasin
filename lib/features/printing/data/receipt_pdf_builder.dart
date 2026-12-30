import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/formatting/formatters.dart';
import '../../sales/domain/money.dart';
import '../domain/receipt_data.dart';

/// Builds a printable PDF receipt for 58 mm, 80 mm or A4 paper.
///
/// Uses Noto Sans Ethiopic (bundled in assets/fonts) so Amharic text prints
/// correctly on normal printers and in saved PDF files.
class ReceiptPdfBuilder {
  ReceiptPdfBuilder._();

  static const String _regularAsset =
      'assets/fonts/NotoSansEthiopic-Regular.ttf';
  static const String _boldAsset = 'assets/fonts/NotoSansEthiopic-Bold.ttf';

  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<pw.Font> _loadFont(String asset, {required bool bold}) async {
    final data = await rootBundle.load(asset);
    return pw.Font.ttf(data);
  }

  static Future<({pw.Font regular, pw.Font bold})> _fonts() async {
    final regular = _regular ??= await _loadFont(_regularAsset, bold: false);
    final bold = _bold ??= await _loadFont(_boldAsset, bold: true);
    return (regular: regular, bold: bold);
  }

  static PdfPageFormat pageFormat({
    required int paperWidthMm,
    bool a4 = false,
  }) {
    if (a4) return PdfPageFormat.a4;
    final width = paperWidthMm == 58 ? 58.0 : 80.0;
    return PdfPageFormat(width * PdfPageFormat.mm, 297 * PdfPageFormat.mm);
  }

  static Future<Uint8List> build(
    ReceiptData data, {
    required int paperWidthMm,
    bool a4 = false,
    Uint8List? logoBytes,
  }) async {
    final fonts = await _fonts();
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    );
    final isA4 = a4;
    final mm = isA4 ? 80.0 : 80.0;
    final width = paperWidthMm == 58 && !isA4 ? 58.0 : 80.0;
    final side = isA4 ? 18 * PdfPageFormat.mm : 4 * PdfPageFormat.mm;
    final contentWidth = a4 ? 170 : (width - 8);
    final currency = data.currency;
    String money(int cents) =>
        Formatters.money(cents / 100, currency: currency);
    String plain(int cents) => Money.centsToText(cents);

    final base = pw.TextStyle(fontSize: isA4 ? 11 : 8.5, height: 1.3);
    final small = pw.TextStyle(fontSize: isA4 ? 9.5 : 7, height: 1.25);
    final bold = pw.TextStyle(
      fontSize: isA4 ? 11 : 8.5,
      fontWeight: pw.FontWeight.bold,
      height: 1.3,
    );
    final big = pw.TextStyle(
      fontSize: isA4 ? 16 : 12,
      fontWeight: pw.FontWeight.bold,
    );

    pw.Widget kv(String label, String value, {pw.TextStyle? valueStyle}) {
      return pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(label, style: base)),
          pw.SizedBox(width: 6),
          pw.Text(
            value,
            style: valueStyle ?? bold,
            textAlign: pw.TextAlign.right,
          ),
        ],
      );
    }

    pw.Widget dashes() => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Text(
        List.filled(isA4 ? 70 : (width == 58 ? 30 : 40), '-').join(),
        style: small,
        maxLines: 1,
      ),
    );

    pw.Widget banner(String text) => pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 6),
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.black, width: 1),
      ),
      child: pw.Center(
        child: pw.Text(
          text,
          style: pw.TextStyle(
            fontSize: isA4 ? 14 : 10,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 1.2,
          ),
        ),
      ),
    );

    String? clean(String? value) {
      final text = value?.trim();
      return (text == null || text.isEmpty) ? null : text;
    }

    final shop = [
      clean(data.brandName),
      clean(data.shopName),
      clean(data.shopAddress),
      clean(data.shopPhone) == null ? null : 'Tel: ${data.shopPhone}',
      clean(data.address),
      clean(data.phone) == null ? null : 'Tel: ${data.phone}',
      clean(data.tin) == null ? null : 'TIN: ${data.tin}',
    ].whereType<String>().join('\n');

    doc.addPage(
      pw.Page(
        pageFormat: pageFormat(paperWidthMm: paperWidthMm, a4: isA4),
        margin: pw.EdgeInsets.symmetric(horizontal: side, vertical: side),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              if (data.isVoided)
                banner('VOIDED')
              else if (data.isPending)
                banner('PENDING - NOT SYNCED')
              else if (data.isEdited)
                banner(data.isCopy ? 'EDITED - COPY' : 'EDITED')
              else if (data.isCopy)
                banner('COPY'),
              if (logoBytes != null)
                pw.Center(
                  child: pw.Image(
                    pw.MemoryImage(logoBytes),
                    height: isA4 ? 60 : 34,
                  ),
                ),
              pw.SizedBox(height: 4),
              pw.Center(
                child: pw.Text(
                  data.brandName,
                  style: pw.TextStyle(
                    fontSize: isA4 ? 20 : 14,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  textAlign: pw.TextAlign.center,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Center(
                child: pw.Text(
                  shop,
                  style: base,
                  textAlign: pw.TextAlign.center,
                ),
              ),
              dashes(),
              kv('Receipt', data.receiptNumber),
              kv('Date', Formatters.dateTime(data.dateTime)),
              kv('Cashier', data.cashierName),
              if (data.isVoided && clean(data.voidReason) != null)
                kv('Void reason', data.voidReason!.trim()),
              dashes(),
              for (final line in data.lines) ...[
                pw.Text(line.name, style: bold),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        [
                          if (line.categoryName.trim().isNotEmpty)
                            line.categoryName.trim(),
                          '${Qty.milliToText(line.qtyMilli)} ${line.unit}'
                              ' x ${plain(line.unitPriceCents)}',
                        ].join('  '),
                        style: small,
                      ),
                    ),
                    pw.SizedBox(width: 6),
                    pw.Text(plain(line.lineTotalCents), style: base),
                  ],
                ),
                pw.SizedBox(height: 3),
              ],
              dashes(),
              kv('Subtotal', plain(data.subtotalCents)),
              if (data.discountCents > 0)
                kv('Discount', '-${plain(data.discountCents)}'),
              if (data.taxCents > 0) kv('Tax', plain(data.taxCents)),
              pw.SizedBox(height: 2),
              kv('TOTAL', money(data.totalCents), valueStyle: big),
              dashes(),
              kv('Payment', data.paymentLabel),
              if (clean(data.paymentReference) != null)
                kv('Reference', data.paymentReference!.trim()),
              if (data.isCash) ...[
                kv('Cash', plain(data.cashReceivedCents)),
                kv('Change', plain(data.changeCents)),
              ],
              dashes(),
              if (clean(data.footer) != null)
                pw.Center(
                  child: pw.Text(
                    data.footer,
                    style: base,
                    textAlign: pw.TextAlign.center,
                  ),
                ),
              pw.SizedBox(height: 4),
              pw.Center(
                child: pw.Text(
                  'Alfiya',
                  style: pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
                ),
              ),
            ],
          );
        },
      ),
    );
    assert(contentWidth > 0 && mm > 0);
    return doc.save();
  }
}
