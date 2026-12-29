import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/validation/validators.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../categories/domain/category.dart';
import '../../products/domain/product.dart';
import '../../settings/data/settings_repository.dart';
import '../../settings/domain/shop_settings.dart';
import '../../shops/domain/shop.dart';

/// Everything the sale screen needs for one shop, from the server or cache.
class SaleCatalog {
  const SaleCatalog({
    required this.shopId,
    required this.shop,
    required this.products,
    required this.categories,
    required this.stock,
    required this.settings,
    required this.fromCache,
  });

  final String shopId;
  final Shop shop;
  final List<Product> products;
  final List<Category> categories;

  /// Current stock quantity per product id for this shop.
  final Map<String, num> stock;
  final ShopSettings settings;

  /// True when the data came from the local cache (offline).
  final bool fromCache;

  bool get isUsable => shop.id.isNotEmpty;
}

final saleCatalogRepositoryProvider = Provider<SaleCatalogRepository>(
  (ref) => SaleCatalogRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(appDatabaseProvider),
    ref.watch(settingsRepositoryProvider),
  ),
);

/// Catalog for the signed-in cashier's shop.
final saleCatalogProvider = FutureProvider.autoDispose<SaleCatalog>((ref) {
  final profile = ref.watch(currentProfileProvider);
  if (profile == null || profile.shopId == null) {
    return Future.value(
      SaleCatalog(
        shopId: '',
        shop: const Shop(
          id: '',
          name: '',
          address: null,
          phone: null,
          isActive: false,
        ),
        products: const [],
        categories: const [],
        stock: const {},
        settings: ShopSettings.defaults,
        fromCache: false,
      ),
    );
  }
  return ref
      .watch(saleCatalogRepositoryProvider)
      .load(shopId: profile.shopId!, shopName: profile.shopName ?? '');
});

/// Catalog for any shop. Admins pick the shop on the sale and stock screens.
final saleCatalogForShopProvider = FutureProvider.autoDispose
    .family<SaleCatalog, String>((ref, shopId) {
      if (shopId.isEmpty) {
        return Future.value(emptySaleCatalog());
      }
      return ref
          .watch(saleCatalogRepositoryProvider)
          .load(shopId: shopId, shopName: '');
    });

/// Catalog used when no shop is chosen yet.
SaleCatalog emptySaleCatalog() => SaleCatalog(
  shopId: '',
  shop: const Shop(
    id: '',
    name: '',
    address: null,
    phone: null,
    isActive: false,
  ),
  products: const [],
  categories: const [],
  stock: const {},
  settings: ShopSettings.defaults,
  fromCache: false,
);

class SaleCatalogRepository {
  SaleCatalogRepository(this._client, this._db, this._settings);

  final SupabaseClient _client;
  final AppDatabase _db;
  final SettingsRepository _settings;

  static const String _productSelect =
      'id, category_id, name, price, unit, image_url, low_stock_level, '
      'is_active, categories(name)';

  Future<SaleCatalog> load({
    required String shopId,
    required String shopName,
  }) async {
    try {
      final productRows = await _client
          .from('products')
          .select(_productSelect)
          .order('name');
      final categoryRows = await _client
          .from('categories')
          .select('id, name, sort_order, is_active')
          .order('sort_order')
          .order('name');
      final stockRows = await _client
          .from('shop_stock')
          .select('product_id, quantity')
          .eq('shop_id', shopId);
      final shopRow = await _client
          .from('shops')
          .select('id, name, address, phone, is_active')
          .eq('id', shopId)
          .maybeSingle();
      final settings = await _settings.fetch();

      final products = (productRows as List)
          .map((e) => Product.fromMap(Map<String, dynamic>.from(e as Map)))
          .where((p) => p.isActive)
          .toList();
      final categories = (categoryRows as List)
          .map((e) => Category.fromMap(Map<String, dynamic>.from(e as Map)))
          .where((c) => c.isActive)
          .toList();
      final stock = <String, num>{
        for (final row in stockRows)
          (row as Map)['product_id'] as String: Validators.parseNumeric(
            row['quantity'],
          ),
      };
      final shop = shopRow == null
          ? Shop(
              id: shopId,
              name: shopName,
              address: null,
              phone: null,
              isActive: true,
            )
          : Shop.fromMap(shopRow);

      await _saveCache(
        shop: shop,
        products: products,
        categories: categories,
        stock: stock,
      );

      return SaleCatalog(
        shopId: shopId,
        shop: shop,
        products: products,
        categories: categories,
        stock: stock,
        settings: settings,
        fromCache: false,
      );
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await _readCache(shopId, shopName);
        if (cached != null) return cached;
      }
      throw failure;
    }
  }

  Future<void> _saveCache({
    required Shop shop,
    required List<Product> products,
    required List<Category> categories,
    required Map<String, num> stock,
  }) async {
    final now = DateTime.now().toUtc();
    await _db.transaction(() async {
      await _db.delete(_db.cachedStock).go();
      await _db.delete(_db.cachedProducts).go();
      await _db.delete(_db.cachedCategories).go();
      await _db.delete(_db.cachedShops).go();
      for (final c in categories) {
        await _db
            .into(_db.cachedCategories)
            .insertOnConflictUpdate(
              CachedCategoriesCompanion.insert(
                id: c.id,
                name: c.name,
                sortOrder: c.sortOrder,
                isActive: c.isActive,
              ),
            );
      }
      for (final p in products) {
        await _db
            .into(_db.cachedProducts)
            .insertOnConflictUpdate(
              CachedProductsCompanion.insert(
                id: p.id,
                categoryId: p.categoryId,
                categoryName: Value(p.categoryName),
                name: p.name,
                price: p.price.toStringAsFixed(2),
                unit: p.unit,
                imageUrl: Value(p.imageUrl),
                lowStockLevel: p.lowStockLevel.toString(),
                isActive: p.isActive,
                updatedAt: now,
              ),
            );
      }
      for (final entry in stock.entries) {
        await _db
            .into(_db.cachedStock)
            .insertOnConflictUpdate(
              CachedStockCompanion.insert(
                shopId: shop.id,
                productId: entry.key,
                quantity: entry.value.toString(),
                updatedAt: now,
              ),
            );
      }
      if (shop.id.isNotEmpty) {
        await _db
            .into(_db.cachedShops)
            .insertOnConflictUpdate(
              CachedShopsCompanion.insert(
                id: shop.id,
                name: shop.name,
                address: Value(shop.address),
                phone: Value(shop.phone),
                isActive: shop.isActive,
              ),
            );
      }
    });
  }

  Future<SaleCatalog?> _readCache(String shopId, String shopName) async {
    final productRows = await _db.select(_db.cachedProducts).get();
    if (productRows.isEmpty) return null;
    final categoryRows = await _db.select(_db.cachedCategories).get();
    final stockRows = await _db.select(_db.cachedStock).get();
    final shopRow = await (_db.select(
      _db.cachedShops,
    )..where((t) => t.id.equals(shopId))).getSingleOrNull();
    final settings = await _settings.readCached() ?? ShopSettings.defaults;

    final products =
        productRows
            .where((p) => p.isActive)
            .map(
              (p) => Product(
                id: p.id,
                categoryId: p.categoryId,
                categoryName: p.categoryName,
                name: p.name,
                price: Validators.parseNumeric(p.price),
                unit: p.unit,
                imageUrl: p.imageUrl,
                lowStockLevel: Validators.parseNumeric(p.lowStockLevel),
                isActive: p.isActive,
              ),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    final categories =
        categoryRows
            .where((c) => c.isActive)
            .map(
              (c) => Category(
                id: c.id,
                name: c.name,
                sortOrder: c.sortOrder,
                isActive: c.isActive,
              ),
            )
            .toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    return SaleCatalog(
      shopId: shopId,
      shop: shopRow == null
          ? Shop(
              id: shopId,
              name: shopName,
              address: null,
              phone: null,
              isActive: true,
            )
          : Shop(
              id: shopRow.id,
              name: shopRow.name,
              address: shopRow.address,
              phone: shopRow.phone,
              isActive: shopRow.isActive,
            ),
      products: products,
      categories: categories,
      stock: {
        for (final s in stockRows)
          s.productId: Validators.parseNumeric(s.quantity),
      },
      settings: settings,
      fromCache: true,
    );
  }

  /// Writes the catalog to the cache without a network call (used in tests
  /// and when the app starts from cached data).
  Future<String> debugCacheDump() async {
    final rows = await _db.select(_db.cachedProducts).get();
    return jsonEncode(rows.map((r) => r.name).toList());
  }
}
