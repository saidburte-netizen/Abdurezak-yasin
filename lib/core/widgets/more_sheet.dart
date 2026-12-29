import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// One row in the "More" sheet.
class MoreItem {
  const MoreItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final String? subtitle;
  final VoidCallback onTap;
  final bool danger;
}

/// Bottom sheet that holds the extra destinations of the phone bottom bar.
class MoreSheet extends StatelessWidget {
  const MoreSheet({
    super.key,
    required this.title,
    required this.items,
    this.footer,
  });

  final String title;
  final List<MoreItem> items;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(kCardRadius),
                    ),
                    leading: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: item.danger
                            ? const Color(0xFFFADAD7)
                            : AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        item.icon,
                        color: item.danger
                            ? AppColors.danger
                            : AppColors.primary,
                      ),
                    ),
                    title: Text(
                      item.label,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: item.danger ? AppColors.danger : AppColors.text,
                      ),
                    ),
                    subtitle: item.subtitle == null
                        ? null
                        : Text(
                            item.subtitle!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textMuted,
                            ),
                          ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: AppColors.textMuted,
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      item.onTap();
                    },
                  ),
                ),
              ),
            ?footer,
          ],
        ),
      ),
    );
  }
}

/// Shows the More sheet with a consistent style.
Future<void> showMoreSheet(
  BuildContext context, {
  required String title,
  required List<MoreItem> items,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => MoreSheet(title: title, items: items),
  );
}
