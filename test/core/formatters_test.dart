import 'package:alfiya/core/formatting/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Addis Ababa business time', () {
    test('adds three hours to UTC', () {
      final instant = DateTime.utc(2026, 12, 28, 20, 30);
      final local = Formatters.toAddis(instant);
      expect(local.year, 2026);
      expect(local.month, 12);
      expect(local.day, 28);
      expect(local.hour, 23);
      expect(local.minute, 30);
    });

    test('business date rolls over at 21:00 UTC', () {
      final before = Formatters.businessDate(
        DateTime.utc(2026, 12, 28, 20, 59),
      );
      expect((before.year, before.month, before.day), (2026, 12, 28));

      final after = Formatters.businessDate(DateTime.utc(2026, 12, 28, 21, 0));
      expect((after.year, after.month, after.day), (2026, 12, 29));
    });

    test('uses the same offset in July (no daylight saving)', () {
      final local = Formatters.toAddis(DateTime.utc(2026, 7, 15, 10, 0));
      expect(local.hour, 13);
    });
  });

  group('money', () {
    test('formats with currency and two decimals', () {
      expect(Formatters.money(12.5), 'ETB 12.50');
      expect(Formatters.money(0), 'ETB 0.00');
      expect(Formatters.money(1234.5), 'ETB 1,234.50');
      expect(Formatters.money(1234567.89), 'ETB 1,234,567.89');
    });

    test('uses another currency when asked', () {
      expect(Formatters.money(10, currency: 'USD'), 'USD 10.00');
    });

    test('keeps the minus sign for negative amounts', () {
      expect(Formatters.money(-42.1), '-ETB 42.10');
    });
  });

  group('quantity', () {
    test('drops trailing zeros', () {
      expect(Formatters.quantity(10), '10');
      expect(Formatters.quantity(2.5), '2.5');
      expect(Formatters.quantity(2.125), '2.125');
      expect(Formatters.quantity(1000), '1,000');
    });
  });

  group('dates', () {
    test('formats in Addis time', () {
      final instant = DateTime.utc(2026, 12, 28, 13, 5);
      expect(Formatters.date(instant), '28 Dec 2026');
      expect(Formatters.dateTime(instant), '28 Dec 2026, 04:05 PM');
    });

    test('isoDate gives the yyyy-MM-dd text', () {
      expect(Formatters.isoDate(DateTime(2026, 1, 9)), '2026-01-09');
    });
  });
}
