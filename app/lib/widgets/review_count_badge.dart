import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Needs-review indicator for the Back Office app bar
///
/// A 56dp tap target with a review icon. When [count] is above zero, an amber
/// count pill (the same styling as SyncBadge) shows next to the icon; at zero
/// only the icon shows, so the review list stays reachable.
class ReviewCountBadge extends StatelessWidget {
  /// Number of review items waiting
  final int count;

  /// Opens the review list
  final VoidCallback onPressed;

  const ReviewCountBadge({super.key, required this.count, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: count == 0 ? 'Needs review: none' : 'Needs review: $count',
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.fact_check_outlined,
                color: count == 0 ? colorScheme.neutral : colorScheme.warning,
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: colorScheme.warning,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    count.toString(),
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onWarning,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
