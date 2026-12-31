import 'dart:async';
import 'dart:io';

import 'package:alfiya/core/errors/app_failure.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide StorageException;
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

void main() {
  group('mapError', () {
    test('keeps an AppFailure as it is', () {
      const failure = NetworkFailure();
      expect(identical(mapError(failure), failure), isTrue);
    });

    test('maps socket and timeout errors to a network failure', () {
      expect(mapError(const SocketException('offline')).isNetwork, isTrue);
      expect(mapError(TimeoutException('slow')).isNetwork, isTrue);
    });

    test('maps wrong login to a clear message', () {
      final failure = mapError(
        const AuthException(
          'Invalid login credentials',
          code: 'invalid_credentials',
        ),
      );
      expect(failure.kind, FailureKind.auth);
      expect(failure.message, 'Email or password is wrong.');
    });

    test('maps a banned user to a disabled account message', () {
      final failure = mapError(
        const AuthException('User is banned', code: 'user_banned'),
      );
      expect(failure.kind, FailureKind.auth);
      expect(failure.message.toLowerCase(), contains('disabled'));
    });

    test('maps a missing session to a sign in again message', () {
      final failure = mapError(AuthSessionMissingException());
      expect(failure.kind, FailureKind.auth);
      expect(failure.message, contains('session'));
    });

    test('maps an expired access token to sign in again', () {
      final failure = mapError(
        const PostgrestException(message: 'JWT expired', code: 'PGRST302'),
      );
      expect(failure.kind, FailureKind.auth);
      expect(failure.message, 'Your session has expired. Sign in again.');
    });

    test('maps RLS permission errors to a permission failure', () {
      final failure = mapError(
        const PostgrestException(message: 'permission denied', code: '42501'),
      );
      expect(failure.kind, FailureKind.permission);
      expect(failure.message, 'You do not have permission to do this.');
    });

    test('maps unique conflicts to a clear message', () {
      final failure = mapError(
        const PostgrestException(message: 'duplicate key', code: '23505'),
      );
      expect(failure.kind, FailureKind.conflict);
      expect(failure.message, contains('already used by an active record'));
    });

    test('maps missing rows to not found', () {
      final failure = mapError(
        const PostgrestException(message: 'no rows', code: 'PGRST116'),
      );
      expect(failure.kind, FailureKind.notFound);
    });

    test('uses the Edge Function error message', () {
      final failure = mapError(
        const FunctionException(
          status: 409,
          details: {'error': 'An account with this email already exists.'},
        ),
      );
      expect(failure.kind, FailureKind.conflict);
      expect(failure.message, 'An account with this email already exists.');
    });

    test('maps a transport failure in an Edge Function to network', () {
      final failure = mapError(
        const FunctionsFetchException(details: 'offline'),
      );
      expect(failure.kind, FailureKind.network);
    });

    test('maps 403 from an Edge Function to permission', () {
      final failure = mapError(
        const FunctionException(
          status: 403,
          details: {'error': 'Only an admin.'},
        ),
      );
      expect(failure.kind, FailureKind.permission);
      expect(failure.message, 'Only an admin.');
    });

    test('maps storage errors', () {
      expect(
        mapError(const StorageException('denied', statusCode: '403')).kind,
        FailureKind.permission,
      );
      expect(
        mapError(const StorageException('missing', statusCode: '404')).kind,
        FailureKind.notFound,
      );
    });

    test('maps plain fetch exceptions to network', () {
      expect(mapError(Exception('Failed to fetch')).isNetwork, isTrue);
    });

    test('maps an ambiguous table link to a clear server message', () {
      final failure = mapError(
        const PostgrestException(message: 'ambiguous', code: 'PGRST201'),
      );
      expect(failure.kind, FailureKind.server);
      expect(failure.message, contains('database is not up to date'));
    });

    test('maps unknown errors to a safe message', () {
      final failure = mapError(StateError('secret internal detail'));
      expect(failure.kind, FailureKind.unknown);
      expect(failure.message, 'Something went wrong. Try again.');
    });
  });

  group('failureMessage', () {
    test('always returns the mapped message', () {
      expect(
        failureMessage(const PostgrestException(message: 'x', code: '42501')),
        'You do not have permission to do this.',
      );
    });
  });
}
