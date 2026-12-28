class Category {
  const Category({
    required this.id,
    required this.name,
    required this.sortOrder,
    required this.isActive,
  });

  final String id;
  final String name;
  final int sortOrder;
  final bool isActive;

  factory Category.fromMap(Map<String, dynamic> map) {
    return Category(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      isActive: map['is_active'] as bool? ?? true,
    );
  }
}

class CategoryInput {
  const CategoryInput({required this.name, required this.sortOrder});

  final String name;
  final int sortOrder;

  Map<String, dynamic> toMap() => {
    'name': name.trim(),
    'sort_order': sortOrder,
  };
}
