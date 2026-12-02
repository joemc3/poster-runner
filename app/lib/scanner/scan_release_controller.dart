/// Badge-then-poster scanning state for Back Office
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/poster_request.dart';
import '../models/review_item.dart';
import 'poster_barcode_parser.dart';
import 'scan_release_target.dart';

/// How long a badge waits for its poster before it times out
const Duration kBadgeTimeout = Duration(seconds: 60);

/// The badge text stored when PULL releases a request with no badge waiting
const String kPullNoBadgeMessage = 'Released by PULL, no badge scan';

/// Shorten scan text for one line of display (whitespace collapsed)
String shortenScanText(String text, {int maxLength = 24}) {
  final String oneLine = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (oneLine.length <= maxLength) {
    return oneLine;
  }
  return '${oneLine.substring(0, maxLength - 3)}...';
}

/// Scanner state
enum ScanState {
  /// No badge waiting
  idle,

  /// A badge was scanned and waits for its poster
  badgeWaiting,
}

/// What happened to one scan or PULL
enum ScanOutcomeKind {
  /// A badge was scanned and now waits for a poster
  badgeAccepted,

  /// A badge replaced the one that was waiting
  badgeReplaced,

  /// One or more queued requests were released
  released,

  /// A poster not in the queue was released as a new scan record
  releasedUnqueued,

  /// A poster arrived with no badge waiting; it went to review, not released
  reviewPosterWithoutBadge,

  /// A poster that was already released; it went to review, not released again
  reviewAlreadyReleased,

  /// A waiting badge timed out and went to review
  badgeTimedOut,

  /// A PULL on a request that is no longer queued (already released); nothing changed
  alreadyHandled,

  /// Saving failed; nothing changed
  error,
}

/// The result of a scan or PULL, with a message for a SnackBar
class ScanOutcome {
  final ScanOutcomeKind kind;

  /// Poster number involved, when there is one
  final String? posterNumber;

  /// Short message for whoever is at the screen
  final String message;

  const ScanOutcome(this.kind, this.message, {this.posterNumber});

  /// Whether this outcome means something needs attention
  bool get isProblem =>
      kind == ScanOutcomeKind.reviewPosterWithoutBadge ||
      kind == ScanOutcomeKind.reviewAlreadyReleased ||
      kind == ScanOutcomeKind.badgeTimedOut ||
      kind == ScanOutcomeKind.error;

  @override
  String toString() => 'ScanOutcome(${kind.name}, $posterNumber, $message)';
}

/// Badge-then-poster release state, separate from the widgets
///
/// A badge scan waits for one poster. The poster scan (or a PULL tap) releases
/// that poster to the badge and clears it; one scan releases every pending
/// request with that poster number, each with its own record. An "already
/// released" review only happens when no pending request matches. Problem scans become review items.
/// Scans are handled one at a time, in arrival order.
class ScanReleaseController extends ChangeNotifier {
  final ScanReleaseTarget _target;
  final DateTime Function() _now;
  final Uuid _uuid = const Uuid();

  ScanState _state = ScanState.idle;
  String? _waitingBadge;
  DateTime? _badgeSince;
  Timer? _timeoutTimer;
  Future<void> _queue = Future<void>.value();
  bool _disposed = false;

  /// Called when a waiting badge times out (for a SnackBar)
  void Function(ScanOutcome outcome)? onTimeout;

  ScanReleaseController(this._target, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  ScanState get state => _state;

  /// The badge text waiting for a poster, or null when idle
  String? get waitingBadge => _waitingBadge;

  /// When the waiting badge was scanned, or null when idle
  DateTime? get badgeSince => _badgeSince;

  /// Handle one scan from the scanner
  Future<ScanOutcome> onScan(String raw) => _serial(() => _handleScan(raw));

  /// Handle a PULL tap on [request]
  ///
  /// Releases [request] and every other pending request with the same poster
  /// number. With a badge waiting, releases to that badge and clears it.
  /// Without one, releases with [kPullNoBadgeMessage] in place of the badge.
  Future<ScanOutcome> pullPressed(PosterRequest request) => _serial(() => _handlePull(request));

  Future<ScanOutcome> _serial(Future<ScanOutcome> Function() step) {
    final Future<ScanOutcome> result = _queue.then((_) => step());
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<ScanOutcome> _handleScan(String raw) async {
    final DateTime scannedAt = _now();
    _expireIfStale(scannedAt);
    final PosterBarcode? poster = PosterBarcodeParser.parse(raw);
    if (poster == null) {
      final bool replacing = _state == ScanState.badgeWaiting;
      _setBadge(raw, scannedAt);
      final String short = shortenScanText(raw);
      return replacing
          ? ScanOutcome(ScanOutcomeKind.badgeReplaced, 'Badge replaced: $short')
          : ScanOutcome(ScanOutcomeKind.badgeAccepted, 'Badge scanned: $short');
    }

    final String number = poster.posterNumber;
    final String? badge = _waitingBadge;
    if (badge == null) {
      final bool saved = await _target.addReviewItem(
        ReviewItem(
          id: _uuid.v4(),
          kind: ReviewKind.posterWithoutBadge,
          scanText: raw,
          scannedAt: scannedAt,
          posterNumber: number,
        ),
      );
      if (!saved) {
        return _error(number);
      }
      return ScanOutcome(
        ScanOutcomeKind.reviewPosterWithoutBadge,
        '$number scanned without a badge: not released, added to review',
        posterNumber: number,
      );
    }

    final List<PosterRequest> matches = _target.findQueuedMatches(number, orderId: poster.orderId);
    if (matches.isNotEmpty) {
      return _releaseAll(
        matches,
        badge: badge,
        clearsBadge: true,
        orderId: poster.orderId,
        posterTitle: poster.title,
        now: scannedAt,
        verb: 'released',
      );
    }

    final PosterRequest? earlier = _target.findEarlierRelease(number, orderId: poster.orderId);
    if (earlier != null) {
      // Nothing was released, so the badge stays waiting and its timeout runs on.
      final bool saved = await _target.addReviewItem(
        ReviewItem(
          id: _uuid.v4(),
          kind: ReviewKind.alreadyReleased,
          scanText: raw,
          scannedAt: scannedAt,
          posterNumber: number,
          earlierReleaseAt: earlier.timestampPulled,
          earlierReleaseBadge: earlier.releasedToBadge,
        ),
      );
      if (!saved) {
        return _error(number);
      }
      return ScanOutcome(
        ScanOutcomeKind.reviewAlreadyReleased,
        '$number was already released: added to review',
        posterNumber: number,
      );
    }

    final PosterRequest? released = await _target.releaseUnqueued(
      number,
      badge: badge,
      orderId: poster.orderId,
      posterTitle: poster.title,
      scannedAt: scannedAt,
    );
    if (released == null) {
      return _error(number);
    }
    _clearBadge();
    return ScanOutcome(
      ScanOutcomeKind.releasedUnqueued,
      '$number released (not in queue)',
      posterNumber: number,
    );
  }

  Future<ScanOutcome> _handlePull(PosterRequest request) async {
    final DateTime now = _now();
    final List<PosterRequest> queued = _target.findQueuedMatches(
      request.posterNumber,
      orderId: request.orderId,
    );
    if (!queued.any((PosterRequest r) => r.uniqueId == request.uniqueId)) {
      // A double tap, or a scan that got there first: the row is stale.
      return ScanOutcome(
        ScanOutcomeKind.alreadyHandled,
        '${request.posterNumber} was already released',
        posterNumber: request.posterNumber,
      );
    }
    _expireIfStale(now);
    final String? badge = _waitingBadge;
    final List<PosterRequest> others = queued
        .where((PosterRequest r) => r.uniqueId != request.uniqueId)
        .toList();
    return _releaseAll(
      <PosterRequest>[request, ...others],
      badge: badge ?? kPullNoBadgeMessage,
      clearsBadge: badge != null,
      now: now,
      verb: 'marked as pulled',
    );
  }

  /// Release every request in [records] to [badge], one record each
  ///
  /// Clears the waiting badge when [clearsBadge] and at least one was released.
  Future<ScanOutcome> _releaseAll(
    List<PosterRequest> records, {
    required String badge,
    required bool clearsBadge,
    required DateTime now,
    required String verb,
    String? orderId,
    String? posterTitle,
  }) async {
    final String number = records.first.posterNumber;
    int released = 0;
    for (final PosterRequest record in records) {
      final PosterRequest? done = await _target.release(
        record,
        badge: badge,
        orderId: orderId,
        posterTitle: posterTitle,
        now: now,
      );
      if (done != null) {
        released++;
      }
    }
    if (released > 0 && clearsBadge) {
      _clearBadge();
    }
    if (released < records.length) {
      return _error(number);
    }
    final String count = released == 1 ? '' : ' ($released requests)';
    return ScanOutcome(ScanOutcomeKind.released, '$number $verb$count', posterNumber: number);
  }

  ScanOutcome _error(String posterNumber) {
    return ScanOutcome(
      ScanOutcomeKind.error,
      'Error releasing $posterNumber',
      posterNumber: posterNumber,
    );
  }

  void _setBadge(String badge, DateTime at) {
    _waitingBadge = badge;
    _badgeSince = at;
    _state = ScanState.badgeWaiting;
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(kBadgeTimeout, () {
      _serial(() => _timeOut(at));
    });
    _notify();
  }

  void _clearBadge() {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _waitingBadge = null;
    _badgeSince = null;
    _state = ScanState.idle;
    _notify();
  }

  /// A badge older than the timeout (the timer may not have run, for example
  /// while the app was suspended) times out before the next scan is handled.
  void _expireIfStale(DateTime now) {
    final DateTime? since = _badgeSince;
    if (since != null && now.difference(since) > kBadgeTimeout) {
      final String badge = _waitingBadge!;
      _clearBadge();
      unawaited(_recordTimeout(badge, since));
    }
  }

  /// Time out the badge scanned at [scannedAt], if it is still the one waiting
  Future<ScanOutcome> _timeOut(DateTime scannedAt) async {
    final String? badge = _waitingBadge;
    final DateTime? since = _badgeSince;
    if (badge == null || since == null || since != scannedAt) {
      return const ScanOutcome(ScanOutcomeKind.badgeTimedOut, 'No badge waiting');
    }
    _clearBadge();
    return _recordTimeout(badge, since);
  }

  Future<ScanOutcome> _recordTimeout(String badge, DateTime since) async {
    await _target.addReviewItem(
      ReviewItem(id: _uuid.v4(), kind: ReviewKind.badgeTimedOut, scanText: badge, scannedAt: since),
    );
    final ScanOutcome outcome = ScanOutcome(
      ScanOutcomeKind.badgeTimedOut,
      'Badge timed out: ${shortenScanText(badge)}, added to review',
    );
    if (!_disposed) {
      onTimeout?.call(outcome);
    }
    return outcome;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    // A badge still waiting goes to review as timed out. This runs through the
    // same serial queue as scans, PULLs and timeouts, after any step already in
    // flight or queued: if one of those released or timed out the badge, there
    // is nothing left to record, so the badge is never both released and filed,
    // nor filed twice.
    unawaited(
      _serial(() async {
        final String? badge = _waitingBadge;
        final DateTime? since = _badgeSince;
        if (badge == null || since == null) {
          return const ScanOutcome(ScanOutcomeKind.badgeTimedOut, 'No badge waiting');
        }
        _waitingBadge = null;
        _badgeSince = null;
        _state = ScanState.idle;
        return _recordTimeout(badge, since);
      }).then((_) {}, onError: (Object e) => debugPrint('Error recording badge on dispose: $e')),
    );
    super.dispose();
  }
}
