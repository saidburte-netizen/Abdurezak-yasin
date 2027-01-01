import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/utils/uuid.dart';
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

/// All receipts for admins, with optional filters.
final allSalesProvider = FutureProvider.autoDispose
    .family<List<SaleWithItems>, AdminSaleFilter>(
      (ref, filter) =>
          ref.watch(salesRepositoryProvider).listAllSales(filter: filter),
    );

/// Cashier receipts: server calls, plus a small local cache of recent
/// receipts so the list still opens offline.
class AdminSaleFilter {
  const AdminSaleFilter({this.shopId, this.cashierId, this.from, this.to});

  final String? shopId;
  final String? cashierId;
  final DateTime? from;
  final DateTime? to;

  @override
  bool operator ==(Object other) =>
      other is AdminSaleFilter &&
      other.shopId == shopId &&
      other.cashierId == cashierId &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(shopId, cashierId, from, to);
}

class SalesRepository {
  SalesRepository(this._client, this._db);

  final SupabaseClient _client;
  final AppDatabase _db;

  static const String cacheKey = 'recent_receipts';
  static const int cacheLimit = 30;

  static const String _saleSelect =
      'id, receipt_number, shop_id, cashier_id, status, subtotal, '
      'discount_amount, tax_amount, total, payment_method, payment_reference, '
      'payment_photo_path, cash_received, change_amount, business_date, '
      'created_at, voided_at, void_reason, receipt_snapshot, receipt_edited, '
      'cashier:profiles!sales_cashier_id_fkey(full_name), '
      'shop:shops!sales_shop_id_fkey(name)';
  static const String _itemSelect =
      'sale_id, product_id, product_name, category_name, unit, quantity, '
      'unit_price, line_total';

  static const String paymentProofBucket = 'payment-proofs';

  /// Writes photo bytes to the private bucket under the cashier id folder
  /// so the storage policy allows the upload.
  Future<String> _putProof({
    required String path,
    required Uint8List bytes,
    required String extension,
  }) async {
    final ext = extension.toLowerCase().replaceAll('.', '');
    final safeExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
    final contentType = safeExt == 'png'
        ? 'image/png'
        : safeExt == 'webp'
        ? 'image/webp'
        : 'image/jpeg';
    await _client.storage
        .from(paymentProofBucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: true),
        );
    return path;
  }

  /// Uploads a payment photo to the private bucket. The path starts with the
  /// cashier id so the storage policy allows it.
  Future<String> uploadPaymentProof({
    required String userId,
    required String saleId,
    required Uint8List bytes,
    required String extension,
  }) async {
    try {
      final ext = extension.toLowerCase().replaceAll('.', '');
      final safeExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
      return await _putProof(
        path: '$userId/$saleId.$safeExt',
        bytes: bytes,
        extension: safeExt,
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Uploads a transfer receipt photo as soon as the user saves it.
  ///
  /// The path is kept on the sale when the user confirms the sale. A photo
  /// that is not kept is removed with [deleteOwnPaymentProof].
  Future<String> uploadTransferPhoto({
    required String userId,
    required Uint8List bytes,
    required String extension,
  }) async {
    try {
      final ext = extension.toLowerCase().replaceAll('.', '');
      final safeExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
      return await _putProof(
        path: '$userId/transfer-${generateUuid()}.$safeExt',
        bytes: bytes,
        extension: safeExt,
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Best effort: removes a transfer photo the cashier uploaded but did not
  /// keep on a sale (removed, changed or cancelled before the sale).
  Future<void> deleteOwnPaymentProof(String path) async {
    try {
      await _client.storage.from(paymentProofBucket).remove([path]);
    } catch (_) {
      // The sale never points at this file, so a leftover can be ignored.
    }
  }

  /// Short-lived link to view a payment photo (admin or the sale owner).
  Future<String?> paymentProofUrl(String path) async {
    try {
      return await _client.storage
          .from(paymentProofBucket)
          .createSignedUrl(path, 300);
    } catch (_) {
      return null;
    }
  }

  /// Admin only: removes the transfer photo from the receipt and storage.
  Future<void> deleteSalePaymentPhoto({
    required String saleId,
    required String path,
  }) async {
    try {
      await _client.rpc(
        'admin_delete_sale_payment_photo',
        params: {'p_sale_id': saleId},
      );
      try {
        await _client.storage.from(paymentProofBucket).remove([path]);
      } catch (_) {
        // The receipt no longer points to the photo. A leftover object can
        // still be removed by an admin later.
      }
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Recent receipts of the signed-in cashier, newest first.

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

  /// Admin edit of a saved receipt. One server transaction corrects items,
  /// stock, totals and the snapshot. Returns the updated receipt.
  Future<SaleWithItems> editSale(Map<String, dynamic> payload) async {
    try {
      final response = await _client.rpc(
        'admin_edit_sale',
        params: {'p_sale': payload},
      );
      return SaleWithItems.fromRpc(Map<String, dynamic>.from(response as Map));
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
          .isFilter('deleted_at', null)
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

  /// All receipts for admins, newest first, with optional filters.
  Future<List<SaleWithItems>> listAllSales({
    AdminSaleFilter filter = const AdminSaleFilter(),
  }) async {
    try {
      var query = _client
          .from('sales')
          .select(_saleSelect)
          .isFilter('deleted_at', null);
      if (filter.shopId != null && filter.shopId!.isNotEmpty) {
        query = query.eq('shop_id', filter.shopId!);
      }
      if (filter.cashierId != null && filter.cashierId!.isNotEmpty) {
        query = query.eq('cashier_id', filter.cashierId!);
      }
      if (filter.from != null) {
        query = query.gte('created_at', filter.from!.toUtc().toIso8601String());
      }
      if (filter.to != null) {
        query = query.lte('created_at', filter.to!.toUtc().toIso8601String());
      }
      final rows = await query.order('created_at', ascending: false).limit(200);
      return await _withItems(rows);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<SaleWithItems?> getOwnSale(String id) => getSale(id);

  /// One receipt with its lines. RLS allows the owner cashier and admins.
  Future<SaleWithItems?> getSale(String id) async {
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
