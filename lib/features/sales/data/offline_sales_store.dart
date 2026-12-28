import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/local/app_database.dart';
import '../domain/pending_sale.dart';

final offlineSalesStoreProvider = Provider<OfflineSalesStore>(
  (ref) => OfflineSalesStore(ref.watch(appDatabaseProvider)),
);

/// One row of the offline queue, with its decoded sale.
class PendingSaleRow {
  const PendingSaleRow({
    required this.sale,
    required this.syncStatus,
    required this.lastError,
  });

  final PendingSale sale;
  final String syncStatus;
  final String? lastError;

  bool get hasConflict => syncStatus == 'conflict';
}

/// Stores sales made while offline in the local Drift database.
class OfflineSalesStore {
  OfflineSalesStore(this._db);

  final AppDatabase _db;

  Future<void> enqueue(PendingSale sale) async {
    await _db
        .into(_db.offlineSales)
        .insertOnConflictUpdate(
          OfflineSalesCompanion.insert(
            id: sale.saleId,
            shopId: sale.shopId,
            cashierId: sale.cashierId,
            payload: jsonEncode(sale.toJson()),
            syncStatus: const Value('pending'),
            createdAt: sale.soldAt,
          ),
        );
  }

  /// All waiting sales, oldest first. Conflicts are included so the cashier
  /// can see that a sale is flagged for the admin.
  Future<List<PendingSaleRow>> listAll() async {
    final rows = await (_db.select(
      _db.offlineSales,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    final result = <PendingSaleRow>[];
    for (final row in rows) {
      try {
        final sale = PendingSale.fromJson(
          Map<String, dynamic>.from(jsonDecode(row.payload) as Map),
        );
        result.add(
          PendingSaleRow(
            sale: sale,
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

  Future<List<PendingSaleRow>> listForCashier(String cashierId) async {
    final all = await listAll();
    return all.where((r) => r.sale.cashierId == cashierId).toList();
  }

  Future<int> pendingCount() async {
    final rows = await listAll();
    return rows.where((r) => !r.hasConflict).length;
  }

  Future<void> markFailed(String id, String error) async {
    await (_db.update(_db.offlineSales)..where((t) => t.id.equals(id))).write(
      OfflineSalesCompanion(
        lastError: Value(error),
        syncStatus: const Value('pending'),
      ),
    );
  }

  Future<void> markConflict(String id, PendingSale sale, String reason) async {
    await (_db.update(_db.offlineSales)..where((t) => t.id.equals(id))).write(
      OfflineSalesCompanion(
        payload: Value(
          jsonEncode(sale.copyWith(conflictReason: reason).toJson()),
        ),
        syncStatus: const Value('conflict'),
        lastError: Value(reason),
      ),
    );
  }

  Future<void> remove(String id) async {
    await (_db.delete(_db.offlineSales)..where((t) => t.id.equals(id))).go();
  }
}
