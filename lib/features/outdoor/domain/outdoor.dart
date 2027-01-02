import '../../../core/validation/validators.dart';

enum OutdoorMethod {
  cash('cash', 'Cash'),
  bank('bank', 'Bank'),
  telebirr('telebirr', 'Telebirr');

  const OutdoorMethod(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static OutdoorMethod fromDb(Object? value) {
    for (final m in OutdoorMethod.values) {
      if (m.dbValue == value) return m;
    }
    return OutdoorMethod.cash;
  }
}

DateTime _date(Object? value) {
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value) ?? DateTime.now();
  }
  return DateTime.now();
}

/// Outdoor shop with its balance totals.
///
/// balance owed = opening balance + deliveries - payments.
/// When balance is below zero the shop paid in advance.
class OutdoorShopSummary {
  const OutdoorShopSummary({
    required this.id,
    required this.name,
    required this.ownerContact,
    required this.phone,
    required this.address,
    required this.openingBalance,
    required this.notes,
    required this.delivered,
    required this.paid,
    required this.balance,
    required this.balanceOwed,
    required this.advance,
  });

  final String id;
  final String name;
  final String? ownerContact;
  final String? phone;
  final String? address;
  final num openingBalance;
  final String? notes;
  final num delivered;
  final num paid;
  final num balance;
  final num balanceOwed;
  final num advance;

  factory OutdoorShopSummary.fromMap(Map<String, dynamic> map) {
    final opening = Validators.parseNumeric(map['opening_balance']);
    final delivered = Validators.parseNumeric(map['delivered']);
    final paid = Validators.parseNumeric(map['paid']);
    final balance = map['balance'] == null
        ? opening + delivered - paid
        : Validators.parseNumeric(map['balance']);
    return OutdoorShopSummary(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      ownerContact: map['owner_contact'] as String?,
      phone: map['phone'] as String?,
      address: map['address'] as String?,
      openingBalance: opening,
      notes: map['notes'] as String?,
      delivered: delivered,
      paid: paid,
      balance: balance,
      balanceOwed: map['balance_owed'] == null
          ? (balance > 0 ? balance : 0)
          : Validators.parseNumeric(map['balance_owed']),
      advance: map['advance'] == null
          ? (balance < 0 ? -balance : 0)
          : Validators.parseNumeric(map['advance']),
    );
  }
}

/// One line of an outdoor delivery.
class OutdoorLine {
  const OutdoorLine({
    required this.categoryName,
    required this.productId,
    required this.priceTag,
    required this.unit,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String categoryName;
  final String? productId;
  final String priceTag;
  final String unit;
  final num quantity;
  final num unitPrice;
  final num lineTotal;

  factory OutdoorLine.fromMap(Map<String, dynamic> map) => OutdoorLine(
    categoryName: (map['category_name'] as String?) ?? '',
    productId: map['product_id'] as String?,
    priceTag: (map['price_tag'] as String?) ?? '',
    unit: (map['unit'] as String?) ?? 'piece',
    quantity: Validators.parseNumeric(map['quantity']),
    unitPrice: Validators.parseNumeric(map['unit_price']),
    lineTotal: Validators.parseNumeric(map['line_total']),
  );

  Map<String, dynamic> toPayload() => {
    'category_name': categoryName,
    'product_id': productId,
    'price_tag': priceTag,
    'unit': unit,
    'quantity': quantity,
    'unit_price': unitPrice,
  };
}

class OutdoorDelivery {
  const OutdoorDelivery({
    required this.id,
    required this.shopId,
    required this.businessDate,
    required this.total,
    required this.note,
    required this.items,
    this.place,
    this.alreadyExists = false,
  });

  final String id;
  final String shopId;
  final DateTime businessDate;
  final num total;
  final String? note;
  final String? place;
  final List<OutdoorLine> items;
  final bool alreadyExists;

  factory OutdoorDelivery.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return OutdoorDelivery(
      id: map['id'] as String,
      shopId: (map['shop_id'] as String?) ?? '',
      businessDate: _date(
        map['business_date'] ?? map['delivery']?['business_date'],
      ),
      total: Validators.parseNumeric(map['total'] ?? map['delivery']?['total']),
      note: (map['note'] ?? map['delivery']?['note']) as String?,
      place: (map['place'] ?? map['delivery']?['place']) as String?,
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => OutdoorLine.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      alreadyExists: map['already_exists'] as bool? ?? false,
    );
  }

  factory OutdoorDelivery.fromRpc(Map<String, dynamic> map) {
    final delivery = map['delivery'];
    final d = delivery is Map
        ? Map<String, dynamic>.from(delivery)
        : <String, dynamic>{};
    return OutdoorDelivery.fromMap({
      ...d,
      'items': map['items'] ?? const [],
      'already_exists': map['already_exists'] ?? false,
    });
  }
}

class OutdoorPayment {
  const OutdoorPayment({
    required this.id,
    required this.shopId,
    required this.businessDate,
    required this.amount,
    required this.method,
    required this.reference,
    this.alreadyExists = false,
  });

  final String id;
  final String shopId;
  final DateTime businessDate;
  final num amount;
  final OutdoorMethod method;
  final String? reference;
  final bool alreadyExists;

  factory OutdoorPayment.fromMap(Map<String, dynamic> map) => OutdoorPayment(
    id: map['id'] as String,
    shopId: (map['shop_id'] as String?) ?? '',
    businessDate: _date(map['business_date']),
    amount: Validators.parseNumeric(map['amount']),
    method: OutdoorMethod.fromDb(map['method']),
    reference: map['reference'] as String?,
    alreadyExists: map['already_exists'] as bool? ?? false,
  );
}

/// One row of the shop statement with the running balance after it.
class OutdoorStatementEntry {
  const OutdoorStatementEntry({
    required this.id,
    required this.kind,
    required this.businessDate,
    required this.description,
    required this.amount,
    required this.method,
    required this.reference,
    required this.runningBalance,
    this.place,
    this.createdByName,
    this.items = const [],
  });

  final String id;
  final String kind; // delivery or payment
  final DateTime businessDate;
  final String description;
  final num amount;
  final OutdoorMethod? method;
  final String? reference;
  final String? place;
  final String? createdByName;
  final List<OutdoorLine> items;
  final num runningBalance;

  bool get isDelivery => kind == 'delivery';

  factory OutdoorStatementEntry.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return OutdoorStatementEntry(
      id: map['id'] as String,
      kind: (map['kind'] as String?) ?? 'delivery',
      businessDate: _date(map['business_date']),
      description: (map['description'] as String?) ?? '',
      amount: Validators.parseNumeric(map['amount']),
      method: map['method'] == null
          ? null
          : OutdoorMethod.fromDb(map['method']),
      reference: map['reference'] as String?,
      place: map['place'] as String?,
      createdByName: map['created_by_name'] as String?,
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => OutdoorLine.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      runningBalance: Validators.parseNumeric(map['running_balance']),
    );
  }
}

class OutdoorStatement {
  const OutdoorStatement({
    required this.shop,
    required this.openingBalance,
    required this.delivered,
    required this.paid,
    required this.balance,
    required this.balanceOwed,
    required this.advance,
    required this.entries,
  });

  final OutdoorShopSummary shop;
  final num openingBalance;
  final num delivered;
  final num paid;
  final num balance;
  final num balanceOwed;
  final num advance;
  final List<OutdoorStatementEntry> entries;

  factory OutdoorStatement.fromMap(Map<String, dynamic> map) {
    final shop = OutdoorShopSummary.fromMap({
      ...Map<String, dynamic>.from(map['shop'] as Map? ?? const {}),
      'opening_balance': map['opening_balance'],
      'delivered': map['delivered'],
      'paid': map['paid'],
      'balance': map['balance'],
      'balance_owed': map['balance_owed'],
      'advance': map['advance'],
    });
    return OutdoorStatement(
      shop: shop,
      openingBalance: Validators.parseNumeric(map['opening_balance']),
      delivered: Validators.parseNumeric(map['delivered']),
      paid: Validators.parseNumeric(map['paid']),
      balance: Validators.parseNumeric(map['balance']),
      balanceOwed: Validators.parseNumeric(map['balance_owed']),
      advance: Validators.parseNumeric(map['advance']),
      entries: (map['entries'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (e) => OutdoorStatementEntry.fromMap(Map<String, dynamic>.from(e)),
          )
          .toList(),
    );
  }
}

class OutdoorReportSummary {
  const OutdoorReportSummary({
    required this.openingBalance,
    required this.delivered,
    required this.paid,
    required this.balance,
    required this.balanceOwed,
    required this.advance,
  });

  final num openingBalance;
  final num delivered;
  final num paid;
  final num balance;
  final num balanceOwed;
  final num advance;

  factory OutdoorReportSummary.fromMap(Map<String, dynamic> map) =>
      OutdoorReportSummary(
        openingBalance: Validators.parseNumeric(map['opening_balance']),
        delivered: Validators.parseNumeric(map['delivered']),
        paid: Validators.parseNumeric(map['paid']),
        balance: Validators.parseNumeric(map['balance']),
        balanceOwed: Validators.parseNumeric(map['balance_owed']),
        advance: Validators.parseNumeric(map['advance']),
      );
}

class OutdoorShopReport {
  const OutdoorShopReport({
    required this.id,
    required this.name,
    required this.openingBalance,
    required this.delivered,
    required this.paid,
    required this.balance,
    required this.balanceOwed,
    required this.advance,
  });

  final String id;
  final String name;
  final num openingBalance;
  final num delivered;
  final num paid;
  final num balance;
  final num balanceOwed;
  final num advance;

  factory OutdoorShopReport.fromMap(Map<String, dynamic> map) =>
      OutdoorShopReport(
        id: map['id'] as String,
        name: (map['name'] as String?) ?? '',
        openingBalance: Validators.parseNumeric(map['opening_balance']),
        delivered: Validators.parseNumeric(map['delivered']),
        paid: Validators.parseNumeric(map['paid']),
        balance: Validators.parseNumeric(map['balance']),
        balanceOwed: Validators.parseNumeric(map['balance_owed']),
        advance: Validators.parseNumeric(map['advance']),
      );
}

class OutdoorDayReport {
  const OutdoorDayReport({
    required this.date,
    required this.delivered,
    required this.paid,
  });

  final DateTime date;
  final num delivered;
  final num paid;

  factory OutdoorDayReport.fromMap(Map<String, dynamic> map) =>
      OutdoorDayReport(
        date: _date(map['date']),
        delivered: Validators.parseNumeric(map['delivered']),
        paid: Validators.parseNumeric(map['paid']),
      );
}

class OutdoorReportEntry {
  const OutdoorReportEntry({
    required this.id,
    required this.kind,
    required this.shopId,
    required this.shopName,
    required this.businessDate,
    required this.amount,
    required this.description,
    required this.method,
    required this.reference,
    this.place,
    this.createdByName,
    this.items = const [],
  });

  final String id;
  final String kind;
  final String shopId;
  final String shopName;
  final DateTime businessDate;
  final num amount;
  final String description;
  final OutdoorMethod? method;
  final String? reference;
  final String? place;
  final String? createdByName;
  final List<OutdoorLine> items;

  bool get isDelivery => kind == 'delivery';

  factory OutdoorReportEntry.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return OutdoorReportEntry(
      id: map['id'] as String,
      kind: (map['kind'] as String?) ?? 'delivery',
      shopId: (map['shop_id'] as String?) ?? '',
      shopName: (map['shop_name'] as String?) ?? '',
      businessDate: _date(map['business_date']),
      amount: Validators.parseNumeric(map['amount']),
      description: (map['description'] as String?) ?? '',
      method: map['method'] == null
          ? null
          : OutdoorMethod.fromDb(map['method']),
      reference: map['reference'] as String?,
      place: map['place'] as String?,
      createdByName: map['created_by_name'] as String?,
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => OutdoorLine.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}

class OutdoorReport {
  const OutdoorReport({
    required this.from,
    required this.to,
    required this.shopId,
    required this.summary,
    required this.byShop,
    required this.byDay,
    required this.entries,
  });

  final DateTime from;
  final DateTime to;
  final String? shopId;
  final OutdoorReportSummary summary;
  final List<OutdoorShopReport> byShop;
  final List<OutdoorDayReport> byDay;
  final List<OutdoorReportEntry> entries;

  factory OutdoorReport.fromMap(Map<String, dynamic> map) => OutdoorReport(
    from: _date(map['from']),
    to: _date(map['to']),
    shopId: map['shop_id'] as String?,
    summary: OutdoorReportSummary.fromMap(
      Map<String, dynamic>.from(map['summary'] as Map? ?? const {}),
    ),
    byShop: (map['by_shop'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => OutdoorShopReport.fromMap(Map<String, dynamic>.from(e)))
        .toList(),
    byDay: (map['by_day'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => OutdoorDayReport.fromMap(Map<String, dynamic>.from(e)))
        .toList(),
    entries: (map['entries'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => OutdoorReportEntry.fromMap(Map<String, dynamic>.from(e)))
        .toList(),
  );
}

class OutdoorReportFilter {
  const OutdoorReportFilter({
    required this.from,
    required this.to,
    this.shopId,
  });

  final DateTime from;
  final DateTime to;
  final String? shopId;

  @override
  bool operator ==(Object other) =>
      other is OutdoorReportFilter &&
      other.from == from &&
      other.to == to &&
      other.shopId == shopId;

  @override
  int get hashCode => Object.hash(from, to, shopId);
}
