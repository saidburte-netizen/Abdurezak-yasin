import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/void_request.dart';

final voidRepositoryProvider = Provider<VoidRepository>(
  (ref) => VoidRepository(ref.watch(supabaseClientProvider)),
);

final voidRequestsProvider = FutureProvider.autoDispose<List<VoidRequest>>(
  (ref) => ref.watch(voidRepositoryProvider).listRequests(),
);

final syncConflictsProvider = FutureProvider.autoDispose<List<SyncConflict>>(
  (ref) => ref.watch(voidRepositoryProvider).listConflicts(),
);

class VoidRepository {
  VoidRepository(this._client);

  final SupabaseClient _client;

  static const String _requestSelect =
      'id, sale_id, requested_by, reason, status, review_note, created_at, '
      'reviewed_at, sales(receipt_number, total, status, shops(name)), '
      'profiles!void_requests_requested_by_fkey(full_name)';

  /// Cashier asks the admin to void one of their own receipts.
  Future<void> requestVoid(String saleId, String reason) async {
    try {
      await _client.rpc(
        'request_void',
        params: {'p_sale_id': saleId, 'p_reason': reason.trim()},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin approves (stock is restored) or rejects a void request.
  Future<void> review({
    required String requestId,
    required bool approve,
    String? note,
  }) async {
    try {
      await _client.rpc(
        'review_void_request',
        params: {
          'p_request_id': requestId,
          'p_approve': approve,
          'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Void requests. RLS shows an admin all rows and a cashier only their own.
  Future<List<VoidRequest>> listRequests({int limit = 100}) async {
    try {
      final rows = await _client
          .from('void_requests')
          .select(_requestSelect)
          .order('created_at', ascending: false)
          .limit(limit);
      return rows.map(VoidRequest.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<List<SyncConflict>> listConflicts({int limit = 100}) async {
    try {
      final rows = await _client
          .from('sync_conflicts')
          .select(
            'id, sale_id, shop_id, reason, status, payload, created_at, '
            'resolution_note, profiles!sync_conflicts_cashier_id_fkey(full_name), '
            'shops(name)',
          )
          .order('created_at', ascending: false)
          .limit(limit);
      return rows.map(SyncConflict.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Keeps an offline sale that failed on sync for admin review.
  Future<void> reportConflict({
    required String saleId,
    required String shopId,
    required Map<String, dynamic> payload,
    required String reason,
  }) async {
    try {
      await _client.rpc(
        'report_sync_conflict',
        params: {
          'p_sale_id': saleId,
          'p_shop_id': shopId,
          'p_payload': payload,
          'p_reason': reason,
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<void> resolveConflict({
    required String conflictId,
    required bool dismiss,
    String? note,
  }) async {
    try {
      await _client.rpc(
        'resolve_sync_conflict',
        params: {
          'p_conflict_id': conflictId,
          'p_dismiss': dismiss,
          'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
