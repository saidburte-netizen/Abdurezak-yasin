import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/product.dart';

final productRepositoryProvider = Provider<ProductRepository>(
  (ref) => ProductRepository(ref.watch(supabaseClientProvider)),
);

final productsProvider = FutureProvider.autoDispose<List<Product>>(
  (ref) => ref.watch(productRepositoryProvider).list(),
);

final productProvider = FutureProvider.autoDispose.family<Product, String>((
  ref,
  id,
) {
  return ref.watch(productRepositoryProvider).getById(id);
});

final priceHistoryProvider = FutureProvider.autoDispose
    .family<List<PriceHistoryEntry>, String>((ref, productId) {
      return ref.watch(productRepositoryProvider).priceHistory(productId);
    });

class ProductRepository {
  ProductRepository(this._client);

  final SupabaseClient _client;

  static const String imageBucket = 'product-images';
  static const String _select =
      'id, category_id, name, price, unit, image_url, low_stock_level, is_active, categories(name)';

  Future<List<Product>> list() async {
    try {
      final rows = await _client
          .from('products')
          .select(_select)
          .isFilter('deleted_at', null)
          .order('name');
      return rows.map(Product.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Product> getById(String id) async {
    try {
      final row = await _client
          .from('products')
          .select(_select)
          .eq('id', id)
          .maybeSingle();
      if (row == null) {
        throw const NotFoundFailure(message: 'This price tag was not found.');
      }
      return Product.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Product> create(ProductInput input) async {
    try {
      final row = await _client
          .from('products')
          .insert(input.toMap())
          .select(_select)
          .single();
      return Product.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Product> update(String id, ProductInput input) async {
    try {
      final row = await _client.rpc(
        'admin_save_record',
        params: {
          'p_entity': 'price_tag',
          'p_payload': {'id': id, ...input.toMap()},
        },
      );
      return Product.fromMap(Map<String, dynamic>.from(row as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<void> deleteProduct(String id, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_record',
        params: {
          'p_entity': 'price_tag',
          'p_id': id,
          'p_reason': reason.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Product> setActive(String id, bool active) async {
    try {
      final row = await _client
          .from('products')
          .update({'is_active': active})
          .eq('id', id)
          .select(_select)
          .single();
      return Product.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<PriceHistoryEntry>> priceHistory(String productId) async {
    try {
      final rows = await _client
          .from('price_history')
          .select('old_price, new_price, changed_at, profiles(full_name)')
          .eq('product_id', productId)
          .order('changed_at', ascending: false)
          .limit(50);
      return rows.map(PriceHistoryEntry.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Uploads a product image and returns its public URL.
  Future<String> uploadImage({
    required String productId,
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final lower = fileName.toLowerCase();
      final extension = lower.endsWith('.png')
          ? 'png'
          : lower.endsWith('.webp')
          ? 'webp'
          : 'jpg';
      final contentType = extension == 'png'
          ? 'image/png'
          : extension == 'webp'
          ? 'image/webp'
          : 'image/jpeg';
      final path =
          'products/$productId/${DateTime.now().millisecondsSinceEpoch}.$extension';
      await _client.storage
          .from(imageBucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: contentType, upsert: true),
          );
      return _client.storage.from(imageBucket).getPublicUrl(path);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
