import 'package:intl/intl.dart';

/// Formatting helpers. Business time is Africa/Addis_Ababa (UTC+3 all year).
class Formatters {
  const Formatters._();

  static const Duration addisOffset = Duration(hours: 3);

  static final NumberFormat _moneyFormat = NumberFormat('#,##0.00', 'en_US');
  static final NumberFormat _quantityFormat = NumberFormat(
    '#,##0.###',
    'en_US',
  );
  static final DateFormat _dateFormat = DateFormat('dd MMM yyyy', 'en_US');
  static final DateFormat _dateTimeFormat = DateFormat(
    'dd MMM yyyy, hh:mm a',
    'en_US',
  );

  /// Converts an instant to Addis Ababa wall-clock fields.
  static DateTime toAddis(DateTime instant) {
    final utc = instant.toUtc().add(addisOffset);
    return DateTime(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute,
      utc.second,
    );
  }

  /// The business date (yyyy-mm-dd as a DateTime) for an instant.
  static DateTime businessDate(DateTime instant) {
    final local = toAddis(instant);
    return DateTime(local.year, local.month, local.day);
  }

  static String money(num amount, {String currency = 'ETB'}) {
    final sign = amount < 0 ? '-' : '';
    return '$sign$currency ${_moneyFormat.format(amount.abs())}';
  }

  static String moneyPlain(num amount) {
    final sign = amount < 0 ? '-' : '';
    return '$sign${_moneyFormat.format(amount.abs())}';
  }

  static String quantity(num value) => _quantityFormat.format(value);

  static String date(DateTime instant) => _dateFormat.format(toAddis(instant));

  static String dateTime(DateTime instant) =>
      _dateTimeFormat.format(toAddis(instant));

  static String dateOnly(DateTime date) => _dateFormat.format(date);

  /// ISO date text (yyyy-MM-dd) for Postgres date columns.
  static String isoDate(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
}
