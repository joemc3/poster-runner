import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/scanner/scan_release_target.dart';

/// In-memory [ScanReleaseTarget] whose futures complete in microtasks, so it
/// can run inside fake_async (real Hive IO cannot).
class FakeScanReleaseTarget implements ScanReleaseTarget {
  final List<PosterRequest> queue = <PosterRequest>[];
  final List<PosterRequest> fulfilled = <PosterRequest>[];
  final List<ReviewItem> reviews = <ReviewItem>[];
  int _nextId = 0;

  @override
  List<PosterRequest> findQueuedMatches(String posterNumber, {String? orderId}) {
    final String wanted = BackOfficeProvider.normalizePosterNumber(posterNumber);
    return queue.where((PosterRequest r) => r.posterNumber == wanted).toList()
      ..sort((PosterRequest a, PosterRequest b) => a.timestampSent.compareTo(b.timestampSent));
  }

  @override
  PosterRequest? findEarlierRelease(String posterNumber, {String? orderId}) {
    final String wanted = BackOfficeProvider.normalizePosterNumber(posterNumber);
    final Iterable<PosterRequest> matches = fulfilled.where(
      (PosterRequest r) => r.posterNumber == wanted,
    );
    return matches.isEmpty ? null : matches.last;
  }

  @override
  Future<PosterRequest?> release(
    PosterRequest record, {
    required String? badge,
    String? orderId,
    String? posterTitle,
    DateTime? now,
  }) async {
    final PosterRequest done = PosterRequest(
      uniqueId: record.uniqueId,
      posterNumber: record.posterNumber,
      timestampSent: record.timestampSent,
      timestampPulled: now ?? DateTime.now(),
      status: RequestStatus.fulfilled,
      isSynced: false,
      releasedToBadge: badge,
      orderId: orderId ?? record.orderId,
      posterTitle: posterTitle ?? record.posterTitle,
      source: record.source ?? RequestSource.frontDesk,
    );
    queue.removeWhere((PosterRequest r) => r.uniqueId == record.uniqueId);
    fulfilled.add(done);
    return done;
  }

  @override
  Future<PosterRequest?> releaseUnqueued(
    String posterNumber, {
    required String badge,
    String? orderId,
    String? posterTitle,
    DateTime? scannedAt,
  }) {
    return release(
      PosterRequest(
        uniqueId: 'scan-${_nextId++}',
        posterNumber: BackOfficeProvider.normalizePosterNumber(posterNumber),
        timestampSent: scannedAt ?? DateTime.now(),
        status: RequestStatus.pending,
        isSynced: false,
        source: RequestSource.scan,
      ),
      badge: badge,
      orderId: orderId,
      posterTitle: posterTitle,
      now: scannedAt,
    );
  }

  @override
  Future<bool> addReviewItem(ReviewItem item) async {
    reviews.add(item);
    return true;
  }
}
