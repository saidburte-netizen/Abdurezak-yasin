import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../data/auth_repository.dart';
import '../domain/app_profile.dart';

/// App auth states. The Supabase SDK also has an `AuthState` type, so this
/// one carries an `App` prefix.
sealed class AppAuthState {
  const AppAuthState();
}

class AuthLoading extends AppAuthState {
  const AuthLoading();
}

class AuthSignedOut extends AppAuthState {
  const AuthSignedOut([this.message]);

  /// Optional message to show on the login screen (for example when the
  /// account was disabled while signed in).
  final String? message;
}

class AuthSignedIn extends AppAuthState {
  const AuthSignedIn(this.profile);

  final AppProfile profile;
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(supabaseClientProvider)),
);

final authControllerProvider = NotifierProvider<AuthController, AppAuthState>(
  AuthController.new,
);

/// The signed-in profile, or null when signed out or loading.
final currentProfileProvider = Provider<AppProfile?>((ref) {
  final state = ref.watch(authControllerProvider);
  return state is AuthSignedIn ? state.profile : null;
});

class AuthController extends Notifier<AppAuthState> {
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<List<Map<String, dynamic>>>? _profileSub;
  bool _loadingProfile = false;

  SupabaseClient get _client => ref.read(supabaseClientProvider);
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  AppAuthState build() {
    _authSub = _client.auth.onAuthStateChange.listen(_onAuthEvent);
    ref.onDispose(() {
      _authSub?.cancel();
      _profileSub?.cancel();
    });
    Future<void>.microtask(_restoreSession);
    return const AuthLoading();
  }

  void _onAuthEvent(AuthState event) {
    switch (event.event) {
      case AuthChangeEvent.signedOut:
        _profileSub?.cancel();
        _profileSub = null;
        if (state is! AuthSignedOut) state = const AuthSignedOut();
      case AuthChangeEvent.signedIn:
      case AuthChangeEvent.tokenRefreshed:
      case AuthChangeEvent.userUpdated:
        if (state is! AuthSignedIn && !_loadingProfile) {
          unawaited(_restoreSession());
        }
      default:
        break;
    }
  }

  Future<void> _restoreSession() async {
    if (_loadingProfile) return;
    if (_client.auth.currentSession == null) {
      _profileSub?.cancel();
      _profileSub = null;
      state = const AuthSignedOut();
      return;
    }
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      state = const AuthSignedOut();
      return;
    }
    try {
      await _loadProfile(userId);
    } catch (_) {
      // Keep the session. The login screen shows the network error on retry.
      state = const AuthSignedOut(
        'Could not reach the server. Check your internet and sign in again.',
      );
    }
  }

  Future<void> _loadProfile(String userId) async {
    if (_loadingProfile) return;
    _loadingProfile = true;
    try {
      final profile = await _repo.fetchProfile(userId);
      if (profile == null) {
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account has no profile. Contact your admin.',
        );
        return;
      }
      if (!profile.isActive) {
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account is disabled. Contact your admin.',
        );
        return;
      }
      state = AuthSignedIn(profile);
      _watchProfile(userId);
    } finally {
      _loadingProfile = false;
    }
  }

  void _watchProfile(String userId) {
    _profileSub?.cancel();
    _profileSub = _repo
        .watchProfile(userId)
        .listen(
          (rows) async {
            if (rows.isEmpty) return;
            final row = rows.first;
            final active = row['is_active'] as bool? ?? false;
            if (!active) {
              await _forceSignOut(
                'This account is disabled. Contact your admin.',
              );
              return;
            }
            final current = state;
            if (current is AuthSignedIn) {
              try {
                final fresh = await _repo.fetchProfile(userId);
                if (fresh != null && fresh.isActive && state is AuthSignedIn) {
                  state = AuthSignedIn(fresh);
                }
              } catch (_) {
                // Keep the current profile when a refresh fails.
              }
            }
          },
          onError: (_) {
            // Realtime is best effort. RLS still blocks a disabled user.
          },
        );
  }

  Future<void> _forceSignOut(String message) async {
    _profileSub?.cancel();
    _profileSub = null;
    await _repo.signOut();
    state = AuthSignedOut(message);
  }

  /// Signs in and loads the profile. Throws [AppFailure] on failure.
  Future<void> signIn(String email, String password) async {
    await _repo.signIn(email, password);
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      state = const AuthSignedOut('Sign in failed. Try again.');
      throw const AuthFailure('Sign in failed. Try again.');
    }
    try {
      final profile = await _repo.fetchProfile(userId);
      if (profile == null) {
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account has no profile. Contact your admin.',
        );
        throw const AuthFailure(
          'This account has no profile. Contact your admin.',
        );
      }
      if (!profile.isActive) {
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account is disabled. Contact your admin.',
        );
        throw const AuthFailure(
          'This account is disabled. Contact your admin.',
        );
      }
      state = AuthSignedIn(profile);
      _watchProfile(userId);
      // Best-effort: record this login in the audit log.
      unawaited(
        _client.rpc('log_login').catchError((_) {}),
      );
    } on AppFailure {
      rethrow;
    } catch (error, stack) {
      // Signed in, but the profile call failed (for example offline).
      final failure = mapError(error, stack);
      await _repo.signOut();
      state = const AuthSignedOut();
      throw failure;
    }
  }

  Future<void> signOut() async {
    _profileSub?.cancel();
    _profileSub = null;
    await _repo.signOut();
    state = const AuthSignedOut();
  }
}
