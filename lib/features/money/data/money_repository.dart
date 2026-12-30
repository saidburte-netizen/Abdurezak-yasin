import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/money_entry.dart';

final moneyRepositoryProvider = Provider<MoneyRepository>(
  (ref) => MoneyRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(appDatabaseProvider),
  ),
);

/// Filters for the Money screen. Null means all.
class MoneyFilter {
  const MoneyFilter({
    this.shopId,
    this.cashierId,
    this.type,
    this.from,
    this.to,
  });

  final String? shopId;
  final String? cashierId;
  final MoneyEntryType? type;
  final DateTime? from;
  final DateTime? to;

  @override
  bool operator ==(Object other) =>
      other is MoneyFilter &&
      other.shopId == shopId &&
      other.cashierId == cashierId &&
      other.type == type &&
      other.from?.toIso8601String() == from?.toIso8601String() &&
      other.to?.toIso8601String() == to?.toIso8601String();

  @override
  int get hashCode => Object.hash(
    shopId,
    cashierId,
    type,
    from?.toIso8601String(),
    to?.toIso8601String(),
  );
}

/// Money entries from the server, newest first, with a small offline cache.
final moneyEntriesProvider = FutureProvider.autoDispose
    .family<List<MoneyEntry>, MoneyFilter>(
      (ref, filter) => ref.watch(moneyRepositoryProvider).list(filter: filter),
    );

class MoneyRepository {
  MoneyRepository(this._client, this._db);

  final SupabaseClient _client;
  final AppDatabase _db;

  static const String cacheKey = 'recent_money_entries';

  static const String _select =
      'id, shop_id, recorded_by, entry_type, amount, reason, paid_by, '
      'status, business_date, recorded_at, voided_at, void_reason, '
      'recorded_by_profile:profiles!money_entries_recorded_by_fkey(full_name), '
      'shops(name)';

  static String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<List<MoneyEntry>> list({
    MoneyFilter filter = const MoneyFilter(),
  }) async {
    try {
      var query = _client
          .from('money_entries')
          .select(_select)
          .isFilter('deleted_at', null);
      if (filter.shopId != null && filter.shopId!.isNotEmpty) {
        query = query.eq('shop_id', filter.shopId!);
      }
      if (filter.cashierId != null && filter.cashierId!.isNotEmpty) {
        query = query.eq('recorded_by', filter.cashierId!);
      }
      if (filter.type != null) {
        query = query.eq('entry_type', filter.type!.dbValue);
      }
      if (filter.from != null) {
        query = query.gte('business_date', _isoDate(filter.from!));
      }
      if (filter.to != null) {
        query = query.lte('business_date', _isoDate(filter.to!));
      }
      final rows = await query
          .order('recorded_at', ascending: false)
          .limit(500);
      final list = rows
          .map((e) => MoneyEntry.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      await _remember(list);
      return list;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await readCached();
        if (cached.isNotEmpty) return _applyFilter(cached, filter);
      }
      throw failure;
    }
  }

  /// Saves one entry through `record_money_entry`. Safe to retry with the
  /// same id: the server returns the first entry and writes nothing twice.
  Future<MoneyEntry> recordEntry(
    Map<String, dynamic> payload, {
    String recordedByName = '',
    String? shopName,
  }) async {
    try {
      final response = await _client.rpc(
        'record_money_entry',
        params: {'p_entry': payload},
      );
      final map = Map<String, dynamic>.from(response as Map);
      map['recorded_by_name'] =
          (map['recorded_by_name'] as String?) ?? recordedByName;
      if (shopName != null) {
        map['shops'] = {'name': shopName};
      }
      return MoneyEntry.fromMap(map);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin edit of an expense or income entry. Old and new values go to
  /// History on the server.
  Future<void> editEntry(Map<String, dynamic> payload) async {
    try {
      await _client.rpc(
        'admin_save_record',
        params: {'p_entity': 'money_entry', 'p_payload': payload},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Admin soft delete of an entry with a reason. It leaves lists and totals
  /// and stays in History.
  Future<void> deleteEntry(String id, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_record',
        params: {
          'p_entity': 'money_entry',
          'p_id': id,
          'p_reason': reason.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// A wrong entry is voided by an admin with a reason. It stays visible.
  Future<MoneyEntry> voidEntry(String id, String reason) async {
    try {
      final response = await _client.rpc(
        'void_money_entry',
        params: {'p_entry_id': id, 'p_reason': reason.trim()},
      );
      final entry = MoneyEntry.fromMap(
        Map<String, dynamic>.from(response as Map),
      );
      final cached = await readCached();
      final updated = [for (final e in cached) e.id == id ? entry : e];
      await _remember(updated);
      return entry;
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  List<MoneyEntry> _applyFilter(List<MoneyEntry> list, MoneyFilter filter) {
    final from = filter.from;
    final to = filter.to;
    return list.where((e) {
      if (filter.shopId != null &&
          filter.shopId!.isNotEmpty &&
          e.shopId != filter.shopId) {
        return false;
      }
      if (filter.cashierId != null &&
          filter.cashierId!.isNotEmpty &&
          e.recordedBy != filter.cashierId) {
        return false;
      }
      if (filter.type != null && e.entryType != filter.type) return false;
      if (from != null &&
          e.businessDate.isBefore(DateTime(from.year, from.month, from.day))) {
        return false;
      }
      if (to != null &&
          e.businessDate.isAfter(DateTime(to.year, to.month, to.day))) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _remember(List<MoneyEntry> fresh) async {
    if (fresh.isEmpty) return;
    final cached = await readCached();
    final byId = <String, MoneyEntry>{
      for (final e in fresh) e.id: e,
      for (final e in cached) e.id: e,
    };
    final merged = byId.values.toList()
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final trimmed = merged.take(200).map((e) => e.toCacheMap()).toList();
    await _db.writeSetting(cacheKey, jsonEncode(trimmed));
  }

  Future<List<MoneyEntry>> readCached() async {
    final raw = await _db.readSetting(cacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => MoneyEntry.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
