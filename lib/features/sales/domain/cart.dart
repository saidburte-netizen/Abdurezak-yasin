import '../../settings/domain/shop_settings.dart';
import 'money.dart';
import 'sale.dart';

/// One product line in the cart. Price comes from the loaded product.
class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.categoryName,
    required this.unit,
    required this.priceCents,
    required this.qtyMilli,
  });

  final String productId;
  final String name;
  final String? categoryName;
  final String unit;
  final int priceCents;
  final int qtyMilli;

  int get lineTotalCents => Money.multiplyByMilli(priceCents, qtyMilli);

  CartLine copyWith({int? qtyMilli}) => CartLine(
    productId: productId,
    name: name,
    categoryName: categoryName,
    unit: unit,
    priceCents: priceCents,
    qtyMilli: qtyMilli ?? this.qtyMilli,
  );
}

/// Totals for a cart. The server recalculates the same values on sale.
class CartTotals {
  const CartTotals({
    required this.subtotalCents,
    required this.discountCents,
    required this.taxCents,
    required this.totalCents,
  });

  final int subtotalCents;
  final int discountCents;
  final int taxCents;
  final int totalCents;

  static CartTotals calculate({
    required List<CartLine> lines,
    required int discountCents,
    required ShopSettings settings,
  }) {
    final subtotal = lines.fold<int>(0, (sum, l) => sum + l.lineTotalCents);
    var discount = discountCents < 0 ? 0 : discountCents;
    if (discount > subtotal) discount = subtotal;
    final taxable = subtotal - discount;
    final tax = settings.taxEnabled && settings.taxRateBp > 0
        ? (taxable * settings.taxRateBp + 5000) ~/ 10000
        : 0;
    return CartTotals(
      subtotalCents: subtotal,
      discountCents: discount,
      taxCents: tax,
      totalCents: taxable + tax,
    );
  }

  /// Cash change for the given cash received. Zero for non-cash payments.
  static int changeCents({
    required int totalCents,
    required int cashReceivedCents,
    required PaymentMethod method,
  }) {
    if (method != PaymentMethod.cash) return 0;
    final change = cashReceivedCents - totalCents;
    return change > 0 ? change : 0;
  }
}
