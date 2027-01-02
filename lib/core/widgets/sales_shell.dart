import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../theme/app_theme.dart';

class _SalesDestination {
  const _SalesDestination(this.label, this.icon, this.selectedIcon, this.path);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String path;
}

const List<_SalesDestination> _salesDestinations = [
  _SalesDestination(
    'Outdoor',
    Icons.store_mall_directory_outlined,
    Icons.store_mall_directory,
    '/sales',
  ),
  _SalesDestination(
    'Receipts',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
    '/sales/receipts',
  ),
];

int _indexFor(String currentPath) {
  for (var i = _salesDestinations.length - 1; i >= 0; i--) {
    final path = _salesDestinations[i].path;
    final match = path == '/sales'
        ? currentPath == path
        : currentPath.startsWith(path);
    if (match) return i;
  }
  return -1;
}

/// Sales person frame: outdoor interface and receipts only.
class SalesShell extends ConsumerWidget {
  const SalesShell({super.key, required this.currentPath, required this.child});

  final String currentPath;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final profile = ref.watch(currentProfileProvider);
    final index = _indexFor(currentPath);
    final canPop = Navigator.of(context).canPop();
    final atHome = currentPath == '/sales';
    final showBack = canPop || !atHome;

    return PopScope(
      canPop: canPop || atHome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/sales');
      },
      child: Scaffold(
        appBar: AppBar(
          leading: showBack
              ? BackButton(
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/sales');
                    }
                  },
                )
              : const Padding(
                  padding: EdgeInsets.only(left: 14),
                  child: Icon(Icons.store_mall_directory),
                ),
          titleSpacing: showBack ? 0 : 4,
          title: Row(
            children: [
              const Text('Alfiya'),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Sales person',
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
              onPressed: () => context.push('/sales/printer'),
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
                selectedIndex: index < 0 ? 0 : index,
                onDestinationSelected: (i) =>
                    context.go(_salesDestinations[i].path),
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final d in _salesDestinations)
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
                selectedIndex: index < 0 ? _salesDestinations.length : index,
                onDestinationSelected: (i) =>
                    context.go(_salesDestinations[i].path),
                destinations: [
                  for (final d in _salesDestinations)
                    NavigationDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: d.label,
                    ),
                ],
              ),
      ),
    );
  }
}
