class Shop {
  const Shop({
    required this.id,
    required this.name,
    required this.address,
    required this.phone,
    required this.isActive,
  });

  final String id;
  final String name;
  final String? address;
  final String? phone;
  final bool isActive;

  factory Shop.fromMap(Map<String, dynamic> map) {
    return Shop(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      address: map['address'] as String?,
      phone: map['phone'] as String?,
      isActive: map['is_active'] as bool? ?? true,
    );
  }
}

class ShopInput {
  const ShopInput({required this.name, this.address, this.phone});

  final String name;
  final String? address;
  final String? phone;

  Map<String, dynamic> toMap() => {
    'name': name.trim(),
    'address': _clean(address),
    'phone': _clean(phone),
  };

  static String? _clean(String? value) {
    final text = value?.trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}
