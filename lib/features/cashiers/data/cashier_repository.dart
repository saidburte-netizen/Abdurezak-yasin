import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../auth/domain/app_profile.dart';

final cashierRepositoryProvider = Provider<CashierRepository>(
  (ref) => CashierRepository(ref.watch(supabaseClientProvider)),
);

final cashiersProvider = FutureProvider.autoDispose<List<AppProfile>>(
  (ref) => ref.watch(cashierRepositoryProvider).listCashiers(),
);

final cashierProvider = FutureProvider.autoDispose.family<AppProfile, String>((
  ref,
  id,
) {
  return ref.watch(cashierRepositoryProvider).getCashier(id);
});

class CreateCashierInput {
  const CreateCashierInput({
    required this.fullName,
    required this.email,
    required this.password,
    required this.shopId,
    required this.canDiscount,
    required this.canReprint,
    required this.canFillStock,
  });

  final String fullName;
  final String email;
  final String password;
  final String shopId;
  final bool canDiscount;
  final bool canReprint;
  final bool canFillStock;

  Map<String, dynamic> toJson() => {
    'full_name': fullName.trim(),
    'email': email.trim().toLowerCase(),
    'password': password,
    'shop_id': shopId,
    'can_discount': canDiscount,
    'can_reprint': canReprint,
    'can_fill_stock': canFillStock,
  };
}

class CashierRepository {
  CashierRepository(this._client);

  final SupabaseClient _client;

  static const String _select =
      'id, email, full_name, role, shop_id, can_discount, can_reprint, can_fill_stock, is_active, shops!profiles_shop_id_fkey(name)';

  Future<List<AppProfile>> listCashiers() async {
    try {
      final rows = await _client
          .from('profiles')
          .select(_select)
          .eq('role', 'cashier')
          .isFilter('deleted_at', null)
          .order('full_name');
      return rows.map(AppProfile.fromMap).toList();
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<AppProfile> getCashier(String id) async {
    try {
      final row = await _client
          .from('profiles')
          .select(_select)
          .eq('id', id)
          .eq('role', 'cashier')
          .maybeSingle();
      if (row == null) {
        throw const NotFoundFailure(message: 'This cashier was not found.');
      }
      return AppProfile.fromMap(row);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Creates the login account through the admin Edge Function.
  Future<AppProfile> createCashier(CreateCashierInput input) async {
    final data = await _invoke('admin-create-cashier', input.toJson());
    final cashier = data['cashier'];
    if (cashier is Map) {
      return AppProfile.fromMap(Map<String, dynamic>.from(cashier));
    }
    throw const ServerFailure();
  }

  Future<AppProfile> updateProfile(
    String userId, {
    String? fullName,
    String? shopId,
    bool? canDiscount,
    bool? canReprint,
    bool? canFillStock,
  }) async {
    final payload = <String, dynamic>{
      'id': userId,
      'full_name': ?fullName,
      'shop_id': ?shopId,
      'can_discount': ?canDiscount,
      'can_reprint': ?canReprint,
      'can_fill_stock': ?canFillStock,
    };
    try {
      final response = await _client.rpc(
        'admin_save_record',
        params: {'p_entity': 'cashier', 'p_payload': payload},
      );
      return AppProfile.fromMap(Map<String, dynamic>.from(response as Map));
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Soft delete of a cashier. The account is disabled and can no longer
  /// sign in. The admin cannot delete their own account (checked on server).
  Future<void> deleteCashier(String userId, String reason) async {
    try {
      await _client.rpc(
        'admin_delete_record',
        params: {
          'p_entity': 'cashier',
          'p_id': userId,
          'p_reason': reason.trim(),
        },
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  Future<AppProfile> setActive(String userId, bool active) async {
    final data = await _invoke('admin-manage-cashier', {
      'user_id': userId,
      'action': 'set_active',
      'is_active': active,
    });
    final cashier = data['cashier'];
    if (cashier is Map) {
      return AppProfile.fromMap(Map<String, dynamic>.from(cashier));
    }
    throw const ServerFailure();
  }

  Future<void> resetPassword(String userId, String password) async {
    await _invoke('admin-manage-cashier', {
      'user_id': userId,
      'action': 'reset_password',
      'password': password,
    });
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
