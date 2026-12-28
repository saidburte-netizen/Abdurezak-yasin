import '../../../core/validation/validators.dart';

/// Shop-wide settings that appear on receipts. Mirrors the `settings` table.
class ShopSettings {
  const ShopSettings({
    required this.brandName,
    required this.logoUrl,
    required this.address,
    required this.phone,
    required this.tin,
    required this.receiptFooter,
    required this.currency,
    required this.taxEnabled,
    required this.taxRate,
  });

  static const ShopSettings defaults = ShopSettings(
    brandName: 'Alfiya',
    logoUrl: null,
    address: null,
    phone: null,
    tin: null,
    receiptFooter: 'Thank you for shopping with us!',
    currency: 'ETB',
    taxEnabled: false,
    taxRate: 0,
  );

  final String brandName;
  final String? logoUrl;
  final String? address;
  final String? phone;
  final String? tin;
  final String receiptFooter;
  final String currency;
  final bool taxEnabled;
  final num taxRate;

  /// Tax rate in basis points, for exact integer maths (15% -> 1500).
  int get taxRateBp => (taxRate * 100).round();

  factory ShopSettings.fromMap(Map<String, dynamic> map) {
    return ShopSettings(
      brandName: (map['brand_name'] as String?)?.trim().isNotEmpty == true
          ? (map['brand_name'] as String).trim()
          : 'Alfiya',
      logoUrl: map['logo_url'] as String?,
      address: map['address'] as String?,
      phone: map['phone'] as String?,
      tin: map['tin'] as String?,
      receiptFooter:
          (map['receipt_footer'] as String?) ?? defaults.receiptFooter,
      currency: (map['currency'] as String?) ?? 'ETB',
      taxEnabled: map['tax_enabled'] as bool? ?? false,
      taxRate: Validators.parseNumeric(map['tax_rate']),
    );
  }

  Map<String, dynamic> toJson() => {
    'brand_name': brandName,
    'logo_url': logoUrl,
    'address': address,
    'phone': phone,
    'tin': tin,
    'receipt_footer': receiptFooter,
    'currency': currency,
    'tax_enabled': taxEnabled,
    'tax_rate': taxRate,
  };
}
