import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/config/app_config.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/setup_required_screen.dart';

class AlfiyaApp extends ConsumerWidget {
  const AlfiyaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = buildAppTheme();

    if (!AppConfig.isConfigured) {
      return MaterialApp(
        title: 'Alfiya',
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: const SetupRequiredScreen(),
      );
    }

    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Alfiya',
      debugShowCheckedModeBanner: false,
      theme: theme,
      routerConfig: router,
    );
  }
}
