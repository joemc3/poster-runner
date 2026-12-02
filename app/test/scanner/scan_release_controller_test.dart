import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/scanner/scan_release_controller.dart';

import '../helpers/hive_test_helper.dart';
import 'fake_scan_release_target.dart';

const String badge1 = 'BADGE-ADA-1';
const String badge2 = 'https://example.org/badge?id=2';
const String posterA = '006RSNA26_T5B-SPCA-9';
const String numberA = 'T5B-SPCA-9';

Map<String, dynamic> requestMessage(String uniqueId, String posterNumber, DateTime sent) {
  return <String, dynamic>{
    'uniqueId': uniqueId,
    'posterNumber': posterNumber,
    'timestampSent': sent.toIso8601String(),
  };
}

void main() {
  group('over the real provider and Hive', () {
    late HiveTestEnvironment hive;
    late BackOfficeProvider provider;
    late ScanReleaseController controller;
    late DateTime clockNow;

    setUp(() async {
      hive = await HiveTestEnvironment.create();
      provider = BackOfficeProvider(hive.persistenceService);
      clockNow = DateTime.utc(2026, 12, 2, 9, 30);
      controller = ScanReleaseController(provider, now: () => clockNow);
    });

    tearDown(() async {
      controller.dispose();
      // dispose records a waiting badge to review without awaiting; let it land
      await Future<void>.delayed(const Duration(milliseconds: 50));
      provider.dispose();
      await hive.dispose();
    });

    test('a badge then a queued poster releases it to the badge', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', numberA, DateTime.utc(2026, 12, 2, 9)),
      );

      final ScanOutcome first = await controller.onScan(badge1);
      expect(first.kind, ScanOutcomeKind.badgeAccepted);
      expect(controller.state, ScanState.badgeWaiting);
      expect(controller.waitingBadge, badge1);

      final ScanOutcome second = await controller.onScan(posterA);
      expect(second.kind, ScanOutcomeKind.released);
      expect(second.posterNumber, numberA);
      expect(controller.state, ScanState.idle);
      expect(controller.waitingBadge, isNull);
      expect(provider.activeQueue, isEmpty);

      final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
      expect(stored?.status, RequestStatus.fulfilled);
      expect(stored?.releasedToBadge, badge1);
      expect(stored?.orderId, '006RSNA26');
      expect(stored?.source, RequestSource.frontDesk);
      expect(stored?.timestampPulled, clockNow);
      expect(provider.reviewCount, 0);
    });

    test('a poster with no badge waiting goes to review and is not released', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', numberA, DateTime.utc(2026, 12, 2, 9)),
      );

      final ScanOutcome outcome = await controller.onScan(posterA);

      expect(outcome.kind, ScanOutcomeKind.reviewPosterWithoutBadge);
      expect(provider.activeQueue.single.uniqueId, 'id-1');
      expect(provider.getFulfilledCount(), 0);
      final ReviewItem item = provider.reviewItems.single;
      expect(item.kind, ReviewKind.posterWithoutBadge);
      expect(item.scanText, posterA);
      expect(item.scannedAt, clockNow);
      expect(item.posterNumber, numberA);
    });

    test('a poster already released goes to review with the earlier release', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', numberA, DateTime.utc(2026, 12, 2, 9)),
      );
      await controller.onScan(badge1);
      await controller.onScan(posterA);
      final DateTime firstRelease = clockNow;

      clockNow = clockNow.add(const Duration(minutes: 5));
      await controller.onScan(badge2);
      final ScanOutcome outcome = await controller.onScan(posterA);

      expect(outcome.kind, ScanOutcomeKind.reviewAlreadyReleased);
      expect(provider.getFulfilledCount(), 1);
      final ReviewItem item = provider.reviewItems.single;
      expect(item.kind, ReviewKind.alreadyReleased);
      expect(item.earlierReleaseAt, firstRelease);
      expect(item.earlierReleaseBadge, badge1);
      // Nothing was released, so the second badge is still waiting.
      expect(controller.waitingBadge, badge2);
    });

    test('one scan releases every pending request with that poster number', () async {
      await provider.handleIncomingRequest(
        requestMessage('newer', numberA, DateTime.utc(2026, 12, 2, 9, 10)),
      );
      await provider.handleIncomingRequest(
        requestMessage('older', numberA, DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.handleIncomingRequest(
        requestMessage('other', 'B211', DateTime.utc(2026, 12, 2, 9, 5)),
      );

      await controller.onScan(badge1);
      final ScanOutcome outcome = await controller.onScan(posterA);

      expect(outcome.kind, ScanOutcomeKind.released);
      expect(hive.persistenceService.getFulfilledRequest('older')?.releasedToBadge, badge1);
      expect(hive.persistenceService.getFulfilledRequest('newer')?.releasedToBadge, badge1);
      expect(provider.activeQueue.single.uniqueId, 'other');
      expect(provider.findQueuedMatches(numberA), isEmpty);
      expect(provider.reviewCount, 0);
      expect(controller.state, ScanState.idle);
    });

    test('PULL on a row releases every pending request with that poster number', () async {
      await provider.handleIncomingRequest(
        requestMessage('older', 'B211', DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.handleIncomingRequest(
        requestMessage('newer', 'B211', DateTime.utc(2026, 12, 2, 9, 10)),
      );

      final PosterRequest newer = provider.activeQueue.last;
      final ScanOutcome outcome = await controller.pullPressed(newer);

      expect(outcome.kind, ScanOutcomeKind.released);
      expect(provider.activeQueue, isEmpty);
      expect(
        hive.persistenceService.getFulfilledRequest('older')?.releasedToBadge,
        kPullNoBadgeMessage,
      );
      expect(
        hive.persistenceService.getFulfilledRequest('newer')?.releasedToBadge,
        kPullNoBadgeMessage,
      );
    });

    test('PULL with a badge releases all matching requests to that badge', () async {
      await provider.handleIncomingRequest(
        requestMessage('older', 'B211', DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.handleIncomingRequest(
        requestMessage('newer', 'B211', DateTime.utc(2026, 12, 2, 9, 10)),
      );
      await controller.onScan(badge1);

      await controller.pullPressed(provider.activeQueue.first);

      expect(provider.activeQueue, isEmpty);
      expect(hive.persistenceService.getFulfilledRequest('older')?.releasedToBadge, badge1);
      expect(hive.persistenceService.getFulfilledRequest('newer')?.releasedToBadge, badge1);
      expect(controller.waitingBadge, isNull);
    });

    test('a second badge replaces the first', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', numberA, DateTime.utc(2026, 12, 2, 9)),
      );

      await controller.onScan(badge1);
      final ScanOutcome replaced = await controller.onScan(badge2);
      expect(replaced.kind, ScanOutcomeKind.badgeReplaced);
      expect(controller.waitingBadge, badge2);

      await controller.onScan(posterA);
      expect(hive.persistenceService.getFulfilledRequest('id-1')?.releasedToBadge, badge2);
    });

    test('a poster not in the queue is released as a scan record', () async {
      await controller.onScan(badge1);
      final ScanOutcome outcome = await controller.onScan(posterA);

      expect(outcome.kind, ScanOutcomeKind.releasedUnqueued);
      expect(controller.state, ScanState.idle);
      final PosterRequest record = provider.getFulfilledRequests().single;
      expect(record.posterNumber, numberA);
      expect(record.orderId, '006RSNA26');
      expect(record.source, RequestSource.scan);
      expect(record.releasedToBadge, badge1);
      expect(record.timestampSent, clockNow);
    });

    test('PULL with no badge releases with the fixed message', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'B211', DateTime.utc(2026, 12, 2, 9)),
      );

      final ScanOutcome outcome = await controller.pullPressed(provider.activeQueue.single);

      expect(outcome.kind, ScanOutcomeKind.released);
      expect(provider.activeQueue, isEmpty);
      final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
      expect(stored?.status, RequestStatus.fulfilled);
      expect(stored?.releasedToBadge, kPullNoBadgeMessage);
      expect(controller.state, ScanState.idle);
    });

    test('PULL with a badge waiting releases with that badge and clears it', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'B211', DateTime.utc(2026, 12, 2, 9)),
      );
      await controller.onScan(badge1);

      final ScanOutcome outcome = await controller.pullPressed(provider.activeQueue.single);

      expect(outcome.kind, ScanOutcomeKind.released);
      expect(hive.persistenceService.getFulfilledRequest('id-1')?.releasedToBadge, badge1);
      expect(controller.state, ScanState.idle);
      expect(controller.waitingBadge, isNull);
    });
    test('PULL twice on the same row releases once and keeps the badge', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'B211', DateTime.utc(2026, 12, 2, 9)),
      );
      await controller.onScan(badge1);
      final PosterRequest row = provider.activeQueue.single;

      final Future<ScanOutcome> firstTap = controller.pullPressed(row);
      final Future<ScanOutcome> secondTap = controller.pullPressed(row);
      final ScanOutcome first = await firstTap;
      final ScanOutcome second = await secondTap;

      expect(first.kind, ScanOutcomeKind.released);
      expect(second.kind, ScanOutcomeKind.alreadyHandled);
      expect(second.isProblem, isFalse);
      expect(provider.getFulfilledCount(), 1);
      final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
      expect(stored?.releasedToBadge, badge1);
      expect(provider.reviewCount, 0);
    });

    test('a scan that beats a PULL tap leaves the stale PULL a no-op', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', numberA, DateTime.utc(2026, 12, 2, 9)),
      );
      final PosterRequest row = provider.activeQueue.single;
      await controller.onScan(badge1);
      await controller.onScan(posterA);
      await controller.onScan(badge2);

      final ScanOutcome outcome = await controller.pullPressed(row);

      expect(outcome.kind, ScanOutcomeKind.alreadyHandled);
      expect(hive.persistenceService.getFulfilledRequest('id-1')?.releasedToBadge, badge1);
      expect(controller.waitingBadge, badge2);
    });
  });

  group('badge timeout (fake time)', () {
    late FakeScanReleaseTarget target;
    final DateTime start = DateTime.utc(2026, 12, 2, 9);

    setUp(() {
      target = FakeScanReleaseTarget();
    });

    test('a badge with no poster within 60 seconds times out to review', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );
        final List<ScanOutcome> timeouts = <ScanOutcome>[];
        controller.onTimeout = timeouts.add;
        int notifications = 0;
        controller.addListener(() => notifications++);

        controller.onScan(badge1);
        async.flushMicrotasks();
        expect(controller.state, ScanState.badgeWaiting);

        async.elapse(kBadgeTimeout - const Duration(seconds: 1));
        expect(controller.state, ScanState.badgeWaiting);
        expect(target.reviews, isEmpty);

        async.elapse(const Duration(seconds: 1));
        expect(controller.state, ScanState.idle);
        expect(controller.waitingBadge, isNull);
        final ReviewItem item = target.reviews.single;
        expect(item.kind, ReviewKind.badgeTimedOut);
        expect(item.scanText, badge1);
        expect(item.scannedAt, start);
        expect(timeouts.single.kind, ScanOutcomeKind.badgeTimedOut);
        expect(notifications, 2);
        controller.dispose();
      });
    });

    test('a poster just under 60 seconds after the badge still releases', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );
        target.queue.add(
          PosterRequest(
            uniqueId: 'id-1',
            posterNumber: numberA,
            timestampSent: start.subtract(const Duration(minutes: 1)),
            status: RequestStatus.sent,
            isSynced: true,
          ),
        );

        controller.onScan(badge1);
        async.elapse(kBadgeTimeout - const Duration(milliseconds: 100));
        ScanOutcome? outcome;
        controller.onScan(posterA).then((ScanOutcome o) => outcome = o);
        async.flushMicrotasks();

        expect(outcome?.kind, ScanOutcomeKind.released);
        expect(target.fulfilled.single.releasedToBadge, badge1);

        async.elapse(const Duration(minutes: 2));
        expect(target.reviews, isEmpty);
        expect(controller.state, ScanState.idle);
        controller.dispose();
      });
    });

    test('a second badge restarts the timeout', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );

        controller.onScan(badge1);
        async.elapse(const Duration(seconds: 40));
        controller.onScan(badge2);
        async.elapse(const Duration(seconds: 40));
        expect(controller.waitingBadge, badge2);
        expect(target.reviews, isEmpty);

        async.elapse(const Duration(seconds: 20));
        expect(controller.state, ScanState.idle);
        expect(target.reviews.single.scanText, badge2);
        controller.dispose();
      });
    });

    test('an already-released scan keeps the badge waiting and its timeout running', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );
        target.fulfilled.add(
          PosterRequest(
            uniqueId: 'old',
            posterNumber: numberA,
            timestampSent: start.subtract(const Duration(hours: 1)),
            timestampPulled: start.subtract(const Duration(minutes: 30)),
            status: RequestStatus.fulfilled,
            isSynced: true,
            releasedToBadge: 'EARLIER-BADGE',
          ),
        );

        controller.onScan(badge1);
        async.elapse(const Duration(seconds: 30));
        controller.onScan(posterA);
        async.flushMicrotasks();
        expect(target.reviews.single.kind, ReviewKind.alreadyReleased);
        expect(target.reviews.single.earlierReleaseBadge, 'EARLIER-BADGE');
        expect(target.fulfilled, hasLength(1));
        expect(controller.waitingBadge, badge1);

        async.elapse(const Duration(seconds: 30));
        expect(controller.state, ScanState.idle);
        expect(target.reviews.last.kind, ReviewKind.badgeTimedOut);
        controller.dispose();
      });
    });

    test('dispose records a waiting badge to review once and cancels the timeout', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );
        final List<ScanOutcome> timeouts = <ScanOutcome>[];
        controller.onTimeout = timeouts.add;
        controller.onScan(badge1);
        async.elapse(const Duration(seconds: 10));
        controller.dispose();
        async.flushMicrotasks();
        final ReviewItem item = target.reviews.single;
        expect(item.kind, ReviewKind.badgeTimedOut);
        expect(item.scanText, badge1);
        expect(item.scannedAt, start);
        // No SnackBar callback after dispose
        expect(timeouts, isEmpty);

        async.elapse(const Duration(minutes: 2));
        expect(target.reviews, hasLength(1));
      });
    });

    test('dispose while a poster scan is in flight does not also file the badge', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(
          target,
          now: () => start.add(async.elapsed),
        );
        controller.onScan(badge1);
        async.flushMicrotasks();
        // The poster scan is queued, then Back Office closes before it runs.
        controller.onScan(posterA);
        controller.dispose();
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 2));
        expect(target.fulfilled.single.releasedToBadge, badge1);
        expect(target.reviews, isEmpty);
      });
    });

    test('dispose with no badge waiting records nothing', () {
      fakeAsync((FakeAsync async) {
        final ScanReleaseController controller = ScanReleaseController(target);
        controller.dispose();
        async.elapse(const Duration(minutes: 2));
        expect(target.reviews, isEmpty);
      });
    });
  });
}
