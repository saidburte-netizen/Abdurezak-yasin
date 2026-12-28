import 'package:alfiya/core/validation/validators.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('requiredText', () {
    test('rejects empty and whitespace text', () {
      expect(Validators.requiredText('', 'the name'), isNotNull);
      expect(Validators.requiredText('   ', 'the name'), isNotNull);
      expect(Validators.requiredText(null, 'the name'), isNotNull);
    });

    test('accepts text up to the maximum length', () {
      expect(Validators.requiredText('Bread', 'the name'), isNull);
      expect(Validators.requiredText('a' * 121, 'the name'), isNotNull);
    });
  });

  group('email', () {
    test('accepts normal emails', () {
      expect(Validators.email('sara@example.com'), isNull);
      expect(Validators.email('  sara.b@shop.co.et '), isNull);
    });

    test('rejects bad emails', () {
      expect(Validators.email(''), isNotNull);
      expect(Validators.email('sara'), isNotNull);
      expect(Validators.email('sara@'), isNotNull);
      expect(Validators.email('sara@example'), isNotNull);
      expect(Validators.email('sara @example.com'), isNotNull);
    });
  });

  group('password', () {
    test('needs 8 to 72 characters', () {
      expect(Validators.password('1234567'), isNotNull);
      expect(Validators.password('12345678'), isNull);
      expect(Validators.password('a' * 72), isNull);
      expect(Validators.password('a' * 73), isNotNull);
    });
  });

  group('money', () {
    test('accepts valid amounts with up to two decimals', () {
      expect(Validators.money('0'), isNull);
      expect(Validators.money('12'), isNull);
      expect(Validators.money('12.5'), isNull);
      expect(Validators.money('12.50'), isNull);
      expect(Validators.money('1234567890.99'), isNull);
    });

    test('rejects bad amounts', () {
      expect(Validators.money(''), isNotNull);
      expect(Validators.money('-1'), isNotNull);
      expect(Validators.money('12.345'), isNotNull);
      expect(Validators.money('1,000'), isNotNull);
      expect(Validators.money('abc'), isNotNull);
      expect(Validators.money('12.'), isNotNull);
      expect(Validators.money('1e3'), isNotNull);
    });

    test('can require an amount above zero', () {
      expect(Validators.money('0', allowZero: false), isNotNull);
      expect(Validators.money('0.01', allowZero: false), isNull);
    });
  });

  group('quantity', () {
    test('accepts whole and decimal quantities with up to three decimals', () {
      expect(Validators.quantity('0'), isNull);
      expect(Validators.quantity('10'), isNull);
      expect(Validators.quantity('2.5'), isNull);
      expect(Validators.quantity('2.125'), isNull);
    });

    test('rejects bad quantities', () {
      expect(Validators.quantity(''), isNotNull);
      expect(Validators.quantity('-3'), isNotNull);
      expect(Validators.quantity('1.2345'), isNotNull);
      expect(Validators.quantity('ten'), isNotNull);
    });
  });

  group('taxRate', () {
    test('accepts 0 to 100', () {
      expect(Validators.taxRate('0'), isNull);
      expect(Validators.taxRate('15'), isNull);
      expect(Validators.taxRate('15.5'), isNull);
      expect(Validators.taxRate('100'), isNull);
    });

    test('rejects values above 100 or bad text', () {
      expect(Validators.taxRate(''), isNotNull);
      expect(Validators.taxRate('100.01'), isNotNull);
      expect(Validators.taxRate('101'), isNotNull);
      expect(Validators.taxRate('-1'), isNotNull);
      expect(Validators.taxRate('abc'), isNotNull);
    });
  });

  group('normalize', () {
    test('normalizeMoney pads to two decimals as exact text', () {
      expect(Validators.normalizeMoney('12'), '12.00');
      expect(Validators.normalizeMoney('12.5'), '12.50');
      expect(Validators.normalizeMoney('12.50'), '12.50');
      expect(Validators.normalizeMoney(' 0.99 '), '0.99');
    });

    test('normalizeQuantity pads to three decimals as exact text', () {
      expect(Validators.normalizeQuantity('5'), '5.000');
      expect(Validators.normalizeQuantity('2.5'), '2.500');
      expect(Validators.normalizeQuantity('2.125'), '2.125');
    });
  });

  group('parseNumeric', () {
    test('reads numbers from Postgres numeric values', () {
      expect(Validators.parseNumeric(12.5), 12.5);
      expect(Validators.parseNumeric('12.50'), 12.5);
      expect(Validators.parseNumeric(7), 7);
      expect(Validators.parseNumeric(null), 0);
      expect(Validators.parseNumeric('bad'), 0);
    });
  });
}
