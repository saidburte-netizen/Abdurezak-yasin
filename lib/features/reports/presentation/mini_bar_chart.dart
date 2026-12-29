import 'package:material_ui/material_ui.dart';

import '../../../core/formatting/formatters.dart';
import '../../../core/theme/app_theme.dart';

/// A small bar chart for daily sales totals. No external package is needed.
class MiniBarChart extends StatelessWidget {
  const MiniBarChart({
    super.key,
    required this.points,
    this.height = 140,
    this.highlightLast = true,
  });

  final List<MiniBarPoint> points;
  final double height;
  final bool highlightLast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (points.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            'No sales in this period.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.textMuted,
            ),
          ),
        ),
      );
    }
    final maxValue = points.fold<num>(0, (m, p) => p.value > m ? p.value : m);
    final peak = maxValue <= 0 ? 1 : maxValue;
    final labelEvery = points.length <= 8 ? 1 : (points.length / 6).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < points.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Tooltip(
                      message:
                          '${points[i].label}: ${Formatters.money(points[i].value)}',
                      child: Container(
                        height: height,
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          heightFactor: points[i].value <= 0
                              ? 0.015
                              : (points[i].value / peak).clamp(0.03, 1.0),
                          child: Container(
                            decoration: BoxDecoration(
                              color: highlightLast && i == points.length - 1
                                  ? AppColors.accent
                                  : AppColors.primary,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(5),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < points.length; i++)
              Expanded(
                child: Text(
                  i % labelEvery == 0 || i == points.length - 1
                      ? points[i].label
                      : '',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class MiniBarPoint {
  const MiniBarPoint({required this.label, required this.value});

  final String label;
  final num value;
}
