import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../theme/app_theme.dart';
import 'more_sheet.dart';

class _NavDestination {
  const _NavDestination(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

const List<_NavDestination> _cashierDestinations = [
  _NavDestination(
    'Sell',
    Icons.point_of_sale_outlined,
    Icons.point_of_sale,
    '/cashier',
  ),
  _NavDestination(
    'Add stock',
    Icons.add_box_outlined,
    Icons.add_box,
    '/cashier/stock',
  ),
  _NavDestination(
    'Receipts',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
    '/cashier/receipts',
  ),
  _NavDestination(
    'Day report',
    Icons.summarize_outlined,
    Icons.summarize,
    '/cashier/report',
  ),
];

/// Cashier frame: side navigation on desktop, bottom bar with "More" on
/// phones. Every phone bar has at most 5 items with full labels.
class CashierShell extends ConsumerWidget {
  const CashierShell({
    super.key,
    required this.currentPath,
    required this.child,
  });

  final String currentPath;
  final Widget child;

  bool _matches(_NavDestination d) => d.path == '/cashier'
      ? currentPath == d.path
      : currentPath.startsWith(d.path);

  int get _selectedIndex {
    for (var i = _cashierDestinations.length - 1; i >= 0; i--) {
      if (_matches(_cashierDestinations[i])) return i;
    }
    return -1;
  }

  void _openMore(BuildContext context, WidgetRef ref) {
    showMoreSheet(
      context,
      title: 'More',
      items: [
        MoreItem(
          label: 'Money',
          subtitle: 'Add expense or extra income and see your entries',
          icon: Icons.savings_outlined,
          onTap: () => context.go('/cashier/money'),
        ),
        MoreItem(
          label: 'Daily stock',
          subtitle: 'Received, sold, remaining and who filled stock',
          icon: Icons.inventory_2_outlined,
          onTap: () => context.go('/cashier/stock/daily'),
        ),
        MoreItem(
          label: 'Printer setup',
          subtitle: 'Choose a printer or PDF for receipts',
          icon: Icons.print_outlined,
          onTap: () => context.push('/cashier/printer'),
        ),
        MoreItem(
          label: 'Sign out',
          icon: Icons.logout,
          danger: true,
          onTap: () => ref.read(authControllerProvider.notifier).signOut(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final extended = width >= 1250;
    final selected = _selectedIndex;
    final onMorePage = selected < 0;

    final canPop = Navigator.of(context).canPop();
    final atHome = currentPath == '/cashier';
    final showBack = canPop || !atHome;

    return PopScope(
      canPop: canPop || atHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/cashier');
      },
      child: Scaffold(
        appBar: AppBar(
          leading: showBack
              ? BackButton(
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/cashier');
                    }
                  },
                )
              : const Padding(
                  padding: EdgeInsets.only(left: 14),
                  child: Icon(Icons.bakery_dining),
                ),
          titleSpacing: showBack ? 0 : 4,
          title: Row(
            children: [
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
                child: Center(
                  child: Text(
                    profile.fullName,
                    style: const TextStyle(fontSize: 14),
                  ),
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
                selectedIndex: selected < 0 ? 0 : selected,
                onDestinationSelected: (i) =>
                    context.go(_cashierDestinations[i].path),
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                minExtendedWidth: 220,
                destinations: [
                  for (final d in _cashierDestinations)
                    NavigationRailDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: Text(d.label),
                    ),
                ],
                trailing: Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Money',
                            onPressed: () => context.go('/cashier/money'),
                            icon: const Icon(Icons.savings_outlined),
                          ),
                          IconButton(
                            tooltip: 'Daily stock',
                            onPressed: () => context.go('/cashier/stock/daily'),
                            icon: const Icon(Icons.inventory_2_outlined),
                          ),
                          IconButton(
                            tooltip: 'Printer setup',
                            onPressed: () => context.push('/cashier/printer'),
                            icon: const Icon(Icons.print_outlined),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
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
                selectedIndex: onMorePage
                    ? _cashierDestinations.length
                    : selected,
                onDestinationSelected: (i) {
                  if (i == _cashierDestinations.length) {
                    _openMore(context, ref);
                  } else {
                    context.go(_cashierDestinations[i].path);
                  }
                },
                destinations: [
                  for (final d in _cashierDestinations)
                    NavigationDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: d.label,
                    ),
                  const NavigationDestination(
                    icon: Icon(Icons.more_horiz),
                    selectedIcon: Icon(Icons.more_horiz),
                    label: 'More',
                  ),
                ],
              ),
      ),
    );
  }
}
