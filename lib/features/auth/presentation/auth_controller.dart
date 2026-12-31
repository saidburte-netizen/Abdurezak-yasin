import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/local/app_database.dart';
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
  const AuthSignedIn(this.profile, {this.fromCache = false});

  final AppProfile profile;

  /// True when the profile came from the saved copy because the server
  /// could not be reached. The app checks the profile again later.
  final bool fromCache;
}

/// A saved session exists, but the profile could not be loaded now.
/// The session is kept. The user can retry or sign out.
class AuthUnavailable extends AppAuthState {
  const AuthUnavailable(this.failure);

  final AppFailure failure;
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
  static const _cacheKey = 'auth_profile_cache';

  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<List<Map<String, dynamic>>>? _profileSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _loadingProfile = false;

  SupabaseClient get _client => ref.read(supabaseClientProvider);
  AuthRepository get _repo => ref.read(authRepositoryProvider);
  AppDatabase get _db => ref.read(appDatabaseProvider);

  @override
  AppAuthState build() {
    _authSub = _client.auth.onAuthStateChange.listen(_onAuthEvent);
    _watchConnectivity();
    ref.onDispose(() {
      _authSub?.cancel();
      _profileSub?.cancel();
      _connectivitySub?.cancel();
    });
    Future<void>.microtask(_restoreSession);
    return const AuthLoading();
  }

  void _watchConnectivity() {
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen(
        (results) {
          final online = results.any((r) => r != ConnectivityResult.none);
          if (online) _retryWhenNeeded();
        },
        onError: (_) {
          // Connectivity is best effort.
        },
      );
    } catch (_) {
      // No connectivity plugin in this environment (for example a test).
    }
  }

  void _retryWhenNeeded() {
    final current = state;
    if (current is AuthUnavailable) {
      unawaited(retry());
    } else if (current is AuthSignedIn && current.fromCache) {
      unawaited(_refreshFromServer(current.profile.id));
    }
  }

  // ---------------------------------------------------------------------------
  // Saved profile cache
  // ---------------------------------------------------------------------------
  Future<void> _saveProfile(AppProfile profile) async {
    try {
      await _db.writeSetting(_cacheKey, jsonEncode(profile.toMap()));
    } catch (_) {
      // A cache write failure must never block sign in.
    }
  }

  Future<AppProfile?> _readProfile(String userId) async {
    try {
      final raw = await _db.readSetting(_cacheKey);
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final profile = AppProfile.fromMap(decoded);
      if (profile.id != userId || !profile.isActive) return null;
      return profile;
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearProfileCache() async {
    try {
      await _db.deleteSetting(_cacheKey);
    } catch (_) {
      // Ignore cache errors on sign out.
    }
  }

  // ---------------------------------------------------------------------------
  // Session restore
  // ---------------------------------------------------------------------------
  void _onAuthEvent(AuthState event) {
    switch (event.event) {
      case AuthChangeEvent.signedOut:
        _profileSub?.cancel();
        _profileSub = null;
        unawaited(_clearProfileCache());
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
      if (state is! AuthSignedOut) state = const AuthSignedOut();
      return;
    }
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      state = const AuthSignedOut('Your session has ended. Sign in again.');
      return;
    }
    try {
      await _loadProfile(userId);
    } catch (error, stack) {
      await _handleProfileError(error, stack, userId);
    }
  }

  /// Shows the real problem. A network problem uses the saved profile if
  /// there is one, so the app can still open offline.
  Future<void> _handleProfileError(
    Object error,
    StackTrace stack,
    String userId,
  ) async {
    final failure = mapError(error, stack);
    if (failure.isNetwork) {
      final cached = await _readProfile(userId);
      if (cached != null) {
        state = AuthSignedIn(cached, fromCache: true);
        _watchProfile(userId);
        return;
      }
      state = AuthUnavailable(failure);
      return;
    }
    if (failure.kind == FailureKind.auth) {
      await _forceSignOut(failure.message);
      return;
    }
    // Server or permission problem: keep the session so the user can retry.
    state = AuthUnavailable(failure);
  }

  Future<void> _loadProfile(String userId) async {
    if (_loadingProfile) return;
    _loadingProfile = true;
    try {
      final profile = await _repo.fetchProfile(userId);
      if (profile == null) {
        await _clearProfileCache();
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account has no profile. Contact your admin.',
        );
        return;
      }
      if (!profile.isActive) {
        await _clearProfileCache();
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account is disabled. Contact your admin.',
        );
        return;
      }
      await _saveProfile(profile);
      state = AuthSignedIn(profile);
      _watchProfile(userId);
    } finally {
      _loadingProfile = false;
    }
  }

  Future<void> _refreshFromServer(String userId) async {
    if (_loadingProfile) return;
    try {
      await _loadProfile(userId);
    } catch (error, stack) {
      final failure = mapError(error, stack);
      if (failure.kind == FailureKind.auth) {
        await _forceSignOut(failure.message);
      }
      // Network or server errors: stay signed in with the saved profile.
    }
  }

  /// Retries loading the profile after a network or server error.
  Future<void> retry() async {
    if (_loadingProfile) return;
    final current = state;
    if (current is AuthSignedIn && current.fromCache) {
      await _refreshFromServer(current.profile.id);
      return;
    }
    if (_client.auth.currentSession == null) {
      await _clearProfileCache();
      state = const AuthSignedOut('Your session has ended. Sign in again.');
      return;
    }
    state = const AuthLoading();
    await _restoreSession();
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
                  await _saveProfile(fresh);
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
    await _clearProfileCache();
    await _repo.signOut();
    state = AuthSignedOut(message);
  }

  /// Signs in and loads the profile. Throws [AppFailure] on failure.
  Future<void> signIn(String email, String password) async {
    if (state is AuthSignedOut) state = const AuthSignedOut();
    await _repo.signIn(email, password);
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      state = const AuthSignedOut('Sign in failed. Try again.');
      throw const AuthFailure('Sign in failed. Try again.');
    }
    try {
      final profile = await _repo.fetchProfile(userId);
      if (profile == null) {
        await _clearProfileCache();
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account has no profile. Contact your admin.',
        );
        throw const AuthFailure(
          'This account has no profile. Contact your admin.',
        );
      }
      if (!profile.isActive) {
        await _clearProfileCache();
        await _repo.signOut();
        state = const AuthSignedOut(
          'This account is disabled. Contact your admin.',
        );
        throw const AuthFailure(
          'This account is disabled. Contact your admin.',
        );
      }
      await _saveProfile(profile);
      state = AuthSignedIn(profile);
      _watchProfile(userId);
      // Best-effort: record this login in the audit log.
      unawaited(_client.rpc('log_login').catchError((_) {}));
    } on AppFailure {
      rethrow;
    } catch (error, stack) {
      // The password was right, but the profile call failed.
      final failure = mapError(error, stack);
      if (failure.isNetwork) {
        final cached = await _readProfile(userId);
        if (cached != null) {
          state = AuthSignedIn(cached, fromCache: true);
          _watchProfile(userId);
          return;
        }
        // Keep the session so the user can retry without the password.
        state = AuthUnavailable(failure);
        throw failure;
      }
      await _repo.signOut();
      state = const AuthSignedOut();
      throw failure;
    }
  }

  Future<void> signOut() async {
    _profileSub?.cancel();
    _profileSub = null;
    await _clearProfileCache();
    await _repo.signOut();
    state = const AuthSignedOut();
  }
}
