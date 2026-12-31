import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/state_views.dart';
import 'auth_controller.dart';

/// Shown when a saved session exists but the profile could not be loaded.
/// The user can try again or sign out.
class ConnectionErrorScreen extends ConsumerWidget {
  const ConnectionErrorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final failure = auth is AuthUnavailable
        ? auth.failure
        : const NetworkFailure();
    final controller = ref.read(authControllerProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.surfaceTint,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ErrorView(
                failure: failure,
                onRetry: () => controller.retry(),
              ),
            ),
            TextButton(
              key: const Key('connection_sign_out'),
              onPressed: () => controller.signOut(),
              child: const Text('Sign out'),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
