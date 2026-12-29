import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/formatting/formatters.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../domain/admin_report.dart';
import '../domain/dashboard_snapshot.dart';
import '../domain/day_report.dart';

final reportsRepositoryProvider = Provider<ReportsRepository>(
  (ref) => ReportsRepository(ref.watch(supabaseClientProvider)),
);

/// Day report query: one shop, one day, optional cashier (admin only).
class DayReportQuery {
  const DayReportQuery({
    required this.shopId,
    required this.date,
    this.cashierId,
  });

  final String shopId;
  final DateTime date;
  final String? cashierId;

  @override
  bool operator ==(Object other) =>
      other is DayReportQuery &&
      other.shopId == shopId &&
      other.cashierId == cashierId &&
      Formatters.isoDate(other.date) == Formatters.isoDate(date);

  @override
  int get hashCode => Object.hash(shopId, cashierId, Formatters.isoDate(date));
}

/// Admin report query: a date range and optional shop / cashier filters.
class AdminReportQuery {
  const AdminReportQuery({
    required this.from,
    required this.to,
    this.shopId,
    this.cashierId,
  });

  final DateTime from;
  final DateTime to;
  final String? shopId;
  final String? cashierId;

  @override
  bool operator ==(Object other) =>
      other is AdminReportQuery &&
      other.shopId == shopId &&
      other.cashierId == cashierId &&
      Formatters.isoDate(other.from) == Formatters.isoDate(from) &&
      Formatters.isoDate(other.to) == Formatters.isoDate(to);

  @override
  int get hashCode => Object.hash(
    shopId,
    cashierId,
    Formatters.isoDate(from),
    Formatters.isoDate(to),
  );
}

/// Cashier day report, keyed by shop, date and cashier.
final dayReportProvider = FutureProvider.autoDispose
    .family<DayReport, DayReportQuery>(
      (ref, query) => ref.watch(reportsRepositoryProvider).dayReport(query),
    );

/// Admin period report.
final adminReportProvider = FutureProvider.autoDispose
    .family<AdminReport, AdminReportQuery>(
      (ref, query) => ref.watch(reportsRepositoryProvider).adminReport(query),
    );

/// Admin dashboard snapshot. The key is the shop filter (null = all shops).
/// Kept alive so the home screen stays fast and does not reload on every
/// navigation.
final dashboardProvider = FutureProvider.family<DashboardSnapshot, String?>(
  (ref, shopId) =>
      ref.watch(reportsRepositoryProvider).dashboard(shopId: shopId),
);

class ReportsRepository {
  ReportsRepository(this._client);

  final SupabaseClient _client;

  Future<DayReport> dayReport(DayReportQuery query) async {
    try {
      final response = await _client.rpc(
        'day_report',
        params: {
          'p_shop_id': query.shopId,
          'p_date': Formatters.isoDate(query.date),
          'p_cashier_id': query.cashierId,
        },
      );
      return DayReport.fromMap(Map<String, dynamic>.from(response as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<DayReport> saveDayReport({
    required String shopId,
    required DateTime date,
    required String countedCash,
    String? note,
    String? cashierId,
  }) async {
    try {
      await _client.rpc(
        'save_day_report',
        params: {
          'p_shop_id': shopId,
          'p_date': Formatters.isoDate(date),
          'p_counted_cash': countedCash,
          'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(),
          'p_cashier_id': cashierId,
        },
      );
      return await dayReport(
        DayReportQuery(shopId: shopId, date: date, cashierId: cashierId),
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<AdminReport> adminReport(AdminReportQuery query) async {
    try {
      final response = await _client.rpc(
        'admin_report',
        params: {
          'p_from': Formatters.isoDate(query.from),
          'p_to': Formatters.isoDate(query.to),
          'p_shop_id': query.shopId,
          'p_cashier_id': query.cashierId,
        },
      );
      return AdminReport.fromMap(Map<String, dynamic>.from(response as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<DashboardSnapshot> dashboard({String? shopId}) async {
    try {
      final response = await _client
          .rpc('dashboard_snapshot', params: {'p_shop_id': shopId})
          .timeout(const Duration(seconds: 20));
      if (response == null) {
        throw const ServerFailure(message: 'The dashboard returned no data.');
      }
      return DashboardSnapshot.fromMap(
        Map<String, dynamic>.from(response as Map),
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
