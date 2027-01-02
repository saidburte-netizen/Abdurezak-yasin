import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../theme/app_theme.dart';
import 'more_sheet.dart';

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

/// Phone bottom bar: at most 5 items (4 pages + More).
const List<_Destination> _barDestinations = [
  _Destination('Home', Icons.dashboard_outlined, Icons.dashboard, '/admin'),
  _Destination(
    'Sell',
    Icons.point_of_sale_outlined,
    Icons.point_of_sale,
    '/admin/sale',
  ),
  _Destination(
    'Add stock',
    Icons.add_box_outlined,
    Icons.add_box,
    '/admin/stock',
  ),
  _Destination(
    'Receipts',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
    '/admin/receipts',
  ),
];

/// Desktop side navigation: every admin page.
const List<_Destination> _railDestinations = [
  ..._barDestinations,
  _Destination('Money', Icons.savings_outlined, Icons.savings, '/admin/money'),
  _Destination(
    'Reports',
    Icons.bar_chart_outlined,
    Icons.bar_chart,
    '/admin/reports',
  ),
  _Destination(
    'Shops',
    Icons.storefront_outlined,
    Icons.storefront,
    '/admin/shops',
  ),
  _Destination(
    'Outdoor shops',
    Icons.store_mall_directory_outlined,
    Icons.store_mall_directory,
    '/admin/outdoor',
  ),
  _Destination(
    'Categories',
    Icons.category_outlined,
    Icons.category,
    '/admin/categories',
  ),
  _Destination(
    'Cashiers',
    Icons.people_outline,
    Icons.people,
    '/admin/cashiers',
  ),
  _Destination(
    'Sales persons',
    Icons.badge_outlined,
    Icons.badge,
    '/admin/sales-persons',
  ),
  _Destination(
    'Day stock',
    Icons.inventory_2_outlined,
    Icons.inventory_2,
    '/admin/deliveries',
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
  _Destination('History', Icons.history, Icons.history, '/admin/history'),
  _Destination('Settings', Icons.tune_outlined, Icons.tune, '/admin/settings'),
];

int _indexFor(List<_Destination> list, String currentPath) {
  for (var i = list.length - 1; i >= 0; i--) {
    final path = list[i].path;
    final match = path == '/admin'
        ? currentPath == path
        : currentPath.startsWith(path);
    if (match) return i;
  }
  return -1;
}

/// Admin frame: side navigation on desktop, bottom bar with "More" on phones.
class AdminShell extends ConsumerWidget {
  const AdminShell({super.key, required this.currentPath, required this.child});

  final String currentPath;
  final Widget child;

  void _openMore(BuildContext context, WidgetRef ref) {
    showMoreSheet(
      context,
      title: 'More',
      items: [
        MoreItem(
          label: 'Money',
          subtitle: 'Expenses, extra income, void and totals',
          icon: Icons.savings_outlined,
          onTap: () => context.go('/admin/money'),
        ),
        MoreItem(
          label: 'Reports',
          subtitle: 'Per cashier, shop and period. CSV and PDF export',
          icon: Icons.bar_chart_outlined,
          onTap: () => context.go('/admin/reports'),
        ),
        MoreItem(
          label: 'Outdoor shops',
          subtitle: 'Outside shops, deliveries, payments and balances',
          icon: Icons.store_mall_directory_outlined,
          onTap: () => context.go('/admin/outdoor'),
        ),
        MoreItem(
          label: 'History',
          subtitle:
              'Deleted and edited records. Restore or delete them forever',
          icon: Icons.history,
          onTap: () => context.go('/admin/history'),
        ),
        MoreItem(
          label: 'Settings',
          subtitle: 'Brand, logo, address, phone, TIN, footer and tax',
          icon: Icons.tune_outlined,
          onTap: () => context.go('/admin/settings'),
        ),
        MoreItem(
          label: 'Shops',
          subtitle: 'Branches and their phone and address',
          icon: Icons.storefront_outlined,
          onTap: () => context.go('/admin/shops'),
        ),
        MoreItem(
          label: 'Categories & price tags',
          subtitle: 'Bread 20 ETB, Bread 50 ETB and more',
          icon: Icons.category_outlined,
          onTap: () => context.go('/admin/categories'),
        ),
        MoreItem(
          label: 'Cashiers',
          subtitle: 'Create accounts, shops and permissions',
          icon: Icons.people_outline,
          onTap: () => context.go('/admin/cashiers'),
        ),
        MoreItem(
          label: 'Sales persons',
          subtitle: 'Outdoor accounts, activity and details',
          icon: Icons.badge_outlined,
          onTap: () => context.go('/admin/sales-persons'),
        ),
        MoreItem(
          label: 'Day stock',
          subtitle: 'Received, sold, remaining and who filled stock',
          icon: Icons.inventory_2_outlined,
          onTap: () => context.go('/admin/deliveries'),
        ),
        MoreItem(
          label: 'Void requests',
          subtitle: 'Approve or reject requested voids',
          icon: Icons.assignment_return_outlined,
          onTap: () => context.go('/admin/voids'),
        ),
        MoreItem(
          label: 'Sync conflicts',
          subtitle: 'Offline sales that need review',
          icon: Icons.sync_problem_outlined,
          onTap: () => context.go('/admin/conflicts'),
        ),
        MoreItem(
          label: 'Printer setup',
          subtitle: 'Choose a printer or PDF for receipts',
          icon: Icons.print_outlined,
          onTap: () => context.push('/admin/printer'),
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
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final extended = width >= 1250;
    final profile = ref.watch(currentProfileProvider);
    final railIndex = _indexFor(_railDestinations, currentPath);
    final barIndex = _indexFor(_barDestinations, currentPath);

    final canPop = Navigator.of(context).canPop();
    final atHome = currentPath == '/admin';
    final showBack = canPop || !atHome;

    return PopScope(
      canPop: canPop || atHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/admin');
      },
      child: Scaffold(
        appBar: AppBar(
          leading: showBack
              ? BackButton(
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/admin');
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
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Admin',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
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
                selectedIndex: railIndex < 0 ? 0 : railIndex,
                onDestinationSelected: (i) =>
                    context.go(_railDestinations[i].path),
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                minExtendedWidth: 220,
                destinations: [
                  for (final d in _railDestinations)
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
                selectedIndex: barIndex < 0
                    ? _barDestinations.length
                    : barIndex,
                onDestinationSelected: (i) {
                  if (i == _barDestinations.length) {
                    _openMore(context, ref);
                  } else {
                    context.go(_barDestinations[i].path);
                  }
                },
                destinations: [
                  for (final d in _barDestinations)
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
