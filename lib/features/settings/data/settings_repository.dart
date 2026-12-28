import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/shop_settings.dart';

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(appDatabaseProvider),
  ),
);

final shopSettingsProvider = FutureProvider<ShopSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).fetch(),
);

class SettingsRepository {
  SettingsRepository(this._client, this._db);

  final SupabaseClient _client;
  final AppDatabase _db;

  static const String cacheKey = 'shop_settings';

  /// Reads the settings row. When offline, the last saved copy is used.
  Future<ShopSettings> fetch() async {
    try {
      final row = await _client
          .from('settings')
          .select(
            'brand_name, logo_url, address, phone, tin, receipt_footer, '
            'currency, tax_enabled, tax_rate',
          )
          .eq('id', 1)
          .single();
      final settings = ShopSettings.fromMap(row);
      await _db.writeSetting(cacheKey, jsonEncode(settings.toJson()));
      return settings;
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await readCached();
        if (cached != null) return cached;
        return ShopSettings.defaults;
      }
      throw failure;
    }
  }

  Future<ShopSettings?> readCached() async {
    final raw = await _db.readSetting(cacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return ShopSettings.fromMap(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return null;
    }
  }
}
