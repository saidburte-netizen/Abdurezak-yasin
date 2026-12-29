import '../../../core/validation/validators.dart';

/// One price tag line in the cashier day report.
class DayReportItem {
  const DayReportItem({
    required this.productId,
    required this.name,
    required this.categoryName,
    required this.unit,
    required this.price,
    required this.sold,
    required this.soldAmount,
    required this.received,
    required this.remaining,
  });

  final String productId;
  final String name;
  final String categoryName;
  final String unit;
  final num price;
  final num sold;
  final num soldAmount;
  final num received;
  final num remaining;

  factory DayReportItem.fromMap(Map<String, dynamic> map) {
    return DayReportItem(
      productId: map['product_id'] as String,
      name: (map['name'] as String?) ?? '',
      categoryName: (map['category_name'] as String?) ?? '',
      unit: (map['unit'] as String?) ?? 'piece',
      price: Validators.parseNumeric(map['price']),
      sold: Validators.parseNumeric(map['sold']),
      soldAmount: Validators.parseNumeric(map['sold_amount']),
      received: Validators.parseNumeric(map['received']),
      remaining: Validators.parseNumeric(map['remaining']),
    );
  }
}

/// Day report for one shop, one day and one cashier (or the whole shop).
class DayReport {
  const DayReport({
    required this.shopId,
    required this.shopName,
    required this.businessDate,
    required this.cashierId,
    required this.cashierName,
    required this.salesCount,
    required this.voidedCount,
    required this.voidedTotal,
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
    required this.cashTotal,
    required this.bankTotal,
    required this.telebirrTotal,
    required this.transferTotal,
    required this.itemsSold,
    required this.items,
    required this.countedCash,
    required this.difference,
    required this.closedAt,
    required this.note,
  });

  final String shopId;
  final String shopName;
  final DateTime businessDate;
  final String? cashierId;
  final String? cashierName;
  final int salesCount;
  final int voidedCount;
  final num voidedTotal;
  final num subtotal;
  final num discount;
  final num tax;
  final num total;
  final num cashTotal;
  final num bankTotal;
  final num telebirrTotal;
  final num transferTotal;
  final num itemsSold;
  final List<DayReportItem> items;
  final num countedCash;
  final num difference;
  final DateTime? closedAt;
  final String? note;

  bool get isClosed => closedAt != null;

  /// Expected cash in the drawer: cash from completed sales.
  num get expectedCash => cashTotal;

  factory DayReport.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return DayReport(
      shopId: map['shop_id'] as String,
      shopName: (map['shop_name'] as String?) ?? '',
      businessDate: DateTime.parse(map['business_date'] as String),
      cashierId: map['cashier_id'] as String?,
      cashierName: map['cashier_name'] as String?,
      salesCount: (Validators.parseNumeric(map['sales_count'])).toInt(),
      voidedCount: (Validators.parseNumeric(map['voided_count'])).toInt(),
      voidedTotal: Validators.parseNumeric(map['voided_total']),
      subtotal: Validators.parseNumeric(map['subtotal']),
      discount: Validators.parseNumeric(map['discount']),
      tax: Validators.parseNumeric(map['tax']),
      total: Validators.parseNumeric(map['total']),
      cashTotal: Validators.parseNumeric(map['cash_total']),
      bankTotal: Validators.parseNumeric(map['bank_total']),
      telebirrTotal: Validators.parseNumeric(map['telebirr_total']),
      transferTotal: Validators.parseNumeric(map['transfer_total']),
      itemsSold: Validators.parseNumeric(map['items_sold']),
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => DayReportItem.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      countedCash: Validators.parseNumeric(map['counted_cash']),
      difference: Validators.parseNumeric(map['difference']),
      closedAt: map['closed_at'] == null
          ? null
          : DateTime.parse(map['closed_at'] as String).toUtc(),
      note: map['note'] as String?,
    );
  }
}
