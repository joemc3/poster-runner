import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/review_item.dart';
import '../../providers/back_office_provider.dart';
import '../../scanner/scan_release_controller.dart';
import '../../theme/app_theme.dart';

/// Back Office - Needs Review list
///
/// Problem scans (a poster with no badge, a badge that timed out, a poster
/// already released), newest first. Items are cleared by hand: one at a time,
/// or all at once after a confirmation.
class ReviewListScreen extends StatelessWidget {
  const ReviewListScreen({super.key});

  Future<void> _confirmClearAll(BuildContext context, BackOfficeProvider provider) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Clear all review items?'),
        content: const Text('This removes every item from the review list. It cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(dialogContext).colorScheme.error),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await provider.clearReviewItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Consumer<BackOfficeProvider>(
      builder: (BuildContext context, BackOfficeProvider provider, Widget? child) {
        final List<ReviewItem> items = provider.reviewItems;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Needs Review'),
            actions: [
              if (items.isNotEmpty)
                TextButton(
                  onPressed: () => _confirmClearAll(context, provider),
                  child: const Text('Clear All'),
                ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Nothing to review.',
                      style: textTheme.bodyLarge?.copyWith(color: colorScheme.neutral),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (BuildContext context, int index) => const Divider(height: 1),
                  itemBuilder: (BuildContext context, int index) =>
                      _buildItem(context, provider, items[index], textTheme, colorScheme),
                ),
        );
      },
    );
  }

  Widget _buildItem(
    BuildContext context,
    BackOfficeProvider provider,
    ReviewItem item,
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    final DateFormat timeFormat = DateFormat('h:mm:ss a');
    final List<String> details = <String>[
      if (item.posterNumber != null) 'Poster ${item.posterNumber}',
      'Scan: ${shortenScanText(item.scanText, maxLength: 40)}',
      'At ${timeFormat.format(item.scannedAt.toLocal())}',
      if (item.kind == ReviewKind.alreadyReleased && item.earlierReleaseAt != null)
        'Released earlier at ${timeFormat.format(item.earlierReleaseAt!.toLocal())}',
      if (item.kind == ReviewKind.alreadyReleased && item.earlierReleaseBadge != null)
        'Earlier badge: ${shortenScanText(item.earlierReleaseBadge!, maxLength: 40)}',
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.kind.label,
                  style: textTheme.titleMedium?.copyWith(color: colorScheme.warning),
                ),
                const SizedBox(height: 4),
                for (final String line in details) Text(line, style: textTheme.bodyMedium),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Remove from review',
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            onPressed: () => provider.removeReviewItem(item.id),
          ),
        ],
      ),
    );
  }
}
