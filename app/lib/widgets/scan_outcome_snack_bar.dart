import 'package:flutter/material.dart';

import '../scanner/scan_release_controller.dart';
import '../theme/app_theme.dart';

/// Show a short SnackBar for a scan or PULL outcome
///
/// The runner usually cannot see the screen, so this is an extra for whoever
/// is there; every problem also goes to the needs-review list.
void showScanOutcomeSnackBar(BuildContext context, ScanOutcome outcome) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return;
  }
  final ColorScheme colorScheme = Theme.of(context).colorScheme;
  final Color background;
  final Color foreground;
  switch (outcome.kind) {
    case ScanOutcomeKind.released:
    case ScanOutcomeKind.releasedUnqueued:
      background = colorScheme.success;
      foreground = colorScheme.onSuccess;
    case ScanOutcomeKind.badgeAccepted:
    case ScanOutcomeKind.badgeReplaced:
    case ScanOutcomeKind.alreadyHandled:
      background = colorScheme.info;
      foreground = colorScheme.onInfo;
    case ScanOutcomeKind.reviewPosterWithoutBadge:
    case ScanOutcomeKind.reviewAlreadyReleased:
    case ScanOutcomeKind.badgeTimedOut:
      background = colorScheme.warning;
      foreground = colorScheme.onWarning;
    case ScanOutcomeKind.error:
      background = colorScheme.error;
      foreground = colorScheme.onError;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(outcome.message, style: TextStyle(color: foreground)),
      backgroundColor: background,
      duration: Duration(seconds: outcome.isProblem ? 3 : 2),
    ),
  );
}
