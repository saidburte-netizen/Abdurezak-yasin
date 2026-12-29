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
    this.isCopy = false,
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
  final bool isCopy;
  final bool isPending;

  /// True for the preview shown before the sale is saved.
  final bool isPreview;
  final bool isVoided;
  final String? voidReason;

  factory ReceiptData.fromSale({
    required SaleWithItems sale,
    required ShopSettings settings,
    required Shop shop,
    required String cashierName,
    bool isCopy = false,
  }) {
    final s = sale.sale;
    return ReceiptData(
      brandName: settings.brandName,
      logoUrl: settings.logoUrl,
      address: settings.address,
      phone: settings.phone,
      tin: settings.tin,
      shopName: shop.name,
      shopAddress: shop.address,
      shopPhone: shop.phone,
      receiptNumber: s.receiptNumber,
      dateTime: s.createdAt,
      cashierName: cashierName,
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
      isCopy: isCopy,
      isVoided: s.isVoided,
      voidReason: s.voidReason,
    );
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
      isCopy: isCopy,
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
    isCopy: true,
    isPending: isPending,
    isPreview: isPreview,
    isVoided: isVoided,
    voidReason: voidReason,
  );
}
