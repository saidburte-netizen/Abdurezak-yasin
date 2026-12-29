import 'package:alfiya/features/products/domain/product.dart';
import 'package:alfiya/features/sales/domain/pending_sale.dart';
import 'package:alfiya/features/sales/domain/sale.dart';
import 'package:alfiya/features/stock/domain/stock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('price tags', () {
    test('label is made from category and price', () {
      expect(priceTagLabel(categoryName: 'Bread', price: 20), 'Bread 20 ETB');
      expect(priceTagLabel(categoryName: 'Bread', price: 50), 'Bread 50 ETB');
      expect(
        priceTagLabel(categoryName: 'Cake', price: 12.5),
        'Cake 12.50 ETB',
      );
      expect(priceTagAmount(20), '20 ETB');
      expect(
        priceTagLabel(categoryName: 'Bread', price: 20, currency: 'USD'),
        'Bread 20 USD',
      );
    });
  });

  group('payment methods', () {
    test('cash, Telebirr and bank transfer map to the database', () {
      expect(PaymentMethod.cash.isCash, isTrue);
      expect(PaymentMethod.telebirr.isCash, isFalse);
      expect(PaymentMethod.bankTransfer.dbValue, 'bank_transfer');
      expect(PaymentMethod.fromDb('telebirr'), PaymentMethod.telebirr);
      expect(PaymentMethod.fromDb('bank_transfer'), PaymentMethod.bankTransfer);
      expect(PaymentMethod.fromDb('cbe_birr'), PaymentMethod.cbeBirr);
      expect(PaymentMethod.fromDb(null), PaymentMethod.cash);
    });
  });

  group('payment photo', () {
    test('sale reads the photo path from Postgres', () {
      final sale = Sale.fromMap({
        'id': 's1',
        'receipt_number': 'R-1',
        'shop_id': 'shop-1',
        'cashier_id': 'cashier-1',
        'status': 'completed',
        'subtotal': 20,
        'discount_amount': 0,
        'tax_amount': 0,
        'total': 20,
        'payment_method': 'telebirr',
        'payment_reference': null,
        'payment_photo_path': 'cashier-1/s1.jpg',
        'cash_received': 0,
        'change_amount': 0,
        'business_date': '2026-12-29',
        'created_at': '2026-12-29T07:00:00Z',
      });
      expect(sale.paymentPhotoPath, 'cashier-1/s1.jpg');
      expect(sale.paymentMethod, PaymentMethod.telebirr);
      expect(sale.toCacheMap()['payment_photo_path'], 'cashier-1/s1.jpg');
    });

    test('pending sale keeps the photo in the RPC payload and JSON', () {
      final pending = PendingSale(
        saleId: 's1',
        tempNumber: 'PENDING-1',
        shopId: 'shop-1',
        shopName: 'Main shop',
        cashierId: 'cashier-1',
        cashierName: 'Sara',
        items: const [],
        subtotalCents: 2000,
        discountCents: 0,
        taxCents: 0,
        totalCents: 2000,
        method: PaymentMethod.bankTransfer,
        reference: null,
        paymentPhotoPath: 'cashier-1/s1.jpg',
        cashReceivedCents: 0,
        changeCents: 0,
        soldAt: DateTime.utc(2026, 12, 29),
      );
      expect(pending.toRpcPayload()['payment_photo_path'], 'cashier-1/s1.jpg');
      final restored = PendingSale.fromJson(pending.toJson());
      expect(restored.paymentPhotoPath, 'cashier-1/s1.jpg');
      expect(restored.reference, isNull);
      expect(restored.method, PaymentMethod.bankTransfer);
    });
  });

  test('day stock row reads the category name', () {
    final row = DayStockRow.fromMap({
      'product_id': 'pt-1',
      'product_name': 'Bread 20 ETB',
      'category_name': 'Bread',
      'unit': 'piece',
      'price': 20,
      'carried_over': 0,
      'delivered': 10,
      'sold': 2,
      'voided': 0,
      'returned': 0,
      'damaged': 0,
      'adjusted': 0,
      'remaining': 8,
      'filled_by': 'Sara',
    });
    expect(row.categoryName, 'Bread');
    expect(row.productName, 'Bread 20 ETB');
    expect(row.remaining, 8);
  });
}
