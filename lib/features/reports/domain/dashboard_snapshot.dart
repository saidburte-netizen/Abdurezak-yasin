import '../../../core/validation/validators.dart';
import '../../money/domain/money_entry.dart';
import 'admin_report.dart';

/// A price tag that is at or below its low stock level in one shop.
class LowStockItem {
  const LowStockItem({
    required this.name,
    required this.shopName,
    required this.remaining,
    required this.unit,
    required this.lowStockLevel,
  });

  final String name;
  final String shopName;
  final num remaining;
  final String unit;
  final num lowStockLevel;

  factory LowStockItem.fromMap(Map<String, dynamic> map) {
    return LowStockItem(
      name: (map['name'] as String?) ?? '',
      shopName: (map['shop_name'] as String?) ?? '',
      remaining: Validators.parseNumeric(map['remaining']),
      unit: (map['unit'] as String?) ?? 'piece',
      lowStockLevel: Validators.parseNumeric(map['low_stock_level']),
    );
  }
}

/// A recent receipt row on the admin dashboard.
class DashboardReceipt {
  const DashboardReceipt({
    required this.id,
    required this.receiptNumber,
    required this.total,
    required this.paymentMethod,
    required this.isVoided,
    required this.createdAt,
    required this.cashierName,
    required this.shopName,
    required this.itemsCount,
  });

  final String id;
  final String receiptNumber;
  final num total;
  final String paymentMethod;
  final bool isVoided;
  final DateTime createdAt;
  final String cashierName;
  final String shopName;
  final int itemsCount;

  String get paymentLabel {
    switch (paymentMethod) {
      case 'cash':
        return 'Cash';
      case 'telebirr':
        return 'Telebirr';
      case 'cbe_birr':
        return 'Bank (CBE Birr)';
      case 'bank_transfer':
        return 'Bank';
      default:
        return paymentMethod;
    }
  }

  factory DashboardReceipt.fromMap(Map<String, dynamic> map) {
    return DashboardReceipt(
      id: (map['id'] as String?) ?? '',
      receiptNumber: (map['receipt_number'] as String?) ?? '',
      total: Validators.parseNumeric(map['total']),
      paymentMethod: (map['payment_method'] as String?) ?? 'cash',
      isVoided: map['status'] == 'voided',
      createdAt: DashboardSnapshot.parseDate(map['created_at']).toUtc(),
      cashierName: (map['cashier_name'] as String?) ?? 'Unknown',
      shopName: (map['shop_name'] as String?) ?? 'Unknown',
      itemsCount: Validators.parseNumeric(map['items_count']).toInt(),
    );
  }
}

/// Snapshot for the real-time admin dashboard.
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.businessDate,
    required this.today,
    required this.monthTotal,
    required this.stockRemaining,
    required this.lowStockCount,
    required this.lowStockItems,
    required this.perCashier,
    required this.trend,
    required this.recentReceipts,
    this.incomeTotal = 0,
    this.expenseTotal = 0,
    this.netResult = 0,
    this.cashIncome = 0,
    this.cashExpense = 0,
    this.expectedCash = 0,
    this.moneyEntries = const [],
  });

  final DateTime businessDate;
  final ReportTotals today;
  final num monthTotal;
  final num stockRemaining;
  final int lowStockCount;
  final List<LowStockItem> lowStockItems;
  final List<ReportGroup> perCashier;
  final List<ReportGroup> trend;
  final List<DashboardReceipt> recentReceipts;
  final num incomeTotal;
  final num expenseTotal;

  /// Sales total + extra income - expenses for today.
  final num netResult;
  final num cashIncome;
  final num cashExpense;

  /// Cash in the drawer: cash sales + cash income - cash expenses.
  final num expectedCash;
  final List<MoneyEntry> moneyEntries;

  static DateTime parseDate(Object? value) {
    if (value is DateTime) return value;
    if (value is String && value.isNotEmpty) {
      try {
        return DateTime.parse(value);
      } catch (_) {}
    }
    return DateTime.now().toUtc();
  }

  factory DashboardSnapshot.fromMap(Map<String, dynamic> map) {
    List<ReportGroup> groups(Object? raw) => raw is List
        ? raw
              .whereType<Map>()
              .map((e) => ReportGroup.fromMap(Map<String, dynamic>.from(e)))
              .toList()
        : const [];
    final rawLow = map['low_stock_items'];
    final rawRecent = map['recent_receipts'];
    final rawEntries = map['money_entries'];
    final totals = ReportTotals.fromMap(map);
    final incomeTotal = Validators.parseNumeric(map['income_total']);
    final expenseTotal = Validators.parseNumeric(map['expense_total']);
    final cashIncome = Validators.parseNumeric(map['cash_income']);
    final cashExpense = Validators.parseNumeric(map['cash_expense']);
    return DashboardSnapshot(
      businessDate: parseDate(map['business_date']),
      today: totals,
      monthTotal: Validators.parseNumeric(map['month_total']),
      stockRemaining: Validators.parseNumeric(map['stock_remaining']),
      lowStockCount: Validators.parseNumeric(map['low_stock_count']).toInt(),
      lowStockItems: rawLow is List
          ? rawLow
                .whereType<Map>()
                .map((e) => LowStockItem.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      perCashier: groups(map['per_cashier']),
      trend: groups(map['trend']),
      recentReceipts: rawRecent is List
          ? rawRecent
                .whereType<Map>()
                .map(
                  (e) => DashboardReceipt.fromMap(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      incomeTotal: incomeTotal,
      expenseTotal: expenseTotal,
      netResult: map['net_result'] == null
          ? totals.total + incomeTotal - expenseTotal
          : Validators.parseNumeric(map['net_result']),
      cashIncome: cashIncome,
      cashExpense: cashExpense,
      expectedCash: map['expected_cash'] == null
          ? totals.cashTotal + cashIncome - cashExpense
          : Validators.parseNumeric(map['expected_cash']),
      moneyEntries: rawEntries is List
          ? rawEntries
                .whereType<Map>()
                .map((e) => MoneyEntry.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}
