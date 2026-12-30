import '../../../core/validation/validators.dart';
import '../../money/domain/money_entry.dart';

/// Totals for a set of completed sales.
class ReportTotals {
  const ReportTotals({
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
    required this.itemsSold,
  });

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
  final num netResult;
  final num cashIncome;
  final num cashExpense;
  final num itemsSold;

  static const ReportTotals empty = ReportTotals(
    salesCount: 0,
    voidedCount: 0,
    voidedTotal: 0,
    subtotal: 0,
    discount: 0,
    tax: 0,
    total: 0,
    cashTotal: 0,
    bankTotal: 0,
    telebirrTotal: 0,
    transferTotal: 0,
    incomeTotal: 0,
    expenseTotal: 0,
    netResult: 0,
    cashIncome: 0,
    cashExpense: 0,
    itemsSold: 0,
  );

  factory ReportTotals.fromMap(Map<String, dynamic> map) {
    return ReportTotals(
      salesCount: Validators.parseNumeric(map['sales_count']).toInt(),
      voidedCount: Validators.parseNumeric(map['voided_count']).toInt(),
      voidedTotal: Validators.parseNumeric(map['voided_total']),
      subtotal: Validators.parseNumeric(map['subtotal']),
      discount: Validators.parseNumeric(map['discount']),
      tax: Validators.parseNumeric(map['tax']),
      total: Validators.parseNumeric(map['total']),
      cashTotal: Validators.parseNumeric(map['cash_total']),
      bankTotal: Validators.parseNumeric(map['bank_total']),
      telebirrTotal: Validators.parseNumeric(map['telebirr_total']),
      transferTotal: Validators.parseNumeric(map['transfer_total']),
      incomeTotal: Validators.parseNumeric(map['income_total']),
      expenseTotal: Validators.parseNumeric(map['expense_total']),
      netResult: Validators.parseNumeric(map['net_result']),
      cashIncome: Validators.parseNumeric(map['cash_income']),
      cashExpense: Validators.parseNumeric(map['cash_expense']),
      itemsSold: Validators.parseNumeric(map['items_sold']),
    );
  }
}

/// A row grouped by shop, by cashier or by day.
class ReportGroup {
  const ReportGroup({
    required this.id,
    required this.name,
    required this.salesCount,
    required this.total,
    required this.cashTotal,
    required this.bankTotal,
    required this.telebirrTotal,
    required this.transferTotal,
    required this.itemsSold,
    this.incomeTotal = 0,
    this.expenseTotal = 0,
    this.date,
  });

  final String id;
  final String name;
  final DateTime? date;
  final int salesCount;
  final num total;
  final num cashTotal;
  final num bankTotal;
  final num telebirrTotal;
  final num transferTotal;
  final num itemsSold;
  final num incomeTotal;
  final num expenseTotal;

  factory ReportGroup.fromMap(Map<String, dynamic> map) {
    final date = map['date'];
    return ReportGroup(
      id: (map['id'] as String?) ?? (date is String ? date : ''),
      name: (map['name'] as String?) ?? (date is String ? date : ''),
      date: date is String ? DateTime.parse(date) : null,
      salesCount: Validators.parseNumeric(map['sales_count']).toInt(),
      total: Validators.parseNumeric(map['total']),
      cashTotal: Validators.parseNumeric(map['cash_total']),
      bankTotal: Validators.parseNumeric(map['bank_total']),
      telebirrTotal: Validators.parseNumeric(map['telebirr_total']),
      transferTotal: Validators.parseNumeric(map['transfer_total']),
      itemsSold: Validators.parseNumeric(map['items_sold']),
      incomeTotal: Validators.parseNumeric(map['income_total']),
      expenseTotal: Validators.parseNumeric(map['expense_total']),
    );
  }
}

/// Sold quantity and amount for one price tag.
class ReportPriceTag {
  const ReportPriceTag({
    required this.name,
    required this.categoryName,
    required this.unit,
    required this.quantity,
    required this.amount,
  });

  final String name;
  final String categoryName;
  final String unit;
  final num quantity;
  final num amount;

  factory ReportPriceTag.fromMap(Map<String, dynamic> map) {
    return ReportPriceTag(
      name: (map['name'] as String?) ?? '',
      categoryName: (map['category_name'] as String?) ?? '',
      unit: (map['unit'] as String?) ?? 'piece',
      quantity: Validators.parseNumeric(map['quantity']),
      amount: Validators.parseNumeric(map['amount']),
    );
  }
}

/// Period report for admins: overall, per shop, per cashier, per day and
/// per price tag.
class AdminReport {
  const AdminReport({
    required this.from,
    required this.to,
    required this.summary,
    required this.byCashier,
    required this.byShop,
    required this.byDay,
    required this.byPriceTag,
    this.entries = const [],
  });

  final DateTime from;
  final DateTime to;
  final ReportTotals summary;
  final List<ReportGroup> byCashier;
  final List<ReportGroup> byShop;
  final List<ReportGroup> byDay;
  final List<ReportPriceTag> byPriceTag;
  final List<MoneyEntry> entries;

  factory AdminReport.fromMap(Map<String, dynamic> map) {
    List<ReportGroup> groups(Object? raw) => raw is List
        ? raw
              .whereType<Map>()
              .map((e) => ReportGroup.fromMap(Map<String, dynamic>.from(e)))
              .toList()
        : const [];
    final rawTags = map['by_price_tag'];
    final rawEntries = map['entries'];
    return AdminReport(
      from: DateTime.parse(map['from'] as String),
      to: DateTime.parse(map['to'] as String),
      summary: ReportTotals.fromMap(
        Map<String, dynamic>.from((map['summary'] as Map?) ?? const {}),
      ),
      byCashier: groups(map['by_cashier']),
      byShop: groups(map['by_shop']),
      byDay: groups(map['by_day']),
      byPriceTag: rawTags is List
          ? rawTags
                .whereType<Map>()
                .map(
                  (e) => ReportPriceTag.fromMap(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      entries: rawEntries is List
          ? rawEntries
                .whereType<Map>()
                .map((e) => MoneyEntry.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}
