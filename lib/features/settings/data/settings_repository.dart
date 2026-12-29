import 'dart:convert';
import 'dart:typed_data';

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

  /// Saves the shop settings row. Only an admin can update it (RLS).
  Future<ShopSettings> update(ShopSettings settings) async {
    try {
      final row = await _client
          .from('settings')
          .update({
            'brand_name': settings.brandName.trim().isEmpty
                ? 'Alfiya'
                : settings.brandName.trim(),
            'logo_url': settings.logoUrl,
            'address': settings.address,
            'phone': settings.phone,
            'tin': settings.tin,
            'receipt_footer': settings.receiptFooter,
            'tax_enabled': settings.taxEnabled,
            'tax_rate': settings.taxRate,
            'updated_by': _client.auth.currentUser?.id,
          })
          .eq('id', 1)
          .select(
            'brand_name, logo_url, address, phone, tin, receipt_footer, '
            'currency, tax_enabled, tax_rate',
          )
          .single();
      final saved = ShopSettings.fromMap(row);
      await _db.writeSetting(cacheKey, jsonEncode(saved.toJson()));
      return saved;
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Uploads the brand logo to the public `branding` bucket.
  Future<String> uploadLogo({
    required Uint8List bytes,
    required String extension,
  }) async {
    try {
      final ext = extension.toLowerCase().replaceAll('.', '');
      final safeExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
      final path = 'logo.$safeExt';
      await _client.storage
          .from('branding')
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      return _client.storage.from('branding').getPublicUrl(path);
    } catch (error, stack) {
      throw mapError(error, stack);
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
