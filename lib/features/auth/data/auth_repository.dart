import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../domain/app_profile.dart';

class AuthRepository {
  AuthRepository(this._client);

  final SupabaseClient _client;

  bool get hasSession => _client.auth.currentSession != null;

  Future<void> signIn(String email, String password) async {
    try {
      await _client.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Changes the password of the signed-in account. The current password is
  /// checked first.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = _client.auth.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const AuthFailure('Sign in again.');
    }
    if (currentPassword == newPassword) {
      throw const ValidationFailure(
        'The new password must be different from the current password.',
      );
    }
    try {
      await _client.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: currentPassword,
      );
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.kind == FailureKind.auth &&
          failure.message == 'Email or password is wrong.') {
        throw AuthFailure('The current password is not correct.', cause: error);
      }
      throw failure;
    }
    try {
      await _client.auth.updateUser(UserAttributes(password: newPassword));
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.kind == FailureKind.auth) {
        throw AuthFailure(
          'Could not change the password. Try again.',
          cause: error,
        );
      }
      throw failure;
    }
  }

  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } catch (_) {
      // The local session is cleared even when the network call fails.
    }
  }

  Future<AppProfile?> fetchProfile(String userId) async {
    try {
      final data = await _client
          .from('profiles')
          .select('*, shops!profiles_shop_id_fkey(name)')
          .eq('id', userId)
          .maybeSingle();
      if (data == null) return null;
      return AppProfile.fromMap(data);
    } catch (error, stack) {
      throw mapError(error, stack);
    }
  }

  /// Live updates for one profile row. Used to block a disabled cashier
  /// without waiting for the session to expire.
  Stream<List<Map<String, dynamic>>> watchProfile(String userId) {
    return _client.from('profiles').stream(primaryKey: ['id']).eq('id', userId);
  }
}
