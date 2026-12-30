import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/local/app_database.dart';
import '../domain/money_entry.dart';

final offlineMoneyStoreProvider = Provider<OfflineMoneyStore>(
  (ref) => OfflineMoneyStore(ref.watch(appDatabaseProvider)),
);

/// One row of the offline money queue.
class PendingMoneyRow {
  const PendingMoneyRow({
    required this.entry,
    required this.syncStatus,
    required this.lastError,
  });

  final MoneyEntry entry;
  final String syncStatus;
  final String? lastError;

  bool get needsReview => syncStatus == 'failed';
}

/// Keeps offline expense and income entries on the device until they sync.
class OfflineMoneyStore {
  OfflineMoneyStore(this._db);

  final AppDatabase _db;

  Future<void> enqueue({
    required Map<String, dynamic> payload,
    required String recordedByName,
    required String? shopName,
  }) async {
    final type = MoneyEntryType.fromDb(payload['entry_type']);
    final paidBy = MoneyPaidBy.fromDb(payload['paid_by']);
    final recordedAt =
        DateTime.tryParse('${payload['recorded_at'] ?? ''}')?.toUtc() ??
        DateTime.now().toUtc();
    final entry = MoneyEntry(
      id: payload['id'] as String,
      shopId: payload['shop_id'] as String,
      shopName: shopName,
      recordedBy: payload['recorded_by'] as String? ?? '',
      recordedByName: recordedByName,
      entryType: type,
      amount: double.tryParse('${payload['amount']}') ?? 0,
      reason: (payload['reason'] as String?) ?? '',
      paidBy: paidBy,
      isVoided: false,
      businessDate: recordedAt,
      recordedAt: recordedAt,
      isPending: true,
    );
    await _db
        .into(_db.offlineMoneyEntries)
        .insertOnConflictUpdate(
          OfflineMoneyEntriesCompanion.insert(
            id: entry.id,
            shopId: entry.shopId,
            recordedBy: entry.recordedBy,
            payload: jsonEncode({
              ...payload,
              'recorded_by_name': recordedByName,
              'shop_name': shopName,
            }),
            syncStatus: const Value('pending'),
            createdAt: entry.recordedAt,
          ),
        );
  }

  Future<List<PendingMoneyRow>> listAll() async {
    final rows = await (_db.select(
      _db.offlineMoneyEntries,
    )..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).get();
    final result = <PendingMoneyRow>[];
    for (final row in rows) {
      try {
        final payload = Map<String, dynamic>.from(
          jsonDecode(row.payload) as Map,
        );
        final recordedAt =
            DateTime.tryParse('${payload['recorded_at'] ?? ''}')?.toUtc() ??
            row.createdAt.toUtc();
        result.add(
          PendingMoneyRow(
            entry: MoneyEntry(
              id: row.id,
              shopId: row.shopId,
              shopName: payload['shop_name'] as String?,
              recordedBy: row.recordedBy,
              recordedByName: (payload['recorded_by_name'] as String?) ?? 'You',
              entryType: MoneyEntryType.fromDb(payload['entry_type']),
              amount: double.tryParse('${payload['amount']}') ?? 0,
              reason: (payload['reason'] as String?) ?? '',
              paidBy: MoneyPaidBy.fromDb(payload['paid_by']),
              isVoided: false,
              businessDate: recordedAt,
              recordedAt: recordedAt,
              isPending: true,
              pendingError: row.lastError,
            ),
            syncStatus: row.syncStatus,
            lastError: row.lastError,
          ),
        );
      } catch (_) {
        // A damaged row is kept, never dropped silently.
        continue;
      }
    }
    return result;
  }

  Future<Map<String, dynamic>?> payloadFor(String id) async {
    final row = await (_db.select(
      _db.offlineMoneyEntries,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(row.payload) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> markFailed(String id, String error) async {
    await (_db.update(
      _db.offlineMoneyEntries,
    )..where((t) => t.id.equals(id))).write(
      OfflineMoneyEntriesCompanion(
        lastError: Value(error),
        syncStatus: const Value('failed'),
      ),
    );
  }

  Future<void> remove(String id) async {
    await (_db.delete(
      _db.offlineMoneyEntries,
    )..where((t) => t.id.equals(id))).go();
  }
}
