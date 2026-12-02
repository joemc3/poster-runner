/// Needs-review item model (Back Office, local only)
library;

import 'package:hive/hive.dart';

part 'review_item.g.dart';

/// A problem scan that Back Office staff must look at by hand
///
/// The runner usually cannot see the Back Office screen, so every scan that
/// does not lead to a clean release is recorded here. Items are cleared by hand.
/// Stored in the `needs_review` Hive box, keyed by [id]. Never transmitted over BLE.
@HiveType(typeId: 2)
class ReviewItem {
  /// Unique identifier for this item (UUID), used as the Hive box key
  @HiveField(0)
  final String id;

  /// What went wrong
  @HiveField(1)
  final ReviewKind kind;

  /// The raw scan text, exactly as received (a badge or a poster barcode)
  @HiveField(2)
  final String scanText;

  /// When the scan was received
  @HiveField(3)
  final DateTime scannedAt;

  /// Poster number from the scan, when the scan was a poster
  @HiveField(4)
  final String? posterNumber;

  /// When the poster was released earlier ([ReviewKind.alreadyReleased] only)
  @HiveField(5)
  final DateTime? earlierReleaseAt;

  /// The badge the poster was released to earlier ([ReviewKind.alreadyReleased] only)
  @HiveField(6)
  final String? earlierReleaseBadge;

  /// Creates a new ReviewItem instance
  const ReviewItem({
    required this.id,
    required this.kind,
    required this.scanText,
    required this.scannedAt,
    this.posterNumber,
    this.earlierReleaseAt,
    this.earlierReleaseBadge,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReviewItem &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          kind == other.kind &&
          scanText == other.scanText &&
          scannedAt == other.scannedAt &&
          posterNumber == other.posterNumber &&
          earlierReleaseAt == other.earlierReleaseAt &&
          earlierReleaseBadge == other.earlierReleaseBadge;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    scanText,
    scannedAt,
    posterNumber,
    earlierReleaseAt,
    earlierReleaseBadge,
  );

  @override
  String toString() {
    return 'ReviewItem('
        'id: $id, '
        'kind: ${kind.name}, '
        'scannedAt: $scannedAt, '
        'posterNumber: $posterNumber, '
        'earlierReleaseAt: $earlierReleaseAt'
        ')';
  }
}

/// Why a scan needs review
@HiveType(typeId: 3)
enum ReviewKind {
  /// A poster was scanned with no badge waiting; it was not released
  @HiveField(0)
  posterWithoutBadge,

  /// A badge was scanned but no poster followed before the timeout
  @HiveField(1)
  badgeTimedOut,

  /// A poster was scanned that had already been released
  @HiveField(2)
  alreadyReleased,
}

/// Display helpers for [ReviewKind]
extension ReviewKindExtension on ReviewKind {
  /// Short display label for the kind
  String get label {
    switch (this) {
      case ReviewKind.posterWithoutBadge:
        return 'Poster scanned without a badge';
      case ReviewKind.badgeTimedOut:
        return 'Badge timed out';
      case ReviewKind.alreadyReleased:
        return 'Poster already released';
    }
  }
}
