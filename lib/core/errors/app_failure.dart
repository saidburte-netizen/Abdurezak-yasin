import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart' hide StorageException;
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;
import 'package:flutter/services.dart' show PlatformException;

/// The kind of problem, used to choose the screen state.
enum FailureKind {
  network,
  auth,
  permission,
  validation,
  notFound,
  conflict,
  server,
  unknown,
}

/// One failure type for the whole app. The message is simple English
/// and safe to show to the user.
class AppFailure implements Exception {
  const AppFailure(this.kind, this.message, {this.cause});

  final FailureKind kind;
  final String message;
  final Object? cause;

  bool get isNetwork => kind == FailureKind.network;

  @override
  String toString() => 'AppFailure($kind): $message';
}

class NetworkFailure extends AppFailure {
  const NetworkFailure({super.cause, String? message})
    : super(
        FailureKind.network,
        message ?? 'No internet connection. Check your network and try again.',
      );
}

class AuthFailure extends AppFailure {
  const AuthFailure(String message, {super.cause})
    : super(FailureKind.auth, message);
}

class ValidationFailure extends AppFailure {
  const ValidationFailure(String message, {super.cause})
    : super(FailureKind.validation, message);
}

class PermissionFailure extends AppFailure {
  const PermissionFailure({super.cause, String? message})
    : super(
        FailureKind.permission,
        message ?? 'You do not have permission to do this.',
      );
}

class NotFoundFailure extends AppFailure {
  const NotFoundFailure({super.cause, String? message})
    : super(FailureKind.notFound, message ?? 'This item was not found.');
}

class ConflictFailure extends AppFailure {
  const ConflictFailure(String message, {super.cause})
    : super(FailureKind.conflict, message);
}

class ServerFailure extends AppFailure {
  const ServerFailure({super.cause, String? message})
    : super(
        FailureKind.server,
        message ?? 'The server had a problem. Try again in a moment.',
      );
}

/// Turns any error into an [AppFailure] with a clear message.
AppFailure mapError(Object error, [StackTrace? stackTrace]) {
  if (error is AppFailure) return error;

  if (error is SocketException ||
      error is TimeoutException ||
      error is HttpException) {
    return NetworkFailure(cause: error);
  }

  if (error is AuthException) {
    final code = error.code ?? '';
    final message = error.message.toLowerCase();
    if (code == 'invalid_credentials' ||
        message.contains('invalid login credentials')) {
      return AuthFailure('Email or password is wrong.', cause: error);
    }
    if (code == 'user_banned' || message.contains('banned')) {
      return AuthFailure(
        'This account is disabled. Contact your admin.',
        cause: error,
      );
    }
    if (code == 'email_not_confirmed' || message.contains('not confirmed')) {
      return AuthFailure(
        'This email is not confirmed yet. Contact your admin.',
        cause: error,
      );
    }
    if (message.contains('rate limit') || message.contains('too many')) {
      return AuthFailure(
        'Too many tries. Wait a minute and try again.',
        cause: error,
      );
    }
    if (error is AuthRetryableFetchException) {
      return NetworkFailure(cause: error);
    }
    if (error is AuthSessionMissingException) {
      return const AuthFailure('Your session has ended. Sign in again.');
    }
    return AuthFailure(
      'Sign in failed. Check your details and try again.',
      cause: error,
    );
  }

  if (error is PostgrestException) {
    final code = error.code ?? '';
    final message = error.message.toLowerCase();
    switch (code) {
      case '42501':
        return PermissionFailure(cause: error);
      case 'PGRST116':
        return NotFoundFailure(cause: error);
      case '23505':
        return ConflictFailure(
          'This name is already used by an active record. Use a different '
          'name or restore the old one first.',
          cause: error,
        );
      case '23503':
        return ValidationFailure(
          'This item is used in other records and cannot be changed that way.',
          cause: error,
        );
      case '23514':
      case '23502':
      case '22P02':
      case '22003':
        return ValidationFailure(
          'Some values are not valid. Check the form and try again.',
          cause: error,
        );
      case 'PGRST301':
      case 'PGRST302':
      case 'PGRST303':
        return const AuthFailure('Your session has expired. Sign in again.');
      case 'P0001':
        // Messages raised by our own database functions are written for users.
        return ValidationFailure(
          error.message.trim().isEmpty
              ? 'This action could not be done. Try again.'
              : error.message.trim(),
          cause: error,
        );
      case 'PGRST200':
      case 'PGRST201':
      case 'PGRST202':
        return ServerFailure(
          message:
              'The database is not up to date. Run the new SQL migrations '
              'in Supabase, then try again.',
          cause: error,
        );
    }
    if (message.contains('failed to fetch') ||
        message.contains('socket') ||
        message.contains('network')) {
      return NetworkFailure(cause: error);
    }
    return ServerFailure(cause: error);
  }

  if (error is FunctionException) {
    final status = error.status;
    if (status == 0) return NetworkFailure(cause: error);
    final detail = _functionErrorText(error.details);
    if (status == 401) {
      return AuthFailure(
        detail ?? 'Your session has expired. Sign in again.',
        cause: error,
      );
    }
    if (status == 403) {
      return PermissionFailure(cause: error, message: detail);
    }
    if (status == 404) {
      return NotFoundFailure(cause: error, message: detail);
    }
    if (status == 409) {
      return ConflictFailure(
        detail ?? 'This name is already used by an active record.',
        cause: error,
      );
    }
    if (status == 400 || status == 422) {
      return ValidationFailure(
        detail ?? 'Some values are not valid.',
        cause: error,
      );
    }
    return ServerFailure(cause: error, message: detail);
  }

  if (error is StorageException) {
    final status = error.statusCode;
    if (status == '401' || status == '403' || status == '403') {
      return const PermissionFailure(message: 'You cannot change this file.');
    }
    if (status == '404') {
      return const NotFoundFailure(message: 'This file was not found.');
    }
    if (status == '413') {
      return const ValidationFailure(
        'This image is too large. Use an image under 5 MB.',
      );
    }
    return const ServerFailure(
      message: 'Could not upload the file. Try again.',
    );
  }

  if (error is PlatformException) {
    return ServerFailure(cause: error);
  }

  // The Supabase client throws a plain Exception with "Failed to fetch" when
  // the device has no network.
  final text = error.toString().toLowerCase();
  if (text.contains('failed to fetch') ||
      text.contains('clientexception') ||
      text.contains('socketexception') ||
      text.contains('connection')) {
    return NetworkFailure(cause: error);
  }

  return AppFailure(
    FailureKind.unknown,
    'Something went wrong. Try again.',
    cause: error,
  );
}

String? _functionErrorText(Object? details) {
  if (details is Map) {
    final error = details['error'];
    if (error is String && error.trim().isNotEmpty) return error;
    final message = details['message'];
    if (message is String && message.trim().isNotEmpty) return message;
  }
  if (details is String && details.trim().isNotEmpty) {
    // Edge Functions may return plain text on gateway errors.
    if (details.length <= 200 && !details.contains('<')) return details;
  }
  return null;
}

/// A message for any error, always safe to show.
String failureMessage(Object error) => mapError(error).message;
