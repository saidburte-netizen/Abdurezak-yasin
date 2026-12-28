import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/admin_home/presentation/admin_home_screen.dart';
import '../../features/auth/presentation/auth_controller.dart';
import '../../features/auth/presentation/cashier_home_screen.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/cashiers/presentation/cashier_detail_screen.dart';
import '../../features/cashiers/presentation/cashier_form_screen.dart';
import '../../features/cashiers/presentation/cashiers_screen.dart';
import '../../features/categories/presentation/categories_screen.dart';
import '../../features/products/presentation/product_form_screen.dart';
import '../../features/products/presentation/products_screen.dart';
import '../../features/shops/presentation/shops_screen.dart';
import '../widgets/splash_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<AppAuthState>(ref.read(authControllerProvider));
  ref.listen<AppAuthState>(
    authControllerProvider,
    (_, next) => refresh.value = next,
  );
  ref.onDispose(refresh.dispose);

  String? redirect(BuildContext context, GoRouterState state) {
    final auth = refresh.value;
    final location = state.matchedLocation;

    if (auth is AuthLoading) {
      return location == '/splash' ? null : '/splash';
    }
    if (auth is AuthSignedOut) {
      return location == '/login' ? null : '/login';
    }
    if (auth is AuthSignedIn) {
      final isAdmin = auth.profile.isAdmin;
      final onStart =
          location == '/' || location == '/login' || location == '/splash';
      if (onStart) return isAdmin ? '/admin' : '/cashier';
      if (location.startsWith('/admin') && !isAdmin) return '/cashier';
      if (location.startsWith('/cashier') && isAdmin) return '/admin';
    }
    return null;
  }

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: redirect,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/cashier', builder: (_, _) => const CashierHomeScreen()),

      // Admin
      GoRoute(path: '/admin', builder: (_, _) => const AdminHomeScreen()),
      GoRoute(path: '/admin/shops', builder: (_, _) => const ShopsScreen()),
      GoRoute(
        path: '/admin/categories',
        builder: (_, _) => const CategoriesScreen(),
      ),
      GoRoute(
        path: '/admin/products',
        builder: (_, _) => const ProductsScreen(),
      ),
      GoRoute(
        path: '/admin/products/new',
        builder: (_, _) => const ProductFormScreen(),
      ),
      GoRoute(
        path: '/admin/products/:id',
        builder: (_, state) =>
            ProductFormScreen(productId: state.pathParameters['id']),
      ),
      GoRoute(
        path: '/admin/cashiers',
        builder: (_, _) => const CashiersScreen(),
      ),
      GoRoute(
        path: '/admin/cashiers/new',
        builder: (_, _) => const CashierFormScreen(),
      ),
      GoRoute(
        path: '/admin/cashiers/:id',
        builder: (_, state) =>
            CashierDetailScreen(cashierId: state.pathParameters['id']!),
      ),
    ],
  );
});
