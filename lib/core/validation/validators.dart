/// Form validators and input parsers.
///
/// Money and quantity inputs stay as strings so exact decimal text goes to
/// Postgres numeric columns. No floating point maths is used for money.
class Validators {
  const Validators._();

  static final RegExp _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final RegExp _money = RegExp(r'^\d{1,10}(\.\d{1,2})?$');
  static final RegExp _quantity = RegExp(r'^\d{1,9}(\.\d{1,3})?$');
  static final RegExp _taxRate = RegExp(r'^\d{1,3}(\.\d{1,2})?$');

  /// Trimmed text. Returns an error message or null.
  static String? requiredText(String? value, String label, {int max = 120}) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter $label.';
    if (text.length > max) return '$label must be $max characters or less.';
    return null;
  }

  static String? email(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter the email address.';
    if (text.length > 254 || !_email.hasMatch(text)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  static String? password(String? value) {
    final text = value ?? '';
    if (text.isEmpty) return 'Enter the password.';
    if (text.length < 8) return 'Use at least 8 characters.';
    if (text.length > 72) return 'Use 72 characters or less.';
    return null;
  }

  static String? phone(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    if (!RegExp(r'^[0-9+\-\s()]{7,20}$').hasMatch(text)) {
      return 'Enter a valid phone number.';
    }
    return null;
  }

  /// Optional text with a maximum length.
  static String? optionalText(String? value, String label, {int max = 300}) {
    final text = (value ?? '').trim();
    if (text.length > max) return '$label must be $max characters or less.';
    return null;
  }

  /// Price in the shop currency. Zero is allowed only when [allowZero] is true.
  static String? money(
    String? value, {
    String label = 'price',
    bool allowZero = true,
  }) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter the $label.';
    if (!_money.hasMatch(text)) {
      return 'Enter a valid amount, for example 12.50.';
    }
    final number = double.parse(text);
    if (!allowZero && number <= 0) return 'The $label must be more than zero.';
    return null;
  }

  static String? quantity(
    String? value, {
    String label = 'quantity',
    bool allowZero = true,
  }) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter the $label.';
    if (!_quantity.hasMatch(text)) {
      return 'Enter a valid $label, for example 10 or 2.5.';
    }
    final number = double.parse(text);
    if (!allowZero && number <= 0) return 'The $label must be more than zero.';
    return null;
  }

  static String? taxRate(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter the tax rate, or 0 for no tax.';
    if (!_taxRate.hasMatch(text)) return 'Enter a tax rate from 0 to 100.';
    if (double.parse(text) > 100) return 'The tax rate must be 100 or less.';
    return null;
  }

  /// Cleans a money input for Postgres numeric(14,2).
  /// Call only after [money] returned null.
  static String normalizeMoney(String value) {
    final text = value.trim();
    final parts = text.split('.');
    if (parts.length == 1) return '${parts[0]}.00';
    final decimals = parts[1].padRight(2, '0').substring(0, 2);
    return '${parts[0]}.$decimals';
  }

  /// Cleans a quantity input for Postgres numeric(14,3).
  /// Call only after [quantity] returned null.
  static String normalizeQuantity(String value) {
    final text = value.trim();
    final parts = text.split('.');
    if (parts.length == 1) return '${parts[0]}.000';
    final decimals = parts[1].padRight(3, '0').substring(0, 3);
    return '${parts[0]}.$decimals';
  }

  /// Parses a Postgres numeric value (may arrive as num or String) to a number
  /// for display only. Never use the result for money arithmetic.
  static num parseNumeric(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value) ?? 0;
    return 0;
  }
}
