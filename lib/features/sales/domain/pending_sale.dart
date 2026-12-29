import 'sale.dart';

/// A sale saved on the device while offline. It has a temporary number and
/// waits in the offline queue until it syncs with Postgres.
class PendingSale {
  const PendingSale({
    required this.saleId,
    required this.tempNumber,
    required this.shopId,
    required this.shopName,
    required this.cashierId,
    required this.cashierName,
    required this.items,
    required this.subtotalCents,
    required this.discountCents,
    required this.taxCents,
    required this.totalCents,
    required this.method,
    required this.reference,
    this.paymentPhotoPath,
    required this.cashReceivedCents,
    required this.changeCents,
    required this.soldAt,
    this.conflictReason,
  });

  final String saleId;
  final String tempNumber;
  final String shopId;
  final String shopName;
  final String cashierId;
  final String cashierName;
  final List<SaleItem> items;
  final int subtotalCents;
  final int discountCents;
  final int taxCents;
  final int totalCents;
  final PaymentMethod method;
  final String? reference;

  /// Private storage path of an uploaded payment photo.
  final String? paymentPhotoPath;
  final int cashReceivedCents;
  final int changeCents;
  final DateTime soldAt;

  /// Set when the server refused the sale during sync (for example not
  /// enough stock). The admin reviews these.
  final String? conflictReason;

  PendingSale copyWith({String? conflictReason, String? paymentPhotoPath}) =>
      PendingSale(
        saleId: saleId,
        tempNumber: tempNumber,
        shopId: shopId,
        shopName: shopName,
        cashierId: cashierId,
        cashierName: cashierName,
        items: items,
        subtotalCents: subtotalCents,
        discountCents: discountCents,
        taxCents: taxCents,
        totalCents: totalCents,
        method: method,
        reference: reference,
        paymentPhotoPath: paymentPhotoPath ?? this.paymentPhotoPath,
        cashReceivedCents: cashReceivedCents,
        changeCents: changeCents,
        soldAt: soldAt,
        conflictReason: conflictReason ?? this.conflictReason,
      );

  /// Payload for the `create_sale` RPC.
  Map<String, dynamic> toRpcPayload() => {
    'id': saleId,
    'shop_id': shopId,
    'payment_method': method.dbValue,
    'payment_reference': reference,
    'payment_photo_path': paymentPhotoPath,
    'cash_received': _cents(cashReceivedCents),
    'discount_amount': _cents(discountCents),
    'sold_at': soldAt.toUtc().toIso8601String(),
    'items': [
      for (final item in items)
        {
          'product_id': item.productId,
          'quantity': _milli((item.quantity * 1000).round()),
        },
    ],
  };

  static String _cents(int cents) {
    final whole = cents ~/ 100;
    final frac = (cents % 100).toString().padLeft(2, '0');
    return '$whole.$frac';
  }

  static String _milli(int milli) {
    final whole = milli ~/ 1000;
    final frac = (milli % 1000).toString().padLeft(3, '0');
    return '$whole.$frac';
  }

  Map<String, dynamic> toJson() => {
    'sale_id': saleId,
    'temp_number': tempNumber,
    'shop_id': shopId,
    'shop_name': shopName,
    'cashier_id': cashierId,
    'cashier_name': cashierName,
    'items': items.map((e) => e.toCacheMap()).toList(),
    'subtotal_cents': subtotalCents,
    'discount_cents': discountCents,
    'tax_cents': taxCents,
    'total_cents': totalCents,
    'method': method.dbValue,
    'reference': reference,
    'payment_photo_path': paymentPhotoPath,
    'cash_received_cents': cashReceivedCents,
    'change_cents': changeCents,
    'sold_at': soldAt.toUtc().toIso8601String(),
    'conflict_reason': conflictReason,
  };

  factory PendingSale.fromJson(Map<String, dynamic> json) {
    return PendingSale(
      saleId: json['sale_id'] as String,
      tempNumber: (json['temp_number'] as String?) ?? '',
      shopId: json['shop_id'] as String,
      shopName: (json['shop_name'] as String?) ?? '',
      cashierId: json['cashier_id'] as String,
      cashierName: (json['cashier_name'] as String?) ?? '',
      items: (json['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SaleItem.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      subtotalCents: (json['subtotal_cents'] as num?)?.toInt() ?? 0,
      discountCents: (json['discount_cents'] as num?)?.toInt() ?? 0,
      taxCents: (json['tax_cents'] as num?)?.toInt() ?? 0,
      totalCents: (json['total_cents'] as num?)?.toInt() ?? 0,
      method: PaymentMethod.fromDb(json['method']),
      reference: json['reference'] as String?,
      paymentPhotoPath: json['payment_photo_path'] as String?,
      cashReceivedCents: (json['cash_received_cents'] as num?)?.toInt() ?? 0,
      changeCents: (json['change_cents'] as num?)?.toInt() ?? 0,
      soldAt: DateTime.parse(json['sold_at'] as String).toUtc(),
      conflictReason: json['conflict_reason'] as String?,
    );
  }
}
