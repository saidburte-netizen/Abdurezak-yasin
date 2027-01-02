import '../../../core/validation/validators.dart';
import '../../outdoor/domain/outdoor.dart';

DateTime? _dateOrNull(Object? value) {
  if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
  return null;
}

/// One outdoor delivery added by a sales person, with its lines.
class SalesPersonDelivery {
  const SalesPersonDelivery({
    required this.id,
    required this.shopName,
    required this.businessDate,
    required this.total,
    required this.place,
    required this.note,
    required this.createdAt,
    required this.deleted,
    required this.items,
  });

  final String id;
  final String shopName;
  final DateTime businessDate;
  final num total;
  final String? place;
  final String? note;
  final DateTime? createdAt;
  final bool deleted;
  final List<OutdoorLine> items;

  factory SalesPersonDelivery.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return SalesPersonDelivery(
      id: (map['id'] as String?) ?? '',
      shopName: (map['shop_name'] as String?) ?? '',
      businessDate:
          DateTime.tryParse((map['business_date'] as String?) ?? '') ??
          DateTime.now(),
      total: Validators.parseNumeric(map['total']),
      place: map['place'] as String?,
      note: map['note'] as String?,
      createdAt: _dateOrNull(map['created_at']),
      deleted: map['deleted_at'] != null,
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map((e) => OutdoorLine.fromMap(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}

/// One outdoor payment added by a sales person.
class SalesPersonPayment {
  const SalesPersonPayment({
    required this.id,
    required this.shopName,
    required this.businessDate,
    required this.amount,
    required this.method,
    required this.reference,
    required this.createdAt,
    required this.deleted,
  });

  final String id;
  final String shopName;
  final DateTime businessDate;
  final num amount;
  final OutdoorMethod method;
  final String? reference;
  final DateTime? createdAt;
  final bool deleted;

  factory SalesPersonPayment.fromMap(Map<String, dynamic> map) =>
      SalesPersonPayment(
        id: (map['id'] as String?) ?? '',
        shopName: (map['shop_name'] as String?) ?? '',
        businessDate:
            DateTime.tryParse((map['business_date'] as String?) ?? '') ??
            DateTime.now(),
        amount: Validators.parseNumeric(map['amount']),
        method: OutdoorMethod.fromDb(map['method']),
        reference: map['reference'] as String?,
        createdAt: _dateOrNull(map['created_at']),
        deleted: map['deleted_at'] != null,
      );
}

/// One audit action of a sales person (not a login).
class SalesPersonAction {
  const SalesPersonAction({
    required this.action,
    required this.entityType,
    required this.entityId,
    required this.at,
  });

  final String action;
  final String entityType;
  final String entityId;
  final DateTime? at;

  factory SalesPersonAction.fromMap(Map<String, dynamic> map) =>
      SalesPersonAction(
        action: (map['action'] as String?) ?? '',
        entityType: (map['entity_type'] as String?) ?? '',
        entityId: (map['entity_id'] as String?) ?? '',
        at: _dateOrNull(map['at']),
      );

  String get label {
    switch (action) {
      case 'outdoor.delivery_created':
        return 'Added an outdoor delivery';
      case 'outdoor.payment_created':
        return 'Added an outdoor payment';
      case 'login':
        return 'Signed in';
      default:
        return action.replaceAll('_', ' ').replaceAll('.', ' • ');
    }
  }
}

/// Everything one sales person did, for the admin.
class SalesPersonActivity {
  const SalesPersonActivity({
    required this.delivered,
    required this.paid,
    required this.deliveryCount,
    required this.paymentCount,
    required this.loginsCount,
    required this.deliveries,
    required this.payments,
    required this.logins,
    required this.actions,
  });

  final num delivered;
  final num paid;
  final int deliveryCount;
  final int paymentCount;
  final int loginsCount;
  final List<SalesPersonDelivery> deliveries;
  final List<SalesPersonPayment> payments;
  final List<DateTime?> logins;
  final List<SalesPersonAction> actions;

  factory SalesPersonActivity.fromMap(Map<String, dynamic> map) {
    final summary = map['summary'] is Map
        ? Map<String, dynamic>.from(map['summary'] as Map)
        : const <String, dynamic>{};
    final loginsRaw = map['logins'];
    return SalesPersonActivity(
      delivered: Validators.parseNumeric(summary['delivered']),
      paid: Validators.parseNumeric(summary['paid']),
      deliveryCount: (summary['delivery_count'] as num?)?.toInt() ?? 0,
      paymentCount: (summary['payment_count'] as num?)?.toInt() ?? 0,
      loginsCount: (summary['logins_count'] as num?)?.toInt() ?? 0,
      deliveries: (map['deliveries'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SalesPersonDelivery.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      payments: (map['payments'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SalesPersonPayment.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      logins: loginsRaw is List
          ? loginsRaw.whereType<Map>().map((e) => _dateOrNull(e['at'])).toList()
          : const [],
      actions: (map['actions'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SalesPersonAction.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}
