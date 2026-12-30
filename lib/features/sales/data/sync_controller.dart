import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/outdoor_queue.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../money/data/money_repository.dart';
import '../../money/data/offline_money_store.dart';
import '../../outdoor/data/outdoor_repository.dart';
import '../../voids/data/void_repository.dart';
import '../domain/pending_sale.dart';
import 'offline_sales_store.dart';
import 'sale_catalog_repository.dart';
import 'sales_repository.dart';

/// Sync progress for the offline sale queue.
class SyncState {
  const SyncState({
    this.pendingCount = 0,
    this.conflictCount = 0,
    this.syncing = false,
    this.lastSyncedReceipt,
    this.lastError,
  });

  final int pendingCount;
  final int conflictCount;
  final bool syncing;

  /// Receipt number of the sale that synced last, for the status message.
  final String? lastSyncedReceipt;
  final String? lastError;

  bool get hasPending => pendingCount > 0;

  SyncState copyWith({
    int? pendingCount,
    int? conflictCount,
    bool? syncing,
    String? lastSyncedReceipt,
    bool clearLastSynced = false,
    String? lastError,
    bool clearError = false,
  }) => SyncState(
    pendingCount: pendingCount ?? this.pendingCount,
    conflictCount: conflictCount ?? this.conflictCount,
    syncing: syncing ?? this.syncing,
    lastSyncedReceipt: clearLastSynced
        ? null
        : (lastSyncedReceipt ?? this.lastSyncedReceipt),
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

final syncControllerProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);

/// Sends offline sales to Postgres in the background.
///
///  * It runs at start, when the network comes back, and every 20 seconds.
///  * A network error keeps the sale in the queue and retries later.
///  * When the server refuses a sale (for example not enough stock), the sale
///    is flagged for the admin in `sync_conflicts`. It is never dropped.
class SyncController extends Notifier<SyncState> {
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectionSub;
  bool _started = false;

  @override
  SyncState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _connectionSub?.cancel();
    });
    return const SyncState();
  }

  /// Starts the timer and network listener. Call once for a signed-in user.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(refresh());
    unawaited(syncNow());
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      final profile = ref.read(currentProfileProvider);
      if (profile != null && !ref.read(syncControllerProvider).syncing) {
        unawaited(syncNow());
      }
    });
    try {
      _connectionSub = Connectivity().onConnectivityChanged.listen((results) {
        final online = results.any((r) => r != ConnectivityResult.none);
        if (online && ref.read(currentProfileProvider) != null) {
          unawaited(syncNow());
        }
      });
    } catch (_) {
      // The timer still retries when connectivity events are unavailable.
    }
  }

  Future<void> refresh() async {
    final store = ref.read(offlineSalesStoreProvider);
    final rows = await store.listAll();
    final conflicts = rows.where((r) => r.hasConflict).length;
    state = state.copyWith(
      pendingCount: rows.length - conflicts,
      conflictCount: conflicts,
    );
  }

  /// Adds a sale to the queue and tries to sync right away.
  Future<void> enqueueAndSync(PendingSale sale) async {
    await ref.read(offlineSalesStoreProvider).enqueue(sale);
    await refresh();
    unawaited(syncNow());
  }

  Future<void> syncNow() async {
    if (state.syncing) return;
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return;

    final store = ref.read(offlineSalesStoreProvider);
    final sales = ref.read(salesRepositoryProvider);
    final voids = ref.read(voidRepositoryProvider);

    state = state.copyWith(syncing: true, clearError: true);
    var syncedAny = false;
    String? lastReceipt;
    String? firstError;

    try {
      final rows = await store.listAll();
      final waiting = rows
          .where((r) => !r.hasConflict && r.sale.cashierId == profile.id)
          .toList();

      for (final row in waiting) {
        final sale = row.sale;
        try {
          final result = await sales.createSale(sale.toRpcPayload());
          await store.remove(sale.saleId);
          syncedAny = true;
          lastReceipt = result.sale.receiptNumber;
        } catch (error) {
          final failure = mapError(error);
          if (failure.isNetwork) {
            firstError = failure.message;
            break;
          }
          if (_isRefusedSale(failure)) {
            // The server said no (stock, permission, validation). Keep the
            // sale for the admin; never drop it.
            try {
              await voids.reportConflict(
                saleId: sale.saleId,
                shopId: sale.shopId,
                payload: sale.toRpcPayload(),
                reason: failure.message,
              );
            } catch (_) {
              // The conflict is still kept on the device if reporting fails.
            }
            await store.markConflict(sale.saleId, sale, failure.message);
          } else {
            // Auth or server trouble: retry later.
            await store.markFailed(sale.saleId, failure.message);
            firstError = failure.message;
          }
        }
      }

      if (syncedAny) {
        ref.invalidate(saleCatalogProvider);
        ref.invalidate(ownSalesProvider);
        ref.invalidate(voidRequestsProvider);
        ref.invalidate(syncConflictsProvider);
      }

      // Offline money entries (expenses and extra income). The server is
      // idempotent by entry id, so a retry never duplicates.
      final moneyStore = ref.read(offlineMoneyStoreProvider);
      final moneyRepo = ref.read(moneyRepositoryProvider);
      final moneyRows = await moneyStore.listAll();
      var moneySynced = false;
      for (final row in moneyRows) {
        if (row.needsReview) continue;
        final payload = await moneyStore.payloadFor(row.entry.id);
        if (payload == null) continue;
        final screenshot = Map<String, dynamic>.from(payload)
          ..remove('recorded_by_name')
          ..remove('shop_name');
        try {
          await moneyRepo.recordEntry(screenshot);
          await moneyStore.remove(row.entry.id);
          moneySynced = true;
        } catch (error) {
          final failure = mapError(error);
          if (failure.isNetwork) {
            firstError ??= failure.message;
            break;
          }
          await moneyStore.markFailed(row.entry.id, failure.message);
          firstError ??= failure.message;
        }
      }
      if (moneySynced) {
        ref.invalidate(moneyEntriesProvider);
      }

      // Offline outdoor shop, delivery and payment entries. The server is
      // idempotent by record id, so a retry never duplicates.
      final outdoorStore = ref.read(offlineOutdoorStoreProvider);
      final outdoorRepo = ref.read(outdoorRepositoryProvider);
      final outdoorRows = await outdoorStore.listAll();
      var outdoorSynced = false;
      for (final row in outdoorRows) {
        if (row.needsReview) continue;
        try {
          await outdoorRepo.pushQueued(row.kind, row.payload);
          await outdoorStore.remove(row.id);
          outdoorSynced = true;
        } catch (error) {
          final failure = mapError(error);
          if (failure.isNetwork) {
            firstError ??= failure.message;
            break;
          }
          await outdoorStore.markFailed(row.id, failure.message);
          firstError ??= failure.message;
        }
      }
      if (outdoorSynced) {
        ref.invalidate(outdoorOverviewProvider);
        ref.invalidate(outdoorStatementProvider);
        ref.invalidate(outdoorReportProvider);
      }
    } finally {
      final rows = await store.listAll();
      final conflicts = rows.where((r) => r.hasConflict).length;
      state = SyncState(
        pendingCount: rows.length - conflicts,
        conflictCount: conflicts,
        syncing: false,
        lastSyncedReceipt: lastReceipt,
        lastError: firstError,
      );
    }
  }

  /// A refused sale is a business rule failure, not a network or server
  /// failure. It needs admin review.
  static bool _isRefusedSale(AppFailure failure) {
    return failure.kind == FailureKind.validation ||
        failure.kind == FailureKind.conflict ||
        failure.kind == FailureKind.permission ||
        failure.kind == FailureKind.notFound;
  }
}
