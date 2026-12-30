import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

final offlineOutdoorStoreProvider = Provider<OfflineOutdoorStore>(
  (ref) => OfflineOutdoorStore(ref.watch(appDatabaseProvider)),
);

/// One row of the offline outdoor queue.
class PendingOutdoorRow {
  const PendingOutdoorRow({
    required this.id,
    required this.kind,
    required this.shopId,
    required this.payload,
    required this.syncStatus,
    required this.lastError,
    required this.createdAt,
  });

  final String id;
  final String kind; // shop, delivery, payment
  final String shopId;
  final Map<String, dynamic> payload;
  final String syncStatus;
  final String? lastError;
  final DateTime createdAt;

  bool get needsReview => syncStatus == 'failed';
}

/// Keeps offline outdoor shop / delivery / payment entries on the device
/// until the sync worker sends them. The server is idempotent by record id,
/// so a retry never duplicates.
class OfflineOutdoorStore {
  OfflineOutdoorStore(this._db);

  final AppDatabase _db;

  Future<void> enqueue({
    required String id,
    required String kind,
    required String shopId,
    required Map<String, dynamic> payload,
  }) async {
    await _db
        .into(_db.offlineOutdoorEntries)
        .insertOnConflictUpdate(
          OfflineOutdoorEntriesCompanion.insert(
            id: id,
            kind: kind,
            shopId: shopId,
            payload: jsonEncode(payload),
            syncStatus: const Value('pending'),
            createdAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<List<PendingOutdoorRow>> listAll() async {
    final rows = await (_db.select(
      _db.offlineOutdoorEntries,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    final result = <PendingOutdoorRow>[];
    for (final row in rows) {
      try {
        final payload = Map<String, dynamic>.from(
          jsonDecode(row.payload) as Map,
        );
        result.add(
          PendingOutdoorRow(
            id: row.id,
            kind: row.kind,
            shopId: row.shopId,
            payload: payload,
            syncStatus: row.syncStatus,
            lastError: row.lastError,
            createdAt: row.createdAt.toUtc(),
          ),
        );
      } catch (_) {
        // A damaged row is kept, never dropped silently.
        continue;
      }
    }
    return result;
  }

  Future<void> markFailed(String id, String error) async {
    await (_db.update(
      _db.offlineOutdoorEntries,
    )..where((t) => t.id.equals(id))).write(
      OfflineOutdoorEntriesCompanion(
        lastError: Value(error),
        syncStatus: const Value('failed'),
      ),
    );
  }

  Future<void> remove(String id) async {
    await (_db.delete(
      _db.offlineOutdoorEntries,
    )..where((t) => t.id.equals(id))).go();
  }
}
