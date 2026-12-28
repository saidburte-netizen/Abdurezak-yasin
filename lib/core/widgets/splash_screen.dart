import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'state_views.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: AppColors.surfaceTint,
      body: LoadingView(label: 'Checking your account...'),
    );
  }
}
