import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../theme/app_theme.dart';

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

const List<_Destination> _destinations = [
  _Destination('Home', Icons.dashboard_outlined, Icons.dashboard, '/admin'),
  _Destination(
    'Shops',
    Icons.storefront_outlined,
    Icons.storefront,
    '/admin/shops',
  ),
  _Destination(
    'Categories',
    Icons.category_outlined,
    Icons.category,
    '/admin/categories',
  ),
  _Destination(
    'Products',
    Icons.inventory_2_outlined,
    Icons.inventory_2,
    '/admin/products',
  ),
  _Destination(
    'Cashiers',
    Icons.people_outline,
    Icons.people,
    '/admin/cashiers',
  ),
  _Destination(
    'Deliveries',
    Icons.local_shipping_outlined,
    Icons.local_shipping,
    '/admin/deliveries',
  ),
  _Destination(
    'Receipts',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
    '/admin/receipts',
  ),
  _Destination(
    'Voids',
    Icons.assignment_return_outlined,
    Icons.assignment_return,
    '/admin/voids',
  ),
  _Destination(
    'Conflicts',
    Icons.sync_problem_outlined,
    Icons.sync_problem,
    '/admin/conflicts',
  ),
];

/// Admin frame with side rail on desktop and bottom bar on phones.
class AdminShell extends ConsumerWidget {
  const AdminShell({super.key, required this.currentPath, required this.child});

  final String currentPath;
  final Widget child;

  int get _selectedIndex {
    for (var i = _destinations.length - 1; i >= 0; i--) {
      final path = _destinations[i].path;
      if (path == '/admin'
          ? currentPath == path
          : currentPath.startsWith(path)) {
        return i;
      }
    }
    return 0;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final extended = width >= 1250;
    final index = _selectedIndex;
    final profile = ref.watch(currentProfileProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.bakery_dining),
            SizedBox(width: 10),
            Text('Alfiya'),
            SizedBox(width: 10),
            Text(
              'Admin',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          if (profile != null && wide)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                profile.fullName,
                style: const TextStyle(fontSize: 14),
              ),
            ),
          IconButton(
            tooltip: 'Printer setup',
            onPressed: () => context.push('/admin/printer'),
            icon: const Icon(Icons.print_outlined),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: () =>
                ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Row(
        children: [
          if (wide) ...[
            NavigationRail(
              extended: extended,
              selectedIndex: index,
              onDestinationSelected: (i) => context.go(_destinations[i].path),
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              minExtendedWidth: 200,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: ColoredBox(color: AppColors.surfaceTint, child: child),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: index,
              labelBehavior: _destinations.length > 5
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) => context.go(_destinations[i].path),
              destinations: [
                for (final d in _destinations)
                  NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.label,
                  ),
              ],
            ),
    );
  }
}
