import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/money_entry.dart';

/// Lists every expense and extra income entry with time, reason, amount,
/// who recorded it and the VOIDED mark.
class MoneyEntriesCard extends StatelessWidget {
  const MoneyEntriesCard({
    super.key,
    required this.entries,
    this.title = 'Expenses and extra income',
    this.subtitle =
        'Every entry with time, reason, amount and who recorded it.',
    this.showShop = false,
  });

  final List<MoneyEntry> entries;
  final String title;
  final String subtitle;
  final bool showShop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No expenses or extra income for this period.'),
              )
            else
              for (final entry in entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        entry.entryType == MoneyEntryType.income
                            ? Icons.south_west
                            : Icons.north_east,
                        size: 18,
                        color: entry.isVoided
                            ? AppColors.textMuted
                            : entry.entryType == MoneyEntryType.income
                            ? AppColors.accent
                            : AppColors.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    entry.reason,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                if (entry.isVoided)
                                  const Text(
                                    'VOIDED',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.danger,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${Formatters.dateTime(entry.recordedAt)}  ·  '
                              '${entry.paidBy.label}  ·  '
                              'By ${entry.recordedByName}'
                              '${showShop && (entry.shopName ?? '').isNotEmpty ? '  ·  ${entry.shopName}' : ''}'
                              '${entry.isVoided && (entry.voidReason ?? '').isNotEmpty ? '  ·  Void: ${entry.voidReason}' : ''}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${entry.entryType == MoneyEntryType.income ? '+' : '-'}'
                        '${Formatters.money(entry.amount)}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: entry.isVoided
                              ? AppColors.textMuted
                              : entry.entryType == MoneyEntryType.income
                              ? AppColors.accent
                              : AppColors.danger,
                          decoration: entry.isVoided
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
