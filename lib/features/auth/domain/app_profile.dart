enum UserRole {
  admin,
  cashier,
  salesPerson;

  static UserRole fromDb(Object? value) {
    switch (value) {
      case 'admin':
        return UserRole.admin;
      case 'sales_person':
        return UserRole.salesPerson;
      default:
        return UserRole.cashier;
    }
  }

  String get dbValue => switch (this) {
    UserRole.admin => 'admin',
    UserRole.cashier => 'cashier',
    UserRole.salesPerson => 'sales_person',
  };

  String get label => switch (this) {
    UserRole.admin => 'Admin',
    UserRole.cashier => 'Cashier',
    UserRole.salesPerson => 'Sales person',
  };
}

/// A user profile. Mirrors the `profiles` table.
class AppProfile {
  const AppProfile({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    required this.shopId,
    required this.shopName,
    required this.canDiscount,
    required this.canReprint,
    required this.canFillStock,
    required this.isActive,
  });

  final String id;
  final String email;
  final String fullName;
  final UserRole role;
  final String? shopId;
  final String? shopName;
  final bool canDiscount;
  final bool canReprint;
  final bool canFillStock;
  final bool isActive;

  bool get isAdmin => role == UserRole.admin;
  bool get isCashier => role == UserRole.cashier;
  bool get isSalesPerson => role == UserRole.salesPerson;

  factory AppProfile.fromMap(Map<String, dynamic> map) {
    final shop = map['shops'];
    return AppProfile(
      id: map['id'] as String,
      email: (map['email'] as String?) ?? '',
      fullName: (map['full_name'] as String?) ?? '',
      role: UserRole.fromDb(map['role']),
      shopId: map['shop_id'] as String?,
      shopName: shop is Map ? shop['name'] as String? : null,
      canDiscount: map['can_discount'] as bool? ?? false,
      canReprint: map['can_reprint'] as bool? ?? false,
      canFillStock: map['can_fill_stock'] as bool? ?? false,
      isActive: map['is_active'] as bool? ?? false,
    );
  }

  /// The same shape as a joined row from the `profiles` table, so the
  /// profile can be saved locally and read again with [AppProfile.fromMap].
  Map<String, dynamic> toMap() => {
    'id': id,
    'email': email,
    'full_name': fullName,
    'role': role.dbValue,
    'shop_id': shopId,
    'shops': shopName == null ? null : {'name': shopName},
    'can_discount': canDiscount,
    'can_reprint': canReprint,
    'can_fill_stock': canFillStock,
    'is_active': isActive,
  };

  AppProfile copyWith({
    String? fullName,
    UserRole? role,
    String? shopId,
    String? shopName,
    bool? canDiscount,
    bool? canReprint,
    bool? canFillStock,
    bool? isActive,
  }) {
    return AppProfile(
      id: id,
      email: email,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      shopId: shopId ?? this.shopId,
      shopName: shopName ?? this.shopName,
      canDiscount: canDiscount ?? this.canDiscount,
      canReprint: canReprint ?? this.canReprint,
      canFillStock: canFillStock ?? this.canFillStock,
      isActive: isActive ?? this.isActive,
    );
  }
}
