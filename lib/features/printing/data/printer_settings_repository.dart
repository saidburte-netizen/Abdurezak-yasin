import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/local/app_database.dart';
import '../domain/printer_settings.dart';

final printerSettingsRepositoryProvider = Provider<PrinterSettingsRepository>(
  (ref) => PrinterSettingsRepository(ref.watch(appDatabaseProvider)),
);

final printerSettingsProvider =
    AsyncNotifierProvider<PrinterSettingsController, PrinterSettings>(
      PrinterSettingsController.new,
    );

class PrinterSettingsRepository {
  PrinterSettingsRepository(this._db);

  final AppDatabase _db;

  static const String key = 'printer_settings';

  Future<PrinterSettings> load() async {
    final raw = await _db.readSetting(key);
    if (raw == null || raw.isEmpty) return PrinterSettings.defaults;
    try {
      return PrinterSettings.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return PrinterSettings.defaults;
    }
  }

  Future<void> save(PrinterSettings settings) async {
    await _db.writeSetting(key, jsonEncode(settings.toJson()));
  }
}

class PrinterSettingsController extends AsyncNotifier<PrinterSettings> {
  @override
  Future<PrinterSettings> build() {
    return ref.watch(printerSettingsRepositoryProvider).load();
  }

  Future<void> save(PrinterSettings settings) async {
    await ref.read(printerSettingsRepositoryProvider).save(settings);
    state = AsyncData(settings);
  }
}
