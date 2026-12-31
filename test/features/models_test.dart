import 'package:alfiya/core/validation/validators.dart';
import 'package:alfiya/features/auth/domain/app_profile.dart';
import 'package:alfiya/features/cashiers/data/cashier_repository.dart';
import 'package:alfiya/features/products/domain/product.dart';
import 'package:alfiya/features/shops/domain/shop.dart';
import 'package:alfiya/features/stock/domain/stock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppProfile', () {
    test('reads an admin with no shop', () {
      final profile = AppProfile.fromMap({
        'id': 'u1',
        'email': 'admin@alfiya.et',
        'full_name': 'Alfiya Admin',
        'role': 'admin',
        'shop_id': null,
        'shops': null,
        'can_discount': true,
        'can_reprint': true,
        'can_fill_stock': true,
        'is_active': true,
      });
      expect(profile.isAdmin, isTrue);
      expect(profile.isCashier, isFalse);
      expect(profile.shopId, isNull);
      expect(profile.shopName, isNull);
      expect(profile.canDiscount, isTrue);
    });

    test('reads a cashier with a joined shop', () {
      final profile = AppProfile.fromMap({
        'id': 'u2',
        'email': 'sara@alfiya.et',
        'full_name': 'Sara Bekele',
        'role': 'cashier',
        'shop_id': 's1',
        'shops': {'name': 'Main shop'},
        'can_discount': false,
        'can_reprint': true,
        'can_fill_stock': false,
        'is_active': true,
      });
      expect(profile.isCashier, isTrue);
      expect(profile.isAdmin, isFalse);
      expect(profile.shopName, 'Main shop');
      expect(profile.canDiscount, isFalse);
      expect(profile.canReprint, isTrue);
      expect(UserRole.cashier.label, 'Cashier');
    });

    test('defaults missing optional fields safely', () {
      final profile = AppProfile.fromMap({
        'id': 'u3',
        'email': 'new@alfiya.et',
        'full_name': 'New User',
        'role': 'cashier',
      });
      expect(profile.canDiscount, isFalse);
      expect(profile.canReprint, isFalse);
      expect(profile.canFillStock, isFalse);
      expect(profile.isActive, isFalse);
      expect(profile.shopId, isNull);
    });

    test('toMap round trips through fromMap for the offline cache', () {
      final profile = AppProfile.fromMap({
        'id': 'u2',
        'email': 'sara@alfiya.et',
        'full_name': 'Sara Bekele',
        'role': 'cashier',
        'shop_id': 's1',
        'shops': {'name': 'Main shop'},
        'can_discount': true,
        'can_reprint': true,
        'can_fill_stock': false,
        'is_active': true,
      });
      final copy = AppProfile.fromMap(profile.toMap());
      expect(copy.id, 'u2');
      expect(copy.email, 'sara@alfiya.et');
      expect(copy.fullName, 'Sara Bekele');
      expect(copy.role, UserRole.cashier);
      expect(copy.shopId, 's1');
      expect(copy.shopName, 'Main shop');
      expect(copy.canDiscount, isTrue);
      expect(copy.canReprint, isTrue);
      expect(copy.canFillStock, isFalse);
      expect(copy.isActive, isTrue);
    });

    test('copyWith keeps the id and changes only given fields', () {
      final profile = AppProfile.fromMap({
        'id': 'u2',
        'email': 'sara@alfiya.et',
        'full_name': 'Sara Bekele',
        'role': 'cashier',
        'shop_id': 's1',
        'is_active': true,
      });
      final updated = profile.copyWith(
        shopId: 's2',
        shopName: 'Branch 2',
        canFillStock: true,
      );
      expect(updated.id, 'u2');
      expect(updated.email, 'sara@alfiya.et');
      expect(updated.shopId, 's2');
      expect(updated.shopName, 'Branch 2');
      expect(updated.canFillStock, isTrue);
      expect(updated.canDiscount, isFalse);
    });
  });

  group('Cashier input', () {
    test('create payload cleans name and email', () {
      const input = CreateCashierInput(
        fullName: '  Sara Bekele ',
        email: ' Sara@Alfiya.ET ',
        password: 'secret123',
        shopId: 'shop-1',
        canDiscount: true,
        canReprint: false,
        canFillStock: true,
      );
      final json = input.toJson();
      expect(json['full_name'], 'Sara Bekele');
      expect(json['email'], 'sara@alfiya.et');
      expect(json['password'], 'secret123');
      expect(json['shop_id'], 'shop-1');
      expect(json['can_discount'], isTrue);
      expect(json['can_reprint'], isFalse);
      expect(json['can_fill_stock'], isTrue);
    });
  });

  group('ShopInput', () {
    test('turns empty optional text into null', () {
      const input = ShopInput(name: ' Main ', address: '  ', phone: '0911');
      final map = input.toMap();
      expect(map['name'], 'Main');
      expect(map['address'], isNull);
      expect(map['phone'], '0911');
    });
  });

  group('DayStockRow', () {
    test('reads received, sold, remaining and who filled stock', () {
      final row = DayStockRow.fromMap({
        'product_id': 'p1',
        'product_name': 'White bread',
        'unit': 'loaf',
        'price': '12.50',
        'carried_over': '2',
        'delivered': '10.000',
        'sold': '4',
        'voided': 0,
        'returned': 0,
        'damaged': 1,
        'adjusted': 0,
        'remaining': '7.000',
        'filled_by': ' Sara ',
      });
      expect(row.delivered, 10);
      expect(row.sold, 4);
      expect(row.remaining, 7);
      expect(row.filledBy, 'Sara');
    });

    test('treats empty or missing filler as not filled', () {
      final empty = DayStockRow.fromMap({
        'product_id': 'p1',
        'product_name': 'Cake',
        'filled_by': '  ',
      });
      final missing = DayStockRow.fromMap({
        'product_id': 'p2',
        'product_name': 'Cake',
      });
      expect(empty.filledBy, isNull);
      expect(missing.filledBy, isNull);
    });
  });

  group('Product', () {
    test('reads numeric values from strings or numbers', () {
      final product = Product.fromMap({
        'id': 'p1',
        'category_id': 'c1',
        'categories': {'name': 'Bread'},
        'name': 'White bread',
        'price': '12.50',
        'unit': 'loaf',
        'image_url': null,
        'low_stock_level': 5,
        'is_active': true,
      });
      expect(product.price, 12.5);
      expect(product.lowStockLevel, 5);
      expect(product.categoryName, 'Bread');
      expect(product.unit, 'loaf');
    });

    test('ProductInput sends exact price and low stock text', () {
      const input = ProductInput(
        categoryId: 'c1',
        name: ' Chocolate cake ',
        price: '250.00',
        unit: ' piece ',
        imageUrl: '  ',
        lowStockLevel: '2.000',
        isActive: false,
      );
      final map = input.toMap();
      expect(map['name'], 'Chocolate cake');
      expect(map['price'], '250.00');
      expect(map['unit'], 'piece');
      expect(map['image_url'], isNull);
      expect(map['low_stock_level'], '2.000');
      expect(map['is_active'], isFalse);
    });

    test('price history entry reads the changed-by name', () {
      final entry = PriceHistoryEntry.fromMap({
        'old_price': '10.00',
        'new_price': '12.50',
        'changed_at': '2026-12-28T10:00:00Z',
        'profiles': {'full_name': 'Alfiya Admin'},
      });
      expect(entry.oldPrice, 10);
      expect(entry.newPrice, 12.5);
      expect(entry.changedByName, 'Alfiya Admin');
      expect(entry.changedAt, DateTime.utc(2026, 12, 28, 10).toLocal());
    });

    test('normalized inputs match Product columns', () {
      expect(Validators.normalizeMoney('250'), '250.00');
      expect(Validators.normalizeQuantity('2'), '2.000');
    });
  });
}
