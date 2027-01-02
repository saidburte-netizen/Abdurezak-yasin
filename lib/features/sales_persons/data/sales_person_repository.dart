import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../auth/domain/app_profile.dart';
import '../domain/sales_person_activity.dart';

final salesPersonRepositoryProvider = Provider<SalesPersonRepository>(
  (ref) => SalesPersonRepository(ref.watch(supabaseClientProvider)),
);

final salesPersonsProvider = FutureProvider.autoDispose<List<AppProfile>>(
  (ref) => ref.watch(salesPersonRepositoryProvider).list(),
);

final salesPersonProvider = FutureProvider.autoDispose
    .family<AppProfile, String>(
      (ref, id) => ref.watch(salesPersonRepositoryProvider).getById(id),
    );

final salesPersonActivityProvider = FutureProvider.autoDispose
    .family<SalesPersonActivity, String>((ref, id) {
      return ref.watch(salesPersonRepositoryProvider).activity(id);
    });

/// Admin control of sales person accounts. The account is created, changed,
/// disabled and reset through the same admin Edge Functions as a cashier,
/// with role "sales_person".
class SalesPersonRepository {
  SalesPersonRepository(this._client);

  final SupabaseClient _client;

  static const String _select =
      'id, email, full_name, role, shop_id, can_discount, can_reprint, '
      'can_fill_stock, is_active, shops!profiles_shop_id_fkey(name)';

  Future<List<AppProfile>> list() async {
    try {
      final rows = await _client
          .from('profiles')
          .select(_select)
          .eq('role', 'sales_person')
          .isFilter('deleted_at', null)
          .order('full_name');
      return rows.map(AppProfile.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<AppProfile> getById(String id) async {
    try {
      final row = await _client
          .from('profiles')
          .select(_select)
          .eq('id', id)
          .eq('role', 'sales_person')
          .maybeSingle();
      if (row == null) {
        throw const NotFoundFailure(
          message: 'This sales person was not found.',
        );
      }
      return AppProfile.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<AppProfile> create({
    required String fullName,
    required String email,
    required String password,
  }) async {
    final data = await _invoke('admin-create-cashier', {
      'role': 'sales_person',
      'full_name': fullName.trim(),
      'email': email.trim().toLowerCase(),
      'password': password,
    });
    final row = data['profile'] ?? data['cashier'];
    if (row is Map) return AppProfile.fromMap(Map<String, dynamic>.from(row));
    throw const ServerFailure();
  }

  Future<AppProfile> updateName(String id, String fullName) async {
    final data = await _invoke('admin-manage-cashier', {
      'user_id': id,
      'action': 'update_profile',
      'full_name': fullName.trim(),
    });
    final row = data['profile'] ?? data['cashier'];
    if (row is Map) return AppProfile.fromMap(Map<String, dynamic>.from(row));
    throw const ServerFailure();
  }

  Future<AppProfile> setActive(String id, bool active) async {
    final data = await _invoke('admin-manage-cashier', {
      'user_id': id,
      'action': 'set_active',
      'is_active': active,
    });
    final row = data['profile'] ?? data['cashier'];
    if (row is Map) return AppProfile.fromMap(Map<String, dynamic>.from(row));
    throw const ServerFailure();
  }

  Future<void> resetPassword(String id, String password) async {
    await _invoke('admin-manage-cashier', {
      'user_id': id,
      'action': 'reset_password',
      'password': password,
    });
  }

  Future<void> delete(String id, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_sales_person',
        params: {'p_id': id, 'p_reason': reason.trim()},
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<SalesPersonActivity> activity(String id) async {
    try {
      final response = await _client.rpc(
        'sales_person_activity',
        params: {'p_user_id': id},
      );
      return SalesPersonActivity.fromMap(
        Map<String, dynamic>.from(response as Map),
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<Map<String, dynamic>> _invoke(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await _client.functions.invoke(functionName, body: body);
      final data = response.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      return const {};
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }
}
