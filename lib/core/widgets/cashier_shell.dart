import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../theme/app_theme.dart';

class _CashierDestination {
  const _CashierDestination(
    this.label,
    this.icon,
    this.selectedIcon,
    this.path,
    this.permission,
  );

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;

  /// Permission needed to see this destination. Null means always visible.
  final bool Function(dynamic profile)? permission;
}

/// Cashier frame with a side rail on desktop and a bottom bar on phones.
class CashierShell extends ConsumerWidget {
  const CashierShell({
    super.key,
    required this.currentPath,
    required this.child,
  });

  final String currentPath;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final destinations = <_CashierDestination>[
      const _CashierDestination(
        'Sell',
        Icons.point_of_sale_outlined,
        Icons.point_of_sale,
        '/cashier',
        null,
      ),
      if (profile?.canFillStock ?? false)
        const _CashierDestination(
          'Stock',
          Icons.inventory_2_outlined,
          Icons.inventory_2,
          '/cashier/stock',
          null,
        ),
      const _CashierDestination(
        'Receipts',
        Icons.receipt_long_outlined,
        Icons.receipt_long,
        '/cashier/receipts',
        null,
      ),
      const _CashierDestination(
        'Printer',
        Icons.print_outlined,
        Icons.print,
        '/cashier/printer',
        null,
      ),
    ];

    int selectedIndex = 0;
    for (var i = destinations.length - 1; i >= 0; i--) {
      final path = destinations[i].path;
      if (path == '/cashier'
          ? currentPath == path
          : currentPath.startsWith(path)) {
        selectedIndex = i;
        break;
      }
    }

    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final extended = width >= 1250;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Icon(Icons.bakery_dining),
            const SizedBox(width: 10),
            const Text('Alfiya'),
            if (profile?.shopName != null) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  profile!.shopName!,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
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
              selectedIndex: selectedIndex,
              onDestinationSelected: (i) => context.go(destinations[i].path),
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              minExtendedWidth: 200,
              destinations: [
                for (final d in destinations)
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
              selectedIndex: selectedIndex,
              labelBehavior: destinations.length > 5
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) => context.go(destinations[i].path),
              destinations: [
                for (final d in destinations)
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
