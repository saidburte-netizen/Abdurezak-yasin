import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/shop.dart';

final shopRepositoryProvider = Provider<ShopRepository>(
  (ref) => ShopRepository(ref.watch(supabaseClientProvider)),
);

final shopsProvider = FutureProvider<List<Shop>>(
  (ref) => ref.watch(shopRepositoryProvider).list(),
);

class ShopRepository {
  ShopRepository(this._client);

  final SupabaseClient _client;

  Future<List<Shop>> list() async {
    try {
      final rows = await _client
          .from('shops')
          .select('id, name, address, phone, is_active')
          .isFilter('deleted_at', null)
          .order('name')
          .timeout(const Duration(seconds: 20));
      return rows.map(Shop.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Shop> create(ShopInput input) async {
    try {
      final row = await _client
          .from('shops')
          .insert(input.toMap())
          .select('id, name, address, phone, is_active')
          .single();
      return Shop.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Shop> update(String id, ShopInput input) async {
    try {
      final row = await _client.rpc(
        'admin_save_record',
        params: {
          'p_entity': 'shop',
          'p_payload': {'id': id, ...input.toMap()},
        },
      );
      return Shop.fromMap(Map<String, dynamic>.from(row as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<void> deleteShop(String id, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_record',
        params: {'p_entity': 'shop', 'p_id': id, 'p_reason': reason.trim()},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Shop> setActive(String id, bool active) async {
    try {
      final row = await _client
          .from('shops')
          .update({'is_active': active})
          .eq('id', id)
          .select('id, name, address, phone, is_active')
          .single();
      return Shop.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
