import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/history_entry.dart';

final historyRepositoryProvider = Provider<HistoryRepository>(
  (ref) => HistoryRepository(ref.watch(supabaseClientProvider)),
);

final historyProvider = FutureProvider.autoDispose<List<HistoryEntry>>(
  (ref) => ref.watch(historyRepositoryProvider).list(),
);

/// Admin History: every edit keeps old and new values; every delete keeps the
/// reason, who and when. A deleted record can be restored from here.
class HistoryRepository {
  HistoryRepository(this._client);

  final SupabaseClient _client;

  Future<List<HistoryEntry>> list({int limit = 300}) async {
    try {
      final rows = await _client
          .from('record_history')
          .select(
            'id, entity_type, entity_id, action, old_values, new_values, '
            'reason, actor_name, created_at',
          )
          .order('created_at', ascending: false)
          .limit(limit);
      return rows
          .map((e) => HistoryEntry.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Map<String, dynamic>> restore(int historyId) async {
    try {
      final response = await _client.rpc(
        'admin_restore_record',
        params: {'p_history_id': historyId},
      );
      if (response is Map) return Map<String, dynamic>.from(response);
      return const {};
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<void> saveRecord(String entity, Map<String, dynamic> payload) async {
    try {
      await _client.rpc(
        'admin_save_record',
        params: {'p_entity': entity, 'p_payload': payload},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<void> deleteRecord(String entity, String id, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_record',
        params: {'p_entity': entity, 'p_id': id, 'p_reason': reason.trim()},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Removes a deleted record from History forever.
  Future<void> purge(int historyId) async {
    try {
      await _client.rpc(
        'admin_purge_record',
        params: {'p_history_id': historyId},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
