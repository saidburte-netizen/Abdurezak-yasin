import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show consolidateHttpClientResponseBytes;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_thermal_printer/flutter_thermal_printer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart' hide Printer;

import '../../sales/domain/money.dart';
import '../../settings/domain/shop_settings.dart';
import '../../shops/domain/shop.dart';
import '../domain/printer_settings.dart';
import '../domain/receipt_data.dart';
import '../presentation/receipt_widget.dart';
import 'receipt_pdf_builder.dart';

/// A printing problem with a message that is safe to show to the user.
class PrintFailure implements Exception {
  const PrintFailure(this.message);

  final String message;

  @override
  String toString() => 'PrintFailure: $message';
}

final printingServiceProvider = Provider<PrintingService>(
  (ref) => PrintingService(),
);

/// Prints receipts in one of two ways:
///  * normal printer or PDF through the system print dialog (`printing`), or
///  * ESC/POS thermal printer over network, USB or Bluetooth
///    (`flutter_thermal_printer`), using the receipt drawn as an image so
///    Amharic text prints correctly.
///
/// A printing failure never changes the sale. The caller offers a retry.
class PrintingService {
  PrintingService();

  /// Builds the thermal printer object from the saved settings.
  static Printer thermalPrinter(PrinterSettings settings) {
    final type = switch (settings.connection) {
      ThermalConnection.ble => ConnectionType.BLE,
      ThermalConnection.usb => ConnectionType.USB,
      ThermalConnection.network => ConnectionType.NETWORK,
    };
    final address = settings.connection == ThermalConnection.network
        ? '${settings.printerAddress}:${settings.printerPort}'
        : settings.printerAddress;
    return Printer(
      name: settings.printerName,
      address: address,
      connectionType: type,
    );
  }

  Future<void> printReceipt({
    required BuildContext context,
    required ReceiptData data,
    required PrinterSettings settings,
  }) async {
    if (settings.kind == PrinterKind.thermal) {
      await _printThermal(context, data, settings);
    } else {
      await _printSystem(data, settings);
    }
  }

  Future<void> _printSystem(ReceiptData data, PrinterSettings settings) async {
    try {
      final logo = await _fetchLogo(data.logoUrl);
      final bytes = await ReceiptPdfBuilder.build(
        data,
        paperWidthMm: settings.paperWidthMm,
        logoBytes: logo,
      );
      final format = ReceiptPdfBuilder.pageFormat(
        paperWidthMm: settings.paperWidthMm,
      );
      final name = data.isCopy
          ? 'COPY-${data.receiptNumber}'
          : data.receiptNumber;
      final done = await Printing.layoutPdf(
        name: name,
        format: format,
        onLayout: (_) async => bytes,
      );
      if (!done) {
        throw const PrintFailure('Printing was cancelled.');
      }
    } on PrintFailure {
      rethrow;
    } catch (_) {
      throw const PrintFailure(
        'Could not print. Check the printer and try again.',
      );
    }
  }

  Future<void> _printThermal(
    BuildContext context,
    ReceiptData data,
    PrinterSettings settings,
  ) async {
    if (!settings.hasThermalPrinter) {
      throw const PrintFailure(
        'No thermal printer is set up. Open Printer setup and choose a printer.',
      );
    }
    final thermal = FlutterThermalPrinter.instance;
    final printer = thermalPrinter(settings);
    final paperSize = settings.paperWidthMm == 58
        ? PaperSize.mm58
        : PaperSize.mm80;
    final widgetWidth = settings.paperWidthMm == 58 ? 220.0 : 300.0;

    bool connected;
    try {
      connected = await thermal.connect(printer);
    } catch (_) {
      throw const PrintFailure(
        'Could not connect to the printer. Check that it is on and nearby.',
      );
    }
    if (!connected) {
      throw const PrintFailure(
        'Could not connect to the printer. Check that it is on and nearby.',
      );
    }

    if (!context.mounted) {
      throw const PrintFailure('Printing was cancelled.');
    }
    try {
      final printed = await thermal.printWidget(
        context,
        printer: printer,
        widget: ReceiptView(data: data, width: widgetWidth),
        paperSize: paperSize,
        cutAfterPrinted: true,
      );
      if (!printed) {
        throw const PrintFailure(
          'The printer did not receive the whole receipt. Check the paper '
          'and try again.',
        );
      }
    } on PrintFailure {
      rethrow;
    } catch (_) {
      throw const PrintFailure(
        'Could not print. Check the printer and try again.',
      );
    }
  }

  /// A small sample receipt for the "Test print" button.
  ReceiptData testReceipt({
    required ShopSettings settings,
    Shop? shop,
    String cashierName = 'Test',
  }) {
    final now = DateTime.now().toUtc();
    return ReceiptData(
      brandName: settings.brandName,
      logoUrl: settings.logoUrl,
      address: settings.address,
      phone: settings.phone,
      tin: settings.tin,
      shopName: shop?.name ?? 'Test shop',
      shopAddress: shop?.address,
      shopPhone: shop?.phone,
      receiptNumber: 'TEST-0001',
      dateTime: now,
      cashierName: cashierName,
      lines: const [
        ReceiptLine(
          name: 'Test print / የሙከራ ህትመት',
          categoryName: 'Test',
          unit: 'piece',
          qtyMilli: 1000,
          unitPriceCents: 1250,
          lineTotalCents: 1250,
        ),
      ],
      subtotalCents: 1250,
      discountCents: 0,
      taxCents: 0,
      totalCents: 1250,
      paymentLabel: 'Cash',
      paymentReference: null,
      cashReceivedCents: 2000,
      changeCents: 750,
      isCash: true,
      footer: settings.receiptFooter,
      currency: settings.currency,
      isCopy: false,
    );
  }

  Future<void> testPrint({
    required BuildContext context,
    required PrinterSettings settings,
    required ShopSettings shopSettings,
    Shop? shop,
    String cashierName = 'Test',
  }) async {
    await printReceipt(
      context: context,
      data: testReceipt(
        settings: shopSettings,
        shop: shop,
        cashierName: cashierName,
      ),
      settings: settings,
    );
  }

  Future<Uint8List?> _fetchLogo(String? url) async {
    if (url == null || url.trim().isEmpty) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      if (response.statusCode != 200) return null;
      return await consolidateHttpClientResponseBytes(response);
    } catch (_) {
      // A missing logo never blocks printing.
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Formats a quantity value for a pending receipt line without floating point.
String formatReceiptQty(int milli) => Qty.milliToText(milli);
