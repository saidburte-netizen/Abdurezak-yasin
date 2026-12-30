import '../../../core/validation/validators.dart';

/// Current stock of one product in one shop.
class StockLine {
  const StockLine({
    required this.productId,
    required this.name,
    required this.categoryId,
    required this.categoryName,
    required this.unit,
    required this.price,
    required this.imageUrl,
    required this.lowStockLevel,
    required this.remaining,
  });

  final String productId;
  final String name;
  final String categoryId;
  final String? categoryName;
  final String unit;
  final num price;
  final String? imageUrl;
  final num lowStockLevel;
  final num remaining;

  bool get isLow => remaining <= lowStockLevel;

  factory StockLine.fromMap(Map<String, dynamic> map) {
    final product = map['products'];
    final p = product is Map ? Map<String, dynamic>.from(product) : map;
    final category = p['categories'];
    return StockLine(
      productId: (p['id'] ?? map['product_id']) as String,
      name: (p['name'] as String?) ?? '',
      categoryId: (p['category_id'] as String?) ?? '',
      categoryName: category is Map ? category['name'] as String? : null,
      unit: (p['unit'] as String?) ?? 'piece',
      price: Validators.parseNumeric(p['price']),
      imageUrl: p['image_url'] as String?,
      lowStockLevel: Validators.parseNumeric(p['low_stock_level']),
      remaining: Validators.parseNumeric(map['quantity']),
    );
  }
}

/// One product row from `stock_summary`: carried over, delivered, sold,
/// voided, returned, damaged, adjusted and remaining for a business day.
class DayStockRow {
  const DayStockRow({
    required this.productId,
    required this.productName,
    this.categoryName,
    required this.unit,
    required this.price,
    required this.carriedOver,
    required this.delivered,
    required this.sold,
    required this.voided,
    required this.returned,
    required this.damaged,
    required this.adjusted,
    required this.remaining,
    this.filledBy,
  });

  final String productId;
  final String productName;
  final String? categoryName;
  final String unit;
  final num price;
  final num carriedOver;
  final num delivered;
  final num sold;
  final num voided;
  final num returned;
  final num damaged;
  final num adjusted;
  final num remaining;

  /// Names of the users who recorded a delivery for this product on the day.
  /// Null when nobody filled stock for it.
  final String? filledBy;

  factory DayStockRow.fromMap(Map<String, dynamic> map) => DayStockRow(
    productId: map['product_id'] as String,
    productName: (map['product_name'] as String?) ?? '',
    categoryName: map['category_name'] as String?,
    unit: (map['unit'] as String?) ?? '',
    price: Validators.parseNumeric(map['price']),
    carriedOver: Validators.parseNumeric(map['carried_over']),
    delivered: Validators.parseNumeric(map['delivered']),
    sold: Validators.parseNumeric(map['sold']),
    voided: Validators.parseNumeric(map['voided']),
    returned: Validators.parseNumeric(map['returned']),
    damaged: Validators.parseNumeric(map['damaged']),
    adjusted: Validators.parseNumeric(map['adjusted']),
    remaining: Validators.parseNumeric(map['remaining']),
    filledBy: ((map['filled_by'] as String?)?.trim().isEmpty ?? true)
        ? null
        : (map['filled_by'] as String).trim(),
  );
}

class StockMovement {
  const StockMovement({
    required this.id,
    required this.productName,
    required this.movementType,
    required this.quantityChange,
    required this.quantityBefore,
    required this.quantityAfter,
    required this.note,
    required this.createdByName,
    required this.createdAt,
  });

  final int id;
  final String productName;
  final String movementType;
  final num quantityChange;
  final num quantityBefore;
  final num quantityAfter;
  final String? note;
  final String? createdByName;
  final DateTime createdAt;

  String get typeLabel {
    switch (movementType) {
      case 'delivery':
        return 'Delivery';
      case 'sale':
        return 'Sale';
      case 'void':
        return 'Void';
      case 'return':
        return 'Returned';
      case 'damage':
        return 'Damaged';
      case 'adjustment':
        return 'Adjustment';
      default:
        return movementType;
    }
  }

  factory StockMovement.fromMap(Map<String, dynamic> map) {
    final product = map['products'];
    final profile = map['profiles'];
    return StockMovement(
      id: (map['id'] as num).toInt(),
      productName: product is Map ? (product['name'] as String? ?? '') : '',
      movementType: (map['movement_type'] as String?) ?? '',
      quantityChange: Validators.parseNumeric(map['quantity_change']),
      quantityBefore: Validators.parseNumeric(map['quantity_before']),
      quantityAfter: Validators.parseNumeric(map['quantity_after']),
      note: map['note'] as String?,
      createdByName: profile is Map ? profile['full_name'] as String? : null,
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
    );
  }
}

/// One line of a saved stock delivery (editable record).
class StockDeliveryItem {
  const StockDeliveryItem({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.quantity,
  });

  final String productId;
  final String productName;
  final String unit;
  final num quantity;

  factory StockDeliveryItem.fromMap(Map<String, dynamic> map) =>
      StockDeliveryItem(
        productId: map['product_id'] as String,
        productName: (map['product_name'] as String?) ?? '',
        unit: (map['unit'] as String?) ?? 'piece',
        quantity: Validators.parseNumeric(map['quantity']),
      );
}

/// A stock delivery saved by an admin or a cashier with fill-stock rights.
/// Editing or deleting it corrects stock in one server transaction.
class StockDeliveryRecord {
  const StockDeliveryRecord({
    required this.id,
    required this.shopId,
    required this.businessDate,
    required this.note,
    required this.createdByName,
    required this.createdAt,
    required this.items,
  });

  final String id;
  final String shopId;
  final DateTime businessDate;
  final String? note;
  final String? createdByName;
  final DateTime createdAt;
  final List<StockDeliveryItem> items;

  factory StockDeliveryRecord.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'];
    final rawItems = map['stock_delivery_items'];
    return StockDeliveryRecord(
      id: map['id'] as String,
      shopId: (map['shop_id'] as String?) ?? '',
      businessDate: DateTime.parse(map['business_date'] as String),
      note: map['note'] as String?,
      createdByName: profile is Map ? profile['full_name'] as String? : null,
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      items: rawItems is List
          ? rawItems
                .whereType<Map>()
                .map(
                  (e) =>
                      StockDeliveryItem.fromMap(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
    );
  }
}

/// A manual stock entry (returned, damaged or adjustment).
class StockEntryRecord {
  const StockEntryRecord({
    required this.id,
    required this.shopId,
    required this.productId,
    required this.productName,
    required this.movementType,
    required this.quantityChange,
    required this.note,
    required this.businessDate,
    required this.createdAt,
    required this.createdByName,
  });

  final String id;
  final String shopId;
  final String productId;
  final String productName;
  final String movementType;
  final num quantityChange;
  final String? note;
  final DateTime businessDate;
  final DateTime createdAt;
  final String? createdByName;

  String get typeLabel {
    switch (movementType) {
      case 'return':
        return 'Returned';
      case 'damage':
        return 'Damaged';
      case 'adjustment':
        return 'Adjustment';
      default:
        return movementType;
    }
  }

  factory StockEntryRecord.fromMap(Map<String, dynamic> map) {
    final product = map['products'];
    final profile = map['profiles'];
    return StockEntryRecord(
      id: map['id'] as String,
      shopId: (map['shop_id'] as String?) ?? '',
      productId: (map['product_id'] as String?) ?? '',
      productName: product is Map ? (product['name'] as String? ?? '') : '',
      movementType: (map['movement_type'] as String?) ?? 'adjustment',
      quantityChange: Validators.parseNumeric(map['quantity_change']),
      note: map['note'] as String?,
      businessDate: DateTime.parse(map['business_date'] as String),
      createdAt: DateTime.parse(map['created_at'] as String).toUtc(),
      createdByName: profile is Map ? profile['full_name'] as String? : null,
    );
  }
}
