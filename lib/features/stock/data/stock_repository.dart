import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/utils/uuid.dart';
import '../domain/stock.dart';

final stockRepositoryProvider = Provider<StockRepository>(
  (ref) => StockRepository(ref.watch(supabaseClientProvider)),
);

/// Current stock per product for one shop, sorted by name.
final shopStockProvider = FutureProvider.autoDispose
    .family<List<StockLine>, String>(
      (ref, shopId) => ref.watch(stockRepositoryProvider).listStock(shopId),
    );

/// Daily stock picture for one shop and date. Key: "shopId|yyyy-MM-dd".
final dayStockProvider = FutureProvider.autoDispose
    .family<List<DayStockRow>, String>((ref, key) {
      final parts = key.split('|');
      final date = DateTime.parse(parts[1]);
      return ref.watch(stockRepositoryProvider).stockSummary(parts[0], date);
    });

/// Saved stock deliveries for one shop (editable records).
final stockDeliveriesProvider = FutureProvider.autoDispose
    .family<List<StockDeliveryRecord>, String>(
      (ref, shopId) =>
          ref.watch(stockRepositoryProvider).listDeliveries(shopId),
    );

/// Manual stock entries for one shop (editable records).
final stockEntriesProvider = FutureProvider.autoDispose
    .family<List<StockEntryRecord>, String>(
      (ref, shopId) => ref.watch(stockRepositoryProvider).listEntries(shopId),
    );

/// Latest ledger rows for one shop.
final stockMovementsProvider = FutureProvider.autoDispose
    .family<List<StockMovement>, String>(
      (ref, shopId) => ref.watch(stockRepositoryProvider).listMovements(shopId),
    );

class StockRepository {
  StockRepository(this._client);

  final SupabaseClient _client;

  Future<List<StockLine>> listStock(String shopId) async {
    try {
      final productRows = await _client
          .from('products')
          .select(
            'id, category_id, name, price, unit, image_url, '
            'low_stock_level, is_active, categories(name)',
          )
          .eq('is_active', true)
          .isFilter('deleted_at', null)
          .order('name');
      final stockRows = await _client
          .from('shop_stock')
          .select('product_id, quantity')
          .eq('shop_id', shopId);
      final stockMap = <String, dynamic>{
        for (final row in stockRows)
          (row as Map)['product_id'] as String: row['quantity'],
      };
      final list = (productRows as List).map((row) {
        final product = Map<String, dynamic>.from(row as Map);
        final quantity = stockMap[product['id']];
        return StockLine.fromMap({
          'products': product,
          'quantity': quantity ?? 0,
        });
      }).toList()..sort((a, b) => a.name.compareTo(b.name));
      return list;
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<DayStockRow>> stockSummary(String shopId, DateTime date) async {
    try {
      final response = await _client.rpc(
        'stock_summary',
        params: {'p_shop_id': shopId, 'p_date': Formatters.isoDate(date)},
      );
      return (response as List)
          .map((e) => DayStockRow.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<StockMovement>> listMovements(
    String shopId, {
    int limit = 60,
  }) async {
    try {
      final rows = await _client
          .from('stock_movements')
          .select(
            'id, movement_type, quantity_change, quantity_before, '
            'quantity_after, note, created_at, products(name), '
            'profiles!stock_movements_created_by_fkey(full_name)',
          )
          .eq('shop_id', shopId)
          .order('id', ascending: false)
          .limit(limit);
      return rows.map(StockMovement.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Adds received quantities to a shop. Allowed for an admin, or for a
  /// cashier of that shop with the fill-stock permission.
  Future<void> recordDelivery({
    required String shopId,
    required List<Map<String, String>> lines,
    String? note,
  }) async {
    try {
      await _client.rpc(
        'record_delivery',
        params: {
          'p_shop_id': shopId,
          'p_items': lines,
          'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
          'p_delivery_id': generateUuid(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<StockDeliveryRecord>> listDeliveries(
    String shopId, {
    int limit = 100,
  }) async {
    try {
      final rows = await _client
          .from('stock_deliveries')
          .select(
            'id, shop_id, business_date, note, created_at, '
            'profiles!stock_deliveries_created_by_fkey(full_name), '
            'stock_delivery_items(product_id, product_name, unit, quantity)',
          )
          .eq('shop_id', shopId)
          .isFilter('deleted_at', null)
          .order('business_date', ascending: false)
          .order('created_at', ascending: false)
          .limit(limit);
      return rows
          .map((e) => StockDeliveryRecord.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<StockEntryRecord>> listEntries(
    String shopId, {
    int limit = 100,
  }) async {
    try {
      final rows = await _client
          .from('stock_entries')
          .select(
            'id, shop_id, product_id, movement_type, quantity_change, note, '
            'business_date, created_at, products(name), '
            'profiles!stock_entries_created_by_fkey(full_name)',
          )
          .eq('shop_id', shopId)
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false)
          .limit(limit);
      return rows
          .map((e) => StockEntryRecord.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin edit of a stock delivery. Corrects stock in one transaction.
  Future<void> editStockDelivery(Map<String, dynamic> payload) async {
    try {
      await _client.rpc(
        'admin_edit_stock_delivery',
        params: {'p_delivery': payload},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin edit of a manual stock entry. Corrects stock in one transaction.
  Future<void> editStockEntry(Map<String, dynamic> payload) async {
    try {
      await _client.rpc('admin_edit_stock_entry', params: {'p_entry': payload});
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin correction: return, damage or a signed adjustment.
  Future<void> adjustStock({
    required String shopId,
    required String productId,
    required String type,
    required String quantity,
    String? note,
  }) async {
    try {
      await _client.rpc(
        'adjust_stock',
        params: {
          'p_shop_id': shopId,
          'p_product_id': productId,
          'p_movement_type': type,
          'p_quantity': quantity,
          'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
