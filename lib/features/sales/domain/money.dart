/// Exact money and quantity helpers for the sale screen.
///
/// Money is kept as integer cents and quantity as integer thousandths
/// (milli-units). No floating point is used for money or quantity maths.
/// Postgres repeats the final calculation on the server.
class Money {
  const Money._();

  static final RegExp _pattern = RegExp(r'^\d{1,10}(\.\d{1,2})?$');

  /// Parses "12.5" or "12.50" into 1250 cents. Returns null for bad input.
  static int? tryParseCents(String? text) {
    final value = (text ?? '').trim();
    if (!_pattern.hasMatch(value)) return null;
    final parts = value.split('.');
    final whole = int.parse(parts[0]);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts[1].padRight(2, '0'));
    return whole * 100 + fraction;
  }

  static String centsToText(int cents) {
    final sign = cents < 0 ? '-' : '';
    final abs = cents.abs();
    final whole = abs ~/ 100;
    final fraction = (abs % 100).toString().padLeft(2, '0');
    return '$sign$whole.$fraction';
  }

  /// Multiplies cents by a quantity in thousandths, rounded half up to cents.
  static int multiplyByMilli(int cents, int qtyMilli) {
    if (qtyMilli >= 0) return (cents * qtyMilli + 500) ~/ 1000;
    return -((-cents * qtyMilli + 500) ~/ 1000);
  }
}

class Qty {
  const Qty._();

  static final RegExp _pattern = RegExp(r'^\d{1,9}(\.\d{1,3})?$');

  /// Parses "2", "2.5" or "2.125" into thousandths. Returns null for bad input.
  static int? tryParseMilli(String? text) {
    final value = (text ?? '').trim();
    if (!_pattern.hasMatch(value)) return null;
    final parts = value.split('.');
    final whole = int.parse(parts[0]);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts[1].padRight(3, '0'));
    return whole * 1000 + fraction;
  }

  static String milliToText(int milli) {
    final sign = milli < 0 ? '-' : '';
    final abs = milli.abs();
    final whole = abs ~/ 1000;
    final fraction = abs % 1000;
    if (fraction == 0) return '$sign$whole';
    final text = fraction
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$sign$whole.$text';
  }

  /// Short display for a thousandths value: "2", "2.5", "2.125".
  static String milliToInput(int milli) => milliToText(milli);
}
