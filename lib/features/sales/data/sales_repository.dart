import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/sale.dart';

final salesRepositoryProvider = Provider<SalesRepository>(
  (ref) => SalesRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(appDatabaseProvider),
  ),
);

/// Receipts of the signed-in cashier, newest first.
final ownSalesProvider = FutureProvider.autoDispose<List<SaleWithItems>>(
  (ref) => ref.watch(salesRepositoryProvider).listOwnSales(),
);

/// Cashier receipts: server calls, plus a small local cache of recent
/// receipts so the list still opens offline.
class SalesRepository {
  SalesRepository(this._client, this._db);

  final SupabaseClient _client;
  final AppDatabase _db;

  static const String cacheKey = 'recent_receipts';
  static const int cacheLimit = 30;

  static const String _saleSelect =
      'id, receipt_number, shop_id, cashier_id, status, subtotal, '
      'discount_amount, tax_amount, total, payment_method, payment_reference, '
      'cash_received, change_amount, business_date, created_at, voided_at, '
      'void_reason';
  static const String _itemSelect =
      'sale_id, product_id, product_name, category_name, unit, quantity, '
      'unit_price, line_total';

  /// Calls the `create_sale` RPC. Safe to retry with the same sale id.
  Future<SaleWithItems> createSale(Map<String, dynamic> payload) async {
    try {
      final response = await _client.rpc(
        'create_sale',
        params: {'p_sale': payload},
      );
      final result = SaleWithItems.fromRpc(
        Map<String, dynamic>.from(response as Map),
      );
      await _remember([result]);
      return result;
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Recent receipts of the signed-in cashier, newest first.
  Future<List<SaleWithItems>> listOwnSales({int limit = cacheLimit}) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return const [];
    try {
      final rows = await _client
          .from('sales')
          .select(_saleSelect)
          .eq('cashier_id', userId)
          .order('created_at', ascending: false)
          .limit(limit);
      final list = await _withItems(rows);
      await _remember(list);
      return list;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await readCached();
        if (cached.isNotEmpty) return cached;
      }
      throw failure;
    }
  }

  Future<SaleWithItems?> getOwnSale(String id) async {
    try {
      final row = await _client
          .from('sales')
          .select(_saleSelect)
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final items = await _client
          .from('sale_items')
          .select(_itemSelect)
          .eq('sale_id', id);
      return SaleWithItems(
        sale: Sale.fromMap(row),
        items: items.map(SaleItem.fromMap).toList(),
      );
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await readCached();
        for (final entry in cached) {
          if (entry.sale.id == id) return entry;
        }
      }
      throw failure;
    }
  }

  Future<List<SaleWithItems>> _withItems(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final ids = rows.map((r) => r['id'] as String).toList();
    final itemRows = await _client
        .from('sale_items')
        .select(_itemSelect)
        .inFilter('sale_id', ids);
    final bySale = <String, List<SaleItem>>{};
    for (final item in itemRows) {
      final saleId = item['sale_id'] as String;
      bySale.putIfAbsent(saleId, () => []).add(SaleItem.fromMap(item));
    }
    return [
      for (final row in rows)
        SaleWithItems(
          sale: Sale.fromMap(row),
          items: bySale[row['id'] as String] ?? const [],
        ),
    ];
  }

  Future<void> _remember(List<SaleWithItems> fresh) async {
    if (fresh.isEmpty) return;
    final cached = await readCached();
    final byId = <String, SaleWithItems>{
      for (final item in fresh) item.sale.id: item,
    };
    for (final old in cached) {
      byId.putIfAbsent(old.sale.id, () => old);
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.sale.createdAt.compareTo(a.sale.createdAt));
    final trimmed = merged.take(cacheLimit).map((e) => e.toCacheMap()).toList();
    await _db.writeSetting(cacheKey, jsonEncode(trimmed));
  }

  Future<List<SaleWithItems>> readCached() async {
    final raw = await _db.readSetting(cacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => SaleWithItems.fromCacheMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
