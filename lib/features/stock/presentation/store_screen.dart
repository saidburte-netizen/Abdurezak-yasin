import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/admin_shell.dart';
import '../../../core/widgets/cashier_shell.dart';
import '../../../core/widgets/page_header.dart';

/// Consolidated store management: add materials, store out, add to store and
/// the daily stock dashboard, in one place.
class StoreScreen extends ConsumerWidget {
  const StoreScreen({super.key, this.adminMode = false});

  final bool adminMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shellPath = adminMode ? '/admin/store' : '/cashier/store';
    final content = SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Store management',
            subtitle:
                'Add materials, remove stock, add stock and check the daily '
                'stock dashboard.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _StoreButton(
                key: const Key('store_add_materials'),
                icon: Icons.local_shipping_outlined,
                label: 'Add materials',
                subtitle: 'Record a delivery that arrived today.',
                onTap: () => context.go(
                  adminMode ? '/admin/deliveries' : '/cashier/stock',
                ),
              ),
              if (adminMode)
                _StoreButton(
                  key: const Key('store_store_out'),
                  icon: Icons.remove_circle_outline,
                  label: 'Store out',
                  subtitle: 'Record returned, damaged or adjusted stock.',
                  onTap: () => context.go('/admin/deliveries'),
                ),
              _StoreButton(
                key: const Key('store_add_to_store'),
                icon: Icons.add_box_outlined,
                label: 'Add to store',
                subtitle: 'Fill stock for a shop.',
                onTap: () => context.go(
                  adminMode ? '/admin/stock' : '/cashier/stock',
                ),
              ),
              _StoreButton(
                key: const Key('store_dashboard'),
                icon: Icons.dashboard_outlined,
                label: 'Store dashboard',
                subtitle: 'See received, sold and remaining stock.',
                onTap: () => context.go(
                  adminMode ? '/admin/deliveries' : '/cashier/stock/daily',
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return adminMode
        ? AdminShell(currentPath: shellPath, child: content)
        : CashierShell(currentPath: shellPath, child: content);
  }
}

class _StoreButton extends StatelessWidget {
  const _StoreButton({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 260,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
