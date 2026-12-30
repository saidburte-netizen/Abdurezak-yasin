import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'app_database.g.dart';

/// Local cache of shops, used for offline screens.
class CachedShops extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get address => text().nullable()();
  TextColumn get phone => text().nullable()();
  BoolColumn get isActive => boolean()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Local cache of categories.
class CachedCategories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer()();
  BoolColumn get isActive => boolean()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Local cache of products. Price and low stock level are exact decimal text.
class CachedProducts extends Table {
  TextColumn get id => text()();
  TextColumn get categoryId => text()();
  TextColumn get categoryName => text().nullable()();
  TextColumn get name => text()();
  TextColumn get price => text()();
  TextColumn get unit => text()();
  TextColumn get imageUrl => text().nullable()();
  TextColumn get lowStockLevel => text()();
  BoolColumn get isActive => boolean()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Local cache of stock per shop and product. Quantity is exact decimal text.
class CachedStock extends Table {
  TextColumn get shopId => text()();
  TextColumn get productId => text()();
  TextColumn get quantity => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {shopId, productId};
}

/// Sales made while offline. Each one waits here as `pending`
/// until the sync worker sends it to Postgres.
class OfflineSales extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get cashierId => text()();
  TextColumn get payload => text()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Money entries (expenses and extra income) made while offline. Each one
/// waits here as `pending` until the sync worker sends it to Postgres.
class OfflineMoneyEntries extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get recordedBy => text()();
  TextColumn get payload => text()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Outdoor shop, delivery and payment entries made while offline. Each one
/// waits here as `pending` until the sync worker sends it to Postgres.
class OfflineOutdoorEntries extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get shopId => text()();
  TextColumn get payload => text()();
  TextColumn get syncStatus => text().withDefault(const Constant('pending'))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Small key/value store for local device settings: printer setup, cached
/// receipt settings and cached recent receipts.
class LocalSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    CachedShops,
    CachedCategories,
    CachedProducts,
    CachedStock,
    OfflineSales,
    OfflineMoneyEntries,
    OfflineOutdoorEntries,
    LocalSettings,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  static QueryExecutor _open() {
    return driftDatabase(
      name: 'alfiya_cache',
      native: const DriftNativeOptions(shareAcrossIsolates: true),
    );
  }

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(localSettings);
      }
      if (from < 3) {
        await m.createTable(offlineMoneyEntries);
      }
      if (from < 4) {
        await m.createTable(offlineOutdoorEntries);
      }
    },
  );

  Future<String?> readSetting(String key) async {
    final row = await (select(
      localSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> writeSetting(String key, String value) async {
    await into(localSettings).insertOnConflictUpdate(
      LocalSettingsCompanion.insert(key: key, value: value),
    );
  }

  Future<void> deleteSetting(String key) async {
    await (delete(localSettings)..where((t) => t.key.equals(key))).go();
  }

  Future<void> clearCachedCatalog() async {
    await transaction(() async {
      await delete(cachedStock).go();
      await delete(cachedProducts).go();
      await delete(cachedCategories).go();
      await delete(cachedShops).go();
    });
  }
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});
