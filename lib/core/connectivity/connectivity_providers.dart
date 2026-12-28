import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True when the device reports at least one network connection.
/// A connected network does not always mean the server is reachable, so
/// callers still handle network errors from real requests.
final isOnlineProvider = StreamProvider<bool>((ref) async* {
  final connectivity = Connectivity();
  try {
    final current = await connectivity.checkConnectivity();
    yield _online(current);
  } catch (_) {
    yield true;
  }
  await for (final results in connectivity.onConnectivityChanged) {
    yield _online(results);
  }
});

bool _online(List<ConnectivityResult> results) =>
    results.any((r) => r != ConnectivityResult.none);
