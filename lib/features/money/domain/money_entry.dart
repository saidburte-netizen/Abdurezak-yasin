import '../../../core/validation/validators.dart';

/// Expense or extra income. Extra income is separate from sales.
enum MoneyEntryType {
  expense('expense', 'Expense'),
  income('income', 'Income');

  const MoneyEntryType(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static MoneyEntryType fromDb(Object? value) =>
      value == 'income' ? MoneyEntryType.income : MoneyEntryType.expense;
}

/// How the money was paid or received: Cash, Bank or Telebirr.
enum MoneyPaidBy {
  cash('cash', 'Cash'),
  bank('bank', 'Bank'),
  telebirr('telebirr', 'Telebirr');

  const MoneyPaidBy(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static MoneyPaidBy fromDb(Object? value) {
    for (final p in MoneyPaidBy.values) {
      if (p.dbValue == value) return p;
    }
    return MoneyPaidBy.cash;
  }
}

/// One expense or extra income entry. Mirrors `public.money_entries`.
class MoneyEntry {
  const MoneyEntry({
    required this.id,
    required this.shopId,
    required this.recordedBy,
    required this.recordedByName,
    required this.entryType,
    required this.amount,
    required this.reason,
    required this.paidBy,
    required this.isVoided,
    required this.businessDate,
    required this.recordedAt,
    this.voidedAt,
    this.voidReason,
    this.shopName,
    this.isPending = false,
    this.pendingError,
  });

  final String id;
  final String shopId;
  final String? shopName;
  final String recordedBy;
  final String recordedByName;
  final MoneyEntryType entryType;
  final num amount;
  final String reason;
  final MoneyPaidBy paidBy;
  final bool isVoided;
  final DateTime businessDate;
  final DateTime recordedAt;
  final DateTime? voidedAt;
  final String? voidReason;

  /// True for an entry kept on this device and not synced yet.
  final bool isPending;
  final String? pendingError;

  /// True when the entry counts in totals.
  bool get isActive => !isVoided && !isPending;

  int get amountCents => (amount * 100).round();

  factory MoneyEntry.fromMap(Map<String, dynamic> map) {
    final profile = map['recorded_by_profile'] ?? map['profiles'];
    final shop = map['shops'];
    return MoneyEntry(
      id: map['id'] as String,
      shopId: (map['shop_id'] as String?) ?? '',
      shopName: shop is Map
          ? shop['name'] as String?
          : (map['shop_name'] as String?),
      recordedBy: (map['recorded_by'] as String?) ?? '',
      recordedByName: profile is Map
          ? (profile['full_name'] as String?) ?? 'Unknown'
          : (map['recorded_by_name'] as String?) ?? 'Unknown',
      entryType: MoneyEntryType.fromDb(map['entry_type']),
      amount: Validators.parseNumeric(map['amount']),
      reason: (map['reason'] as String?) ?? '',
      paidBy: MoneyPaidBy.fromDb(map['paid_by']),
      isVoided: map['status'] == 'voided',
      businessDate: DateTime.parse(map['business_date'] as String),
      recordedAt: DateTime.parse(map['recorded_at'] as String).toUtc(),
      voidedAt: map['voided_at'] == null
          ? null
          : DateTime.parse(map['voided_at'] as String).toUtc(),
      voidReason: map['void_reason'] as String?,
    );
  }

  MoneyEntry copyWith({bool? isPending, String? pendingError}) => MoneyEntry(
    id: id,
    shopId: shopId,
    shopName: shopName,
    recordedBy: recordedBy,
    recordedByName: recordedByName,
    entryType: entryType,
    amount: amount,
    reason: reason,
    paidBy: paidBy,
    isVoided: isVoided,
    businessDate: businessDate,
    recordedAt: recordedAt,
    voidedAt: voidedAt,
    voidReason: voidReason,
    isPending: isPending ?? this.isPending,
    pendingError: pendingError ?? this.pendingError,
  );

  Map<String, dynamic> toCacheMap() => {
    'id': id,
    'shop_id': shopId,
    'shop_name': shopName,
    'recorded_by': recordedBy,
    'recorded_by_name': recordedByName,
    'entry_type': entryType.dbValue,
    'amount': amount,
    'reason': reason,
    'paid_by': paidBy.dbValue,
    'status': isVoided ? 'voided' : 'active',
    'business_date': businessDate.toIso8601String().substring(0, 10),
    'recorded_at': recordedAt.toIso8601String(),
    'voided_at': voidedAt?.toIso8601String(),
    'void_reason': voidReason,
  };
}
