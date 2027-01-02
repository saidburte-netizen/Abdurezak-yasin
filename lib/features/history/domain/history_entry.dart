/// Entity names used by admin_save_record, admin_delete_record and
/// admin_restore_record.
class HistoryEntity {
  static const String category = 'category';
  static const String priceTag = 'price_tag';
  static const String shop = 'shop';
  static const String cashier = 'cashier';
  static const String sale = 'sale';
  static const String moneyEntry = 'money_entry';
  static const String stockDelivery = 'stock_delivery';
  static const String stockEntry = 'stock_entry';
  static const String outdoorShop = 'outdoor_shop';
  static const String outdoorDelivery = 'outdoor_delivery';
  static const String outdoorPayment = 'outdoor_payment';

  static String label(String type) {
    switch (type) {
      case category:
        return 'Category';
      case priceTag:
        return 'Price tag';
      case shop:
        return 'Shop';
      case cashier:
        return 'Cashier';
      case sale:
        return 'Receipt / sale';
      case moneyEntry:
        return 'Expense / income';
      case stockDelivery:
        return 'Stock delivery';
      case stockEntry:
        return 'Stock entry';
      case outdoorShop:
        return 'Outdoor shop';
      case outdoorDelivery:
        return 'Outdoor delivery';
      case outdoorPayment:
        return 'Outdoor payment';
      default:
        return type;
    }
  }
}

/// One row of `public.record_history`.
class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.action,
    required this.oldValues,
    required this.newValues,
    required this.reason,
    required this.actorName,
    required this.createdAt,
  });

  final int id;
  final String entityType;
  final String entityId;

  /// edit, delete or restore.
  final String action;
  final Map<String, dynamic>? oldValues;
  final Map<String, dynamic>? newValues;
  final String? reason;
  final String actorName;
  final DateTime createdAt;

  bool get isDelete => action == 'delete';

  String get entityLabel {
    // A deleted sales person account is stored as the cashier entity so the
    // same History restore and delete forever actions work for it.
    if (entityType == HistoryEntity.cashier) {
      final values = newValues ?? oldValues;
      if (values != null && values['role'] == 'sales_person') {
        return 'Sales person';
      }
    }
    return HistoryEntity.label(entityType);
  }

  String get actionLabel {
    switch (action) {
      case 'delete':
        return 'Deleted';
      case 'restore':
        return 'Restored';
      default:
        return 'Edited';
    }
  }

  /// Short readable name of the record.
  String get recordName {
    final values = newValues ?? oldValues ?? const <String, dynamic>{};
    for (final key in const [
      'name',
      'receipt_number',
      'product_name',
      'price_tag',
      'full_name',
      'reason',
      'amount',
    ]) {
      final value = values[key];
      if (value != null && value.toString().trim().isNotEmpty) {
        return value.toString();
      }
    }
    final items = values['items'];
    if (items is List && items.isNotEmpty) {
      return '${items.length} line(s)';
    }
    return entityId.substring(0, entityId.length.clamp(0, 8));
  }

  /// Short change summary for edits, for example "total: 100.00 -> 120.00".
  String? get changeSummary {
    if (action != 'edit' || oldValues == null || newValues == null) return null;
    final changes = <String>[];
    const keys = [
      'name',
      'price',
      'total',
      'amount',
      'quantity_change',
      'opening_balance',
      'business_date',
      'reason',
      'status',
      'full_name',
      'is_active',
    ];
    for (final key in keys) {
      final before = oldValues![key];
      final after = newValues![key];
      if (before != after) {
        changes.add('$key: ${_short(before)} -> ${_short(after)}');
      }
      if (changes.length >= 3) break;
    }
    if (oldValues!['items'] != newValues!['items']) {
      final count = (newValues!['items'] as List?)?.length ?? 0;
      changes.add('lines -> $count');
    }
    return changes.isEmpty ? null : changes.join('; ');
  }

  static String _short(Object? value) {
    final text = value?.toString() ?? '-';
    return text.length > 28 ? '${text.substring(0, 28)}...' : text;
  }

  factory HistoryEntry.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic>? asMap(Object? raw) {
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return null;
    }

    return HistoryEntry(
      id: (map['id'] as num).toInt(),
      entityType: (map['entity_type'] as String?) ?? '',
      entityId: (map['entity_id'] as String?) ?? '',
      action: (map['action'] as String?) ?? 'edit',
      oldValues: asMap(map['old_values']),
      newValues: asMap(map['new_values']),
      reason: map['reason'] as String?,
      actorName: (map['actor_name'] as String?) ?? 'Admin',
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
    );
  }
}
