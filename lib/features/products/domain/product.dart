import '../../../core/validation/validators.dart';

class Product {
  const Product({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.name,
    required this.price,
    required this.unit,
    required this.imageUrl,
    required this.lowStockLevel,
    required this.isActive,
  });

  final String id;
  final String categoryId;
  final String? categoryName;

  /// Display value only. Money maths happens in Postgres.
  final num price;
  final String name;
  final String unit;
  final String? imageUrl;
  final num lowStockLevel;
  final bool isActive;

  factory Product.fromMap(Map<String, dynamic> map) {
    final category = map['categories'];
    return Product(
      id: map['id'] as String,
      categoryId: map['category_id'] as String,
      categoryName: category is Map ? category['name'] as String? : null,
      name: (map['name'] as String?) ?? '',
      price: Validators.parseNumeric(map['price']),
      unit: (map['unit'] as String?) ?? 'piece',
      imageUrl: map['image_url'] as String?,
      lowStockLevel: Validators.parseNumeric(map['low_stock_level']),
      isActive: map['is_active'] as bool? ?? true,
    );
  }
}

class ProductInput {
  const ProductInput({
    required this.categoryId,
    required this.name,
    required this.price,
    required this.unit,
    required this.imageUrl,
    required this.lowStockLevel,
    required this.isActive,
  });

  final String categoryId;
  final String name;

  /// Exact decimal text, for example "12.50".
  final String price;
  final String unit;
  final String? imageUrl;

  /// Exact decimal text, for example "5.000".
  final String lowStockLevel;
  final bool isActive;

  Map<String, dynamic> toMap() => {
    'category_id': categoryId,
    'name': name.trim(),
    'price': price,
    'unit': unit.trim(),
    'image_url': (imageUrl == null || imageUrl!.trim().isEmpty)
        ? null
        : imageUrl!.trim(),
    'low_stock_level': lowStockLevel,
    'is_active': isActive,
  };
}

class PriceHistoryEntry {
  const PriceHistoryEntry({
    required this.oldPrice,
    required this.newPrice,
    required this.changedAt,
    required this.changedByName,
  });

  final num oldPrice;
  final num newPrice;
  final DateTime changedAt;
  final String? changedByName;

  factory PriceHistoryEntry.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'];
    return PriceHistoryEntry(
      oldPrice: Validators.parseNumeric(map['old_price']),
      newPrice: Validators.parseNumeric(map['new_price']),
      changedAt: DateTime.parse(map['changed_at'] as String).toLocal(),
      changedByName: profile is Map ? profile['full_name'] as String? : null,
    );
  }
}

/// Builds the price tag label shown in the app, for example "Bread 20 ETB".
/// The products table stores one row per price tag.
String priceTagLabel({
  required String categoryName,
  required num price,
  String currency = 'ETB',
}) {
  final whole = price == price.roundToDouble()
      ? price.toInt().toString()
      : price.toStringAsFixed(2);
  return '${categoryName.trim()} $whole $currency';
}

/// The price part of a price tag, for example "20 ETB".
String priceTagAmount(num price, {String currency = 'ETB'}) {
  final whole = price == price.roundToDouble()
      ? price.toInt().toString()
      : price.toStringAsFixed(2);
  return '$whole $currency';
}
