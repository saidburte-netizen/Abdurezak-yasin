import '../../../core/validation/validators.dart';
import '../../money/domain/money_entry.dart';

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
    this.incomeTotal = 0,
    this.expenseTotal = 0,
    this.netResult = 0,
    this.cashIncome = 0,
    this.cashExpense = 0,
    this.entries = const [],
    this.expectedCashOverride,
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
  final num incomeTotal;
  final num expenseTotal;

  /// Sales total + extra income - expenses.
  final num netResult;
  final num cashIncome;
  final num cashExpense;

  /// Cash in the drawer: cash sales + cash income - cash expenses.
  /// Bank and Telebirr entries do not change it.
  final num? expectedCashOverride;
  num get expectedCash =>
      expectedCashOverride ?? (cashTotal + cashIncome - cashExpense);
  final List<MoneyEntry> entries;
  final num itemsSold;
  final List<DayReportItem> items;
  final num countedCash;
  final num difference;
  final DateTime? closedAt;
  final String? note;

  bool get isClosed => closedAt != null;

  factory DayReport.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    final rawEntries = map['entries'];
    final cashTotal = Validators.parseNumeric(map['cash_total']);
    final cashIncome = Validators.parseNumeric(map['cash_income']);
    final cashExpense = Validators.parseNumeric(map['cash_expense']);
    final incomeTotal = Validators.parseNumeric(map['income_total']);
    final expenseTotal = Validators.parseNumeric(map['expense_total']);
    final total = Validators.parseNumeric(map['total']);
    final expected = map['expected_cash'] == null
        ? cashTotal + cashIncome - cashExpense
        : Validators.parseNumeric(map['expected_cash']);
    final netResult = map['net_result'] == null
        ? total + incomeTotal - expenseTotal
        : Validators.parseNumeric(map['net_result']);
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
      total: total,
      cashTotal: cashTotal,
      bankTotal: Validators.parseNumeric(map['bank_total']),
      telebirrTotal: Validators.parseNumeric(map['telebirr_total']),
      transferTotal: Validators.parseNumeric(map['transfer_total']),
      incomeTotal: incomeTotal,
      expenseTotal: expenseTotal,
      netResult: netResult,
      cashIncome: cashIncome,
      cashExpense: cashExpense,
      expectedCashOverride: expected,
      entries: rawEntries is List
          ? rawEntries
                .whereType<Map>()
                .map((e) => MoneyEntry.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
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
