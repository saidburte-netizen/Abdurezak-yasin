import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Shows a short message at the bottom of the screen.
void showAppSnackBar(
  BuildContext context,
  String message, {
  bool error = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.danger : AppColors.success,
        duration: Duration(seconds: error ? 5 : 3),
      ),
    );
}
