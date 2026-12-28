/// How receipts are printed on this device.
enum PrinterKind {
  /// System print dialog: normal printers, PDF, or "Save as PDF".
  system,

  /// ESC/POS thermal printer (Bluetooth, USB or network).
  thermal,
}

enum ThermalConnection { ble, usb, network }

class PrinterSettings {
  const PrinterSettings({
    required this.kind,
    required this.paperWidthMm,
    required this.connection,
    required this.printerName,
    required this.printerAddress,
    required this.printerPort,
  });

  static const PrinterSettings defaults = PrinterSettings(
    kind: PrinterKind.system,
    paperWidthMm: 80,
    connection: ThermalConnection.network,
    printerName: '',
    printerAddress: '',
    printerPort: 9100,
  );

  final PrinterKind kind;

  /// 58 or 80 mm for thermal printers and PDF rolls.
  final int paperWidthMm;
  final ThermalConnection connection;
  final String printerName;
  final String printerAddress;
  final int printerPort;

  bool get hasThermalPrinter =>
      printerName.isNotEmpty && printerAddress.isNotEmpty;

  PrinterSettings copyWith({
    PrinterKind? kind,
    int? paperWidthMm,
    ThermalConnection? connection,
    String? printerName,
    String? printerAddress,
    int? printerPort,
  }) => PrinterSettings(
    kind: kind ?? this.kind,
    paperWidthMm: paperWidthMm ?? this.paperWidthMm,
    connection: connection ?? this.connection,
    printerName: printerName ?? this.printerName,
    printerAddress: printerAddress ?? this.printerAddress,
    printerPort: printerPort ?? this.printerPort,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'paper_width_mm': paperWidthMm,
    'connection': connection.name,
    'printer_name': printerName,
    'printer_address': printerAddress,
    'printer_port': printerPort,
  };

  factory PrinterSettings.fromJson(Map<String, dynamic> json) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    final width = (json['paper_width_mm'] as num?)?.toInt();
    return PrinterSettings(
      kind: pick(PrinterKind.values, json['kind'], PrinterKind.system),
      paperWidthMm: width == 58 ? 58 : 80,
      connection: pick(
        ThermalConnection.values,
        json['connection'],
        ThermalConnection.network,
      ),
      printerName: (json['printer_name'] as String?) ?? '',
      printerAddress: (json['printer_address'] as String?) ?? '',
      printerPort: (json['printer_port'] as num?)?.toInt() ?? 9100,
    );
  }
}
