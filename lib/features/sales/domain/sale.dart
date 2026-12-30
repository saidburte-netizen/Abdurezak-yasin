import 'dart:convert';

import '../../../core/validation/validators.dart';

enum PaymentMethod {
  cash('cash', 'Cash'),
  telebirr('telebirr', 'Telebirr'),
  cbeBirr('cbe_birr', 'CBE Birr'),
  bankTransfer('bank_transfer', 'Bank transfer');

  const PaymentMethod(this.dbValue, this.label);

  final String dbValue;
  final String label;

  bool get isCash => this == PaymentMethod.cash;

  static PaymentMethod fromDb(Object? value) {
    for (final m in PaymentMethod.values) {
      if (m.dbValue == value) return m;
    }
    return PaymentMethod.cash;
  }
}

class Sale {
  const Sale({
    required this.id,
    required this.receiptNumber,
    required this.shopId,
    required this.cashierId,
    required this.isVoided,
    required this.subtotal,
    required this.discountAmount,
    required this.taxAmount,
    required this.total,
    required this.paymentMethod,
    required this.paymentReference,
    this.paymentPhotoPath,
    required this.cashReceived,
    required this.changeAmount,
    required this.businessDate,
    required this.createdAt,
    required this.voidedAt,
    required this.voidReason,
    required this.cashierName,
    required this.shopName,
    this.receiptSnapshot,
    this.receiptEdited = false,
  });

  final String id;
  final String receiptNumber;
  final String shopId;
  final String cashierId;
  final bool isVoided;
  final num subtotal;
  final num discountAmount;
  final num taxAmount;
  final num total;
  final PaymentMethod paymentMethod;
  final String? paymentReference;

  /// Private storage path of the payment photo (payment-proofs bucket).
  final String? paymentPhotoPath;
  final num cashReceived;
  final num changeAmount;
  final DateTime businessDate;
  final DateTime createdAt;
  final DateTime? voidedAt;
  final String? voidReason;

  /// Optional joined names for lists. Not needed for a single cashier sale.
  final String? cashierName;
  final String? shopName;

  /// Everything printed on the receipt at the time of sale. Null for old
  /// sales until the server backfill runs.
  final Map<String, dynamic>? receiptSnapshot;

  /// True after an admin edited the receipt. The receipt is marked EDITED
  /// and the server keeps the original snapshot.
  final bool receiptEdited;

  int get subtotalCents => (subtotal * 100).round();
  int get discountCents => (discountAmount * 100).round();
  int get taxCents => (taxAmount * 100).round();
  int get totalCents => (total * 100).round();
  int get cashReceivedCents => (cashReceived * 100).round();
  int get changeCents => (changeAmount * 100).round();

  static Map<String, dynamic>? _parseSnapshot(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  factory Sale.fromMap(Map<String, dynamic> map) {
    final cashier = map['cashier'] ?? map['profiles'];
    final shop = map['shop'] ?? map['shops'];
    return Sale(
      id: map['id'] as String,
      receiptNumber: (map['receipt_number'] as String?) ?? '',
      shopId: map['shop_id'] as String,
      cashierId: map['cashier_id'] as String,
      isVoided: map['status'] == 'voided',
      subtotal: Validators.parseNumeric(map['subtotal']),
      discountAmount: Validators.parseNumeric(map['discount_amount']),
      taxAmount: Validators.parseNumeric(map['tax_amount']),
      total: Validators.parseNumeric(map['total']),
      paymentMethod: PaymentMethod.fromDb(map['payment_method']),
      paymentReference: map['payment_reference'] as String?,
      paymentPhotoPath: map['payment_photo_path'] as String?,
      cashReceived: Validators.parseNumeric(map['cash_received']),
      changeAmount: Validators.parseNumeric(map['change_amount']),
      businessDate: DateTime.parse(map['business_date'] as String),
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      voidedAt: map['voided_at'] == null
          ? null
          : DateTime.parse(map['voided_at'] as String).toUtc(),
      voidReason: map['void_reason'] as String?,
      cashierName: cashier is Map ? cashier['full_name'] as String? : null,
      shopName: shop is Map ? shop['name'] as String? : null,
      receiptSnapshot: _parseSnapshot(map['receipt_snapshot']),
      receiptEdited:
          map['receipt_edited'] == true ||
          (map['receipt_snapshot'] is Map &&
              (map['receipt_snapshot'] as Map)['edited'] == true),
    );
  }

  /// Map for the offline cache. It keeps joined names.
  Map<String, dynamic> toCacheMap() => {
    'id': id,
    'receipt_number': receiptNumber,
    'shop_id': shopId,
    'cashier_id': cashierId,
    'status': isVoided ? 'voided' : 'completed',
    'subtotal': subtotal,
    'discount_amount': discountAmount,
    'tax_amount': taxAmount,
    'total': total,
    'payment_method': paymentMethod.dbValue,
    'payment_reference': paymentReference,
    'payment_photo_path': paymentPhotoPath,
    'cash_received': cashReceived,
    'change_amount': changeAmount,
    'business_date': businessDate.toIso8601String().substring(0, 10),
    'created_at': createdAt.toIso8601String(),
    'voided_at': voidedAt?.toIso8601String(),
    'void_reason': voidReason,
    if (cashierName != null) 'profiles': {'full_name': cashierName},
    if (shopName != null) 'shops': {'name': shopName},
    if (receiptSnapshot != null) 'receipt_snapshot': receiptSnapshot,
    'receipt_edited': receiptEdited,
  };
}

class SaleItem {
  const SaleItem({
    required this.productId,
    required this.productName,
    required this.categoryName,
    required this.unit,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
  });

  final String productId;
  final String productName;
  final String categoryName;
  final String unit;
  final num quantity;
  final num unitPrice;
  final num lineTotal;

  factory SaleItem.fromMap(Map<String, dynamic> map) {
    return SaleItem(
      productId: map['product_id'] as String,
      productName: (map['product_name'] as String?) ?? '',
      categoryName: (map['category_name'] as String?) ?? '',
      unit: (map['unit'] as String?) ?? '',
      quantity: Validators.parseNumeric(map['quantity']),
      unitPrice: Validators.parseNumeric(map['unit_price']),
      lineTotal: Validators.parseNumeric(map['line_total']),
    );
  }

  Map<String, dynamic> toCacheMap() => {
    'product_id': productId,
    'product_name': productName,
    'category_name': categoryName,
    'unit': unit,
    'quantity': quantity,
    'unit_price': unitPrice,
    'line_total': lineTotal,
  };
}

class SaleWithItems {
  const SaleWithItems({required this.sale, required this.items});

  final Sale sale;
  final List<SaleItem> items;

  /// Reads the json returned by the `create_sale` RPC.
  factory SaleWithItems.fromRpc(Map<String, dynamic> map) {
    final saleMap = Map<String, dynamic>.from(map['sale'] as Map);
    final items = (map['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => SaleItem.fromMap(Map<String, dynamic>.from(e)))
        .toList();
    return SaleWithItems(sale: Sale.fromMap(saleMap), items: items);
  }

  Map<String, dynamic> toCacheMap() => {
    'sale': sale.toCacheMap(),
    'items': items.map((e) => e.toCacheMap()).toList(),
  };

  factory SaleWithItems.fromCacheMap(Map<String, dynamic> map) {
    return SaleWithItems(
      sale: Sale.fromMap(Map<String, dynamic>.from(map['sale'] as Map)),
      items: (map['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SaleItem.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}
