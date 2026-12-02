/// What the scanner needs from Back Office to release posters
library;

import '../models/poster_request.dart';
import '../models/review_item.dart';

/// The release and review operations [ScanReleaseController] calls
///
/// Implemented by BackOfficeProvider. Kept as an interface so the controller
/// can be tested over the real provider or over a fake.
abstract interface class ScanReleaseTarget {
  /// Every queued request a poster scan releases, oldest first (may be empty)
  List<PosterRequest> findQueuedMatches(String posterNumber, {String? orderId});

  /// The latest earlier release of a poster, or null
  PosterRequest? findEarlierRelease(String posterNumber, {String? orderId});

  /// Release [record] to [badge]; returns the saved record, or null on failure
  Future<PosterRequest?> release(
    PosterRequest record, {
    required String? badge,
    String? orderId,
    String? posterTitle,
    DateTime? now,
  });

  /// Release a poster that is not in the queue as a new scan record
  Future<PosterRequest?> releaseUnqueued(
    String posterNumber, {
    required String badge,
    String? orderId,
    String? posterTitle,
    DateTime? scannedAt,
  });

  /// Save a needs-review item; returns true when it was saved
  Future<bool> addReviewItem(ReviewItem item);
}
