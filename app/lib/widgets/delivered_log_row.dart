import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/poster_request.dart';
import '../theme/app_theme.dart';

/// Shorten [text] to one line for display.
///
/// Line breaks and runs of whitespace become single spaces, and the ends are
/// trimmed. A multi-line badge such as a vCard becomes one line, which the row
/// then cuts with an ellipsis.
String toOneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The order and title line for a delivered record, or null when neither is known.
///
/// The order ID comes first, so it survives when a long title is cut.
String? orderAndTitleLine(PosterRequest request) {
  final String orderId = toOneLine(request.orderId ?? '');
  final String title = toOneLine(request.posterTitle ?? '');
  if (orderId.isEmpty && title.isEmpty) return null;
  if (orderId.isEmpty) return title;
  if (title.isEmpty) return 'Order $orderId';
  return 'Order $orderId - $title';
}

/// One row of the Back Office Delivered log
///
/// Top line: poster number, Sent and Pulled times. Below it, each on one line
/// cut with an ellipsis: who received the poster (the badge text, or the fixed
/// PULL message) and the order ID and title where known. A record with no badge
/// text (released before badges were recorded) has no recipient line.
class DeliveredLogRow extends StatelessWidget {
  /// The fulfilled record shown
  final PosterRequest request;

  const DeliveredLogRow({super.key, required this.request});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final DateFormat timeFormat = DateFormat('h:mm a');
    final String sentTime = timeFormat.format(request.timestampSent);
    final String pulledTime = request.timestampPulled != null
        ? timeFormat.format(request.timestampPulled!)
        : 'N/A';
    final String recipient = toOneLine(request.releasedToBadge ?? '');
    final String? details = orderAndTitleLine(request);
    // onSurface: True Black (light) / Pure White (dark) for contrast on the tint.
    final Color textColor = colorScheme.onSurface;

    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      decoration: BoxDecoration(
        color: colorScheme.fulfilledTint,
        border: Border(bottom: BorderSide(color: colorScheme.divider, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    request.posterNumber,
                    style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(flex: 2, child: _labelledTime('Sent:', sentTime, textTheme, textColor)),
                Expanded(
                  flex: 2,
                  child: _labelledTime(
                    'Pulled:',
                    pulledTime,
                    textTheme,
                    textColor,
                    valueWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            if (recipient.isNotEmpty) ...[
              const SizedBox(height: 8),
              _detailLine(
                key: ValueKey<String>('delivered-recipient-${request.uniqueId}'),
                icon: Icons.badge_outlined,
                semanticLabel: 'Received by',
                text: recipient,
                style: textTheme.bodyMedium?.copyWith(color: textColor),
                iconColor: colorScheme.neutral,
              ),
            ],
            if (details != null) ...[
              const SizedBox(height: 4),
              _detailLine(
                key: ValueKey<String>('delivered-details-${request.uniqueId}'),
                icon: Icons.description_outlined,
                semanticLabel: 'Order and title',
                text: details,
                style: textTheme.bodySmall?.copyWith(color: textColor),
                iconColor: colorScheme.neutral,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _labelledTime(
    String label,
    String value,
    TextTheme textTheme,
    Color color, {
    FontWeight? valueWeight,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.bodySmall?.copyWith(color: color)),
        Text(
          value,
          style: textTheme.bodyMedium?.copyWith(color: color, fontWeight: valueWeight),
        ),
      ],
    );
  }

  Widget _detailLine({
    required Key key,
    required IconData icon,
    required String semanticLabel,
    required String text,
    required TextStyle? style,
    required Color iconColor,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: iconColor, semanticLabel: semanticLabel),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            key: key,
            style: style,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
