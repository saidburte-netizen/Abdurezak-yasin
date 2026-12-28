import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/page_header.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../cashiers/data/cashier_repository.dart';
import '../../categories/data/category_repository.dart';
import '../../products/data/product_repository.dart';
import '../../shops/data/shop_repository.dart';
import '../../voids/data/void_repository.dart';
import '../../voids/domain/void_request.dart';

/// Admin home for Phase 1. Shows live counts and links to each section.
class AdminHomeScreen extends ConsumerWidget {
  const AdminHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final shops = ref.watch(shopsProvider);
    final categories = ref.watch(categoriesProvider);
    final products = ref.watch(productsProvider);
    final cashiers = ref.watch(cashiersProvider);
    final voidRequests = ref.watch(voidRequestsProvider);
    final conflicts = ref.watch(syncConflictsProvider);

    final tiles = <_StatTileData>[
      _StatTileData(
        title: 'Shops',
        value: _count(shops),
        error: shops.hasError,
        icon: Icons.storefront_outlined,
        path: '/admin/shops',
      ),
      _StatTileData(
        title: 'Categories',
        value: _count(categories),
        error: categories.hasError,
        icon: Icons.category_outlined,
        path: '/admin/categories',
      ),
      _StatTileData(
        title: 'Products',
        value: _count(products),
        error: products.hasError,
        icon: Icons.inventory_2_outlined,
        path: '/admin/products',
      ),
      _StatTileData(
        title: 'Cashiers',
        value: _count(cashiers),
        error: cashiers.hasError,
        icon: Icons.people_outline,
        path: '/admin/cashiers',
      ),
      _StatTileData(
        title: 'Deliveries & stock',
        value: 'Record',
        error: false,
        icon: Icons.local_shipping_outlined,
        path: '/admin/deliveries',
      ),
      _StatTileData(
        title: 'Void requests waiting',
        value: _pendingVoids(voidRequests),
        error: voidRequests.hasError,
        icon: Icons.assignment_return_outlined,
        path: '/admin/voids',
      ),
      _StatTileData(
        title: 'Open sync conflicts',
        value: _openConflicts(conflicts),
        error: conflicts.hasError,
        icon: Icons.sync_problem_outlined,
        path: '/admin/conflicts',
      ),
    ];

    return AdminShell(
      currentPath: '/admin',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeader(
              title: profile == null
                  ? 'Admin home'
                  : 'Welcome, ${profile.fullName}',
              subtitle:
                  'Manage shops, products and cashiers, record deliveries, '
                  'and review void requests.',
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 1000
                    ? 4
                    : constraints.maxWidth >= 560
                    ? 2
                    : 1;
                final spacing = 16.0;
                final tileWidth =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final tile in tiles)
                      SizedBox(
                        width: tileWidth,
                        child: _StatTile(data: tile),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Start here',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '1. Add each shop or branch.\n'
                      '2. Add your categories and products.\n'
                      '3. Create a cashier account for each shop.',
                      style: TextStyle(height: 1.6),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _count(AsyncValue<List<Object?>> value) {
    return value.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
  }

  static String _pendingVoids(AsyncValue<List<VoidRequest>> value) {
    return value.when(
      data: (items) =>
          '${items.where((r) => r.status == VoidStatus.pending).length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
  }

  static String _openConflicts(AsyncValue<List<SyncConflict>> value) {
    return value.when(
      data: (items) => '${items.where((c) => c.isOpen).length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
  }
}

class _StatTileData {
  const _StatTileData({
    required this.title,
    required this.value,
    required this.error,
    required this.icon,
    required this.path,
  });

  final String title;
  final String value;
  final bool error;
  final IconData icon;
  final String path;
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.data});

  final _StatTileData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(data.path),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FD),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(data.icon, color: AppColors.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      data.error ? 'Could not load' : data.value,
                      style: data.error
                          ? theme.textTheme.bodyLarge?.copyWith(
                              color: AppColors.danger,
                            )
                          : theme.textTheme.headlineSmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
