import '../../sales/domain/pending_sale.dart';
import '../../sales/domain/sale.dart';
import '../../settings/domain/shop_settings.dart';
import '../../shops/domain/shop.dart';

/// One printed line on a receipt.
class ReceiptLine {
  const ReceiptLine({
    required this.name,
    required this.categoryName,
    required this.unit,
    required this.qtyMilli,
    required this.unitPriceCents,
    required this.lineTotalCents,
  });

  final String name;
  final String categoryName;
  final String unit;
  final int qtyMilli;
  final int unitPriceCents;
  final int lineTotalCents;

  factory ReceiptLine.fromSaleItem(SaleItem item) => ReceiptLine(
    name: item.productName,
    categoryName: item.categoryName,
    unit: item.unit,
    qtyMilli: (item.quantity * 1000).round(),
    unitPriceCents: (item.unitPrice * 100).round(),
    lineTotalCents: (item.lineTotal * 100).round(),
  );

  factory ReceiptLine.fromSnapshot(Map<String, dynamic> map) {
    return ReceiptLine(
      name: (map['name'] as String?) ?? '',
      categoryName: (map['category_name'] as String?) ?? '',
      unit: (map['unit'] as String?) ?? '',
      qtyMilli: _num(map['quantity']) == 0
          ? 0
          : (_num(map['quantity']) * 1000).round(),
      unitPriceCents: (_num(map['unit_price']) * 100).round(),
      lineTotalCents: (_num(map['line_total']) * 100).round(),
    );
  }

  Map<String, dynamic> toCacheMap() => {
    'name': name,
    'category_name': categoryName,
    'unit': unit,
    'qty_milli': qtyMilli,
    'unit_price_cents': unitPriceCents,
    'line_total_cents': lineTotalCents,
  };

  factory ReceiptLine.fromCacheMap(Map<String, dynamic> map) {
    return ReceiptLine(
      name: (map['name'] as String?) ?? '',
      categoryName: (map['category_name'] as String?) ?? '',
      unit: (map['unit'] as String?) ?? '',
      qtyMilli: _num(map['qty_milli']).round(),
      unitPriceCents: _num(map['unit_price_cents']).round(),
      lineTotalCents: _num(map['line_total_cents']).round(),
    );
  }

  static num _num(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? 0;
    return 0;
  }
}

/// Everything needed to draw or print one receipt.
class ReceiptData {
  const ReceiptData({
    required this.brandName,
    required this.logoUrl,
    required this.address,
    required this.phone,
    required this.tin,
    required this.shopName,
    required this.shopAddress,
    required this.shopPhone,
    required this.receiptNumber,
    required this.dateTime,
    required this.cashierName,
    required this.lines,
    required this.subtotalCents,
    required this.discountCents,
    required this.taxCents,
    required this.totalCents,
    required this.paymentLabel,
    required this.paymentReference,
    required this.cashReceivedCents,
    required this.changeCents,
    required this.isCash,
    required this.footer,
    required this.currency,
    this.paymentPhotoPath,
    this.isCopy = false,
    this.isEdited = false,
    this.isPending = false,
    this.isPreview = false,
    this.isVoided = false,
    this.voidReason,
  });

  final String brandName;
  final String? logoUrl;
  final String? address;
  final String? phone;
  final String? tin;
  final String shopName;
  final String? shopAddress;
  final String? shopPhone;
  final String receiptNumber;
  final DateTime dateTime;
  final String cashierName;
  final List<ReceiptLine> lines;
  final int subtotalCents;
  final int discountCents;
  final int taxCents;
  final int totalCents;
  final String paymentLabel;
  final String? paymentReference;
  final int cashReceivedCents;
  final int changeCents;
  final bool isCash;
  final String footer;
  final String currency;

  /// Private storage path of the transfer photo, when there is one.
  final String? paymentPhotoPath;
  final bool isCopy;
  final bool isEdited;
  final bool isPending;

  /// True for the preview shown before the sale is saved.
  final bool isPreview;
  final bool isVoided;
  final String? voidReason;

  static num _num(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? 0;
    return 0;
  }

  static DateTime _date(Object? value, DateTime fallback) {
    if (value is DateTime) return value.toUtc();
    if (value is String && value.isNotEmpty) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    return fallback;
  }

  /// Builds the receipt of a saved sale. When the sale has a receipt
  /// snapshot, the snapshot is used so later settings or price changes never
  /// alter old receipts. Old sales without a snapshot are built from the
  /// stored data as far as possible.
  factory ReceiptData.fromSale({
    required SaleWithItems sale,
    ShopSettings settings = ShopSettings.defaults,
    Shop? shop,
    String cashierName = '',
    bool isCopy = false,
  }) {
    final s = sale.sale;
    final snapshot = s.receiptSnapshot;
    if (snapshot != null && snapshot.isNotEmpty) {
      final rawLines = snapshot['lines'];
      final lines = <ReceiptLine>[];
      if (rawLines is List) {
        for (final raw in rawLines) {
          if (raw is Map) {
            lines.add(ReceiptLine.fromSnapshot(Map<String, dynamic>.from(raw)));
          }
        }
      }
      final method = PaymentMethod.fromDb(snapshot['payment_method']);
      final totalCents = (_num(snapshot['total']) * 100).round();
      final cashCents = (_num(snapshot['cash_received']) * 100).round();
      final changeCents = (_num(snapshot['change_amount']) * 100).round();
      return ReceiptData(
        brandName: _text(snapshot['brand_name']) ?? 'Alfiya',
        logoUrl: _text(snapshot['logo_url']),
        address: _text(snapshot['address']),
        phone: _text(snapshot['phone']),
        tin: _text(snapshot['tin']),
        shopName: _text(snapshot['shop_name']) ?? s.shopName ?? '',
        shopAddress: _text(snapshot['shop_address']),
        shopPhone: _text(snapshot['shop_phone']),
        receiptNumber: _text(snapshot['receipt_number']) ?? s.receiptNumber,
        dateTime: _date(snapshot['created_at'], s.createdAt),
        cashierName:
            _text(snapshot['cashier_name']) ?? s.cashierName ?? cashierName,
        lines: lines,
        subtotalCents: (_num(snapshot['subtotal']) * 100).round(),
        discountCents: (_num(snapshot['discount_amount']) * 100).round(),
        taxCents: (_num(snapshot['tax_amount']) * 100).round(),
        totalCents: totalCents,
        paymentLabel: method.label,
        paymentReference: _text(snapshot['payment_reference']),
        cashReceivedCents: cashCents,
        changeCents: changeCents,
        isCash: method.isCash,
        footer: _text(snapshot['receipt_footer']) ?? '',
        currency: _text(snapshot['currency']) ?? 'ETB',
        paymentPhotoPath:
            _text(snapshot['payment_photo_path']) ?? s.paymentPhotoPath,
        isCopy: isCopy,
        isEdited: snapshot['edited'] == true || s.receiptEdited,
        isVoided: s.isVoided,
        voidReason: s.voidReason,
      );
    }

    final shopName = shop?.name;
    return ReceiptData(
      brandName: settings.brandName,
      logoUrl: settings.logoUrl,
      address: settings.address,
      phone: settings.phone,
      tin: settings.tin,
      shopName: (shopName != null && shopName.isNotEmpty)
          ? shopName
          : (s.shopName ?? ''),
      shopAddress: shop?.address,
      shopPhone: shop?.phone,
      receiptNumber: s.receiptNumber,
      dateTime: s.createdAt,
      cashierName: cashierName.isNotEmpty ? cashierName : (s.cashierName ?? ''),
      lines: sale.items.map(ReceiptLine.fromSaleItem).toList(),
      subtotalCents: s.subtotalCents,
      discountCents: s.discountCents,
      taxCents: s.taxCents,
      totalCents: s.totalCents,
      paymentLabel: s.paymentMethod.label,
      paymentReference: s.paymentReference,
      cashReceivedCents: s.cashReceivedCents,
      changeCents: s.changeCents,
      isCash: s.paymentMethod.isCash,
      footer: settings.receiptFooter,
      currency: settings.currency,
      paymentPhotoPath: s.paymentPhotoPath,
      isCopy: isCopy,
      isVoided: s.isVoided,
      voidReason: s.voidReason,
    );
  }

  static String? _text(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }

  factory ReceiptData.fromPending({
    required PendingSale sale,
    required ShopSettings settings,
    required Shop shop,
    bool isCopy = false,
    bool isPreview = false,
  }) {
    return ReceiptData(
      brandName: settings.brandName,
      logoUrl: settings.logoUrl,
      address: settings.address,
      phone: settings.phone,
      tin: settings.tin,
      shopName: shop.name.isNotEmpty ? shop.name : sale.shopName,
      shopAddress: shop.address,
      shopPhone: shop.phone,
      receiptNumber: isPreview ? 'PREVIEW' : sale.tempNumber,
      dateTime: sale.soldAt,
      cashierName: sale.cashierName,
      lines: sale.items.map(ReceiptLine.fromSaleItem).toList(),
      subtotalCents: sale.subtotalCents,
      discountCents: sale.discountCents,
      taxCents: sale.taxCents,
      totalCents: sale.totalCents,
      paymentLabel: sale.method.label,
      paymentReference: sale.reference,
      cashReceivedCents: sale.cashReceivedCents,
      changeCents: sale.changeCents,
      isCash: sale.method.isCash,
      footer: settings.receiptFooter,
      currency: settings.currency,
      paymentPhotoPath: sale.paymentPhotoPath,
      isCopy: isCopy,
      isEdited: false,
      isPending: !isPreview,
      isPreview: isPreview,
    );
  }

  ReceiptData asCopy() => ReceiptData(
    brandName: brandName,
    logoUrl: logoUrl,
    address: address,
    phone: phone,
    tin: tin,
    shopName: shopName,
    shopAddress: shopAddress,
    shopPhone: shopPhone,
    receiptNumber: receiptNumber,
    dateTime: dateTime,
    cashierName: cashierName,
    lines: lines,
    subtotalCents: subtotalCents,
    discountCents: discountCents,
    taxCents: taxCents,
    totalCents: totalCents,
    paymentLabel: paymentLabel,
    paymentReference: paymentReference,
    cashReceivedCents: cashReceivedCents,
    changeCents: changeCents,
    isCash: isCash,
    footer: footer,
    currency: currency,
    paymentPhotoPath: paymentPhotoPath,
    isCopy: true,
    isEdited: isEdited,
    isPending: isPending,
    isPreview: isPreview,
    isVoided: isVoided,
    voidReason: voidReason,
  );
}
