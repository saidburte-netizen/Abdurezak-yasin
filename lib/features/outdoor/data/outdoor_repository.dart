import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/outdoor_queue.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/outdoor.dart';

final outdoorRepositoryProvider = Provider<OutdoorRepository>(
  (ref) => OutdoorRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(offlineOutdoorStoreProvider),
  ),
);

final outdoorOverviewProvider =
    FutureProvider.autoDispose<List<OutdoorShopSummary>>(
      (ref) => ref.watch(outdoorRepositoryProvider).overview(),
    );

final outdoorStatementProvider = FutureProvider.autoDispose
    .family<OutdoorStatement, String>(
      (ref, shopId) => ref.watch(outdoorRepositoryProvider).statement(shopId),
    );

final outdoorReportProvider = FutureProvider.autoDispose
    .family<OutdoorReport, OutdoorReportFilter>(
      (ref, filter) => ref.watch(outdoorRepositoryProvider).report(filter),
    );

String outdoorIsoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Outdoor shops are completely separate from branch shops. All writes go
/// through admin-only RPCs. Offline entries wait in the local queue and sync
/// later without duplicates (the server is idempotent by record id).
class OutdoorRepository {
  OutdoorRepository(this._client, this._store);

  final SupabaseClient _client;
  final OfflineOutdoorStore _store;

  Future<List<OutdoorShopSummary>> overview() async {
    try {
      final response = await _client.rpc('outdoor_overview');
      return (response as List? ?? const [])
          .whereType<Map>()
          .map((e) => OutdoorShopSummary.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<OutdoorStatement> statement(String shopId) async {
    try {
      final response = await _client.rpc(
        'outdoor_statement',
        params: {'p_shop_id': shopId},
      );
      return OutdoorStatement.fromMap(
        Map<String, dynamic>.from(response as Map),
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<OutdoorReport> report(OutdoorReportFilter filter) async {
    try {
      final response = await _client.rpc(
        'outdoor_report',
        params: {
          'p_from': outdoorIsoDate(filter.from),
          'p_to': outdoorIsoDate(filter.to),
          'p_shop_id': filter.shopId,
        },
      );
      return OutdoorReport.fromMap(Map<String, dynamic>.from(response as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<OutdoorDelivery?> getDelivery(String id) async {
    try {
      final row = await _client
          .from('outdoor_deliveries')
          .select(
            'id, shop_id, business_date, total, note, place, '
            'outdoor_delivery_items(category_name, product_id, price_tag, '
            'unit, quantity, unit_price, line_total)',
          )
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final map = Map<String, dynamic>.from(row);
      map['items'] = map['outdoor_delivery_items'];
      return OutdoorDelivery.fromMap(map);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<OutdoorPayment?> getPayment(String id) async {
    try {
      final row = await _client
          .from('outdoor_payments')
          .select('id, shop_id, business_date, amount, method, reference')
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      return OutdoorPayment.fromMap(Map<String, dynamic>.from(row));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Saves an outdoor shop. Returns true when it was saved on this device
  /// and will sync later.
  Future<bool> saveShop(Map<String, dynamic> payload) async {
    try {
      await _client.rpc('save_outdoor_shop', params: {'p_shop': payload});
      return false;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        await _store.enqueue(
          id: payload['id'] as String,
          kind: 'shop',
          shopId: payload['id'] as String,
          payload: payload,
        );
        return true;
      }
      throw failure;
    }
  }

  Future<bool> saveDelivery(Map<String, dynamic> payload) async {
    try {
      await _client.rpc(
        'save_outdoor_delivery',
        params: {'p_delivery': payload},
      );
      return false;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        await _store.enqueue(
          id: payload['id'] as String,
          kind: 'delivery',
          shopId: payload['shop_id'] as String,
          payload: payload,
        );
        return true;
      }
      throw failure;
    }
  }

  Future<bool> savePayment(Map<String, dynamic> payload) async {
    try {
      await _client.rpc('save_outdoor_payment', params: {'p_payment': payload});
      return false;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        await _store.enqueue(
          id: payload['id'] as String,
          kind: 'payment',
          shopId: payload['shop_id'] as String,
          payload: payload,
        );
        return true;
      }
      throw failure;
    }
  }

  /// Sets the total paid amount of one outdoor shop. The server adds a
  /// payment when the amount goes up and corrects payments when it goes down.
  Future<void> setPaid({
    required String shopId,
    required String amount,
    required String method,
    required String businessDate,
    String? reference,
  }) async {
    try {
      await _client.rpc(
        'admin_set_outdoor_paid',
        params: {
          'p_shop_id': shopId,
          'p_amount': amount,
          'p_method': method,
          'p_business_date': businessDate,
          'p_reference': reference,
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Sends one queued outdoor entry to the server. Safe to retry.
  Future<void> pushQueued(String kind, Map<String, dynamic> payload) async {
    switch (kind) {
      case 'shop':
        await _client.rpc('save_outdoor_shop', params: {'p_shop': payload});
      case 'delivery':
        await _client.rpc(
          'save_outdoor_delivery',
          params: {'p_delivery': payload},
        );
      case 'payment':
        await _client.rpc(
          'save_outdoor_payment',
          params: {'p_payment': payload},
        );
    }
  }
}
