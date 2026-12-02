import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/providers/back_office_provider.dart';

import '../helpers/hive_test_helper.dart';

/// Build a Characteristic A payload, as BleServerService hands it on.
Map<String, dynamic> requestMessage(String uniqueId, String posterNumber, DateTime sent) {
  return <String, dynamic>{
    'uniqueId': uniqueId,
    'posterNumber': posterNumber,
    'timestampSent': sent.toIso8601String(),
  };
}

void main() {
  late HiveTestEnvironment hive;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
  });

  tearDown(() async {
    await hive.dispose();
  });

  group('BackOfficeProvider active queue persistence', () {
    test('a received request survives a new provider and a Hive restart', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );

      expect(provider.activeQueue.map((PosterRequest r) => r.uniqueId), <String>['id-1']);
      expect(hive.persistenceService.getQueuedRequest('id-1')?.posterNumber, 'A457');

      // A new provider over the same storage loads the queue.
      final BackOfficeProvider rebuilt = BackOfficeProvider(hive.persistenceService);
      expect(rebuilt.activeQueue.map((PosterRequest r) => r.uniqueId), <String>['id-1']);
      provider.dispose();
      rebuilt.dispose();

      // A real restart: close Hive and reopen it from the same directory.
      await hive.restart();
      final BackOfficeProvider afterRestart = BackOfficeProvider(hive.persistenceService);
      expect(afterRestart.activeQueue, hasLength(1));
      final PosterRequest restored = afterRestart.activeQueue.single;
      expect(restored.uniqueId, 'id-1');
      expect(restored.posterNumber, 'A457');
      expect(restored.timestampSent, DateTime.utc(2026, 12, 2, 9));
      afterRestart.dispose();
    });

    test('fulfilling a request removes it from the stored queue and stores it fulfilled', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );

      int notifications = 0;
      provider.addListener(() => notifications++);

      final bool ok = await provider.fulfillRequest(provider.activeQueue.single);

      expect(ok, isTrue);
      expect(provider.activeQueue, isEmpty);
      expect(hive.persistenceService.getQueuedRequest('id-1'), isNull);
      expect(hive.persistenceService.getQueuedCount(), 0);
      final PosterRequest? fulfilled = hive.persistenceService.getFulfilledRequest('id-1');
      expect(fulfilled?.status, RequestStatus.fulfilled);
      expect(fulfilled?.timestampPulled, isNotNull);
      expect(notifications, greaterThan(0));

      final BackOfficeProvider rebuilt = BackOfficeProvider(hive.persistenceService);
      expect(rebuilt.activeQueue, isEmpty);
      expect(rebuilt.getFulfilledRequests().map((PosterRequest r) => r.uniqueId), <String>['id-1']);
      provider.dispose();

      await hive.restart();
      final BackOfficeProvider afterRestart = BackOfficeProvider(hive.persistenceService);
      expect(afterRestart.activeQueue, isEmpty);
      expect(hive.persistenceService.getFulfilledRequest('id-1')?.status, RequestStatus.fulfilled);
      rebuilt.dispose();
      afterRestart.dispose();
    });

    test('a duplicate uniqueId is stored once', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      final Map<String, dynamic> message = requestMessage(
        'id-1',
        'A457',
        DateTime.utc(2026, 12, 2, 9),
      );

      await provider.handleIncomingRequest(message);
      await provider.handleIncomingRequest(message);

      expect(provider.activeQueue, hasLength(1));
      expect(hive.persistenceService.getQueuedCount(), 1);

      // Still a duplicate after the queue is reloaded from storage.
      final BackOfficeProvider rebuilt = BackOfficeProvider(hive.persistenceService);
      await rebuilt.handleIncomingRequest(message);
      expect(rebuilt.activeQueue, hasLength(1));
      expect(hive.persistenceService.getQueuedCount(), 1);
      provider.dispose();
      rebuilt.dispose();
    });

    test('the reloaded queue is ordered by timestampSent, oldest first', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.handleIncomingRequest(
        requestMessage('late', 'C3', DateTime.utc(2026, 12, 2, 11)),
      );
      await provider.handleIncomingRequest(
        requestMessage('early', 'A1', DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.handleIncomingRequest(
        requestMessage('middle', 'B2', DateTime.utc(2026, 12, 2, 10)),
      );
      provider.dispose();

      await hive.restart();
      final BackOfficeProvider afterRestart = BackOfficeProvider(hive.persistenceService);
      expect(afterRestart.activeQueue.map((PosterRequest r) => r.uniqueId), <String>[
        'early',
        'middle',
        'late',
      ]);
      afterRestart.dispose();
    });

    test('the testing helpers keep the stored queue in step', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      final PosterRequest request = PosterRequest(
        uniqueId: 'id-1',
        posterNumber: 'A457',
        status: RequestStatus.sent,
        timestampSent: DateTime.utc(2026, 12, 2, 9),
        isSynced: true,
      );

      await provider.addRequestToQueue(request);
      expect(hive.persistenceService.getQueuedCount(), 1);

      await provider.removeRequestFromQueue('id-1');
      expect(hive.persistenceService.getQueuedCount(), 0);
      expect(provider.activeQueue, isEmpty);
      provider.dispose();
    });

    test('the provider still notifies when the fulfilled box changes', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      int notifications = 0;
      provider.addListener(() => notifications++);

      await hive.persistenceService.saveFulfilledRequest(
        PosterRequest(
          uniqueId: 'id-9',
          posterNumber: 'Z9',
          status: RequestStatus.fulfilled,
          timestampSent: DateTime.utc(2026, 12, 2, 9),
          timestampPulled: DateTime.utc(2026, 12, 2, 9, 5),
        ),
      );
      // Box change events are delivered asynchronously.
      await Future<void>.delayed(Duration.zero);

      expect(notifications, greaterThan(0));
      provider.dispose();
    });
  });

  group('BackOfficeProvider Clear All', () {
    test('clears the fulfilled records and the review list, also after a restart', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.fulfillRequest(provider.activeQueue.single, badge: 'BADGE-ADA');
      await provider.releaseUnqueued('T5B-SPCA-9', badge: 'BADGE-GRACE', orderId: '006RSNA26');
      await provider.addReviewItem(
        ReviewItem(
          id: 'r-1',
          kind: ReviewKind.alreadyReleased,
          scanText: '006RSNA26_T5B-SPCA-9',
          scannedAt: DateTime.utc(2026, 12, 2, 10),
          posterNumber: 'T5B-SPCA-9',
        ),
      );
      await provider.addReviewItem(
        ReviewItem(
          id: 'r-2',
          kind: ReviewKind.badgeTimedOut,
          scanText: 'BADGE-HOPPER',
          scannedAt: DateTime.utc(2026, 12, 2, 10, 5),
        ),
      );
      expect(provider.getFulfilledCount(), 2);
      expect(provider.reviewCount, 2);

      int notifications = 0;
      provider.addListener(() => notifications++);
      final bool ok = await provider.clearAllFulfilledRequests();

      expect(ok, isTrue);
      expect(notifications, greaterThan(0));
      expect(provider.getFulfilledCount(), 0);
      expect(provider.getFulfilledRequests(), isEmpty);
      expect(provider.reviewCount, 0);
      expect(provider.reviewItems, isEmpty);
      provider.dispose();

      await hive.restart();
      final BackOfficeProvider afterRestart = BackOfficeProvider(hive.persistenceService);
      expect(afterRestart.getFulfilledCount(), 0);
      expect(afterRestart.reviewCount, 0);
      expect(afterRestart.reviewItems, isEmpty);
      afterRestart.dispose();
    });

    test('a review list that cannot be cleared leaves the fulfilled records', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.releaseUnqueued('T5B-SPCA-9', badge: 'BADGE-GRACE', orderId: '006RSNA26');
      expect(provider.getFulfilledCount(), 1);

      // A closed box makes the review-list clear throw.
      await Hive.box<ReviewItem>('needs_review').close();

      int notifications = 0;
      provider.addListener(() => notifications++);
      expect(await provider.clearAllFulfilledRequests(), isFalse);

      expect(provider.getFulfilledCount(), 1);
      expect(notifications, greaterThan(0));
      provider.dispose();
    });

    test('clears the review list when there are no fulfilled records', () async {
      final BackOfficeProvider provider = BackOfficeProvider(hive.persistenceService);
      await provider.addReviewItem(
        ReviewItem(
          id: 'r-1',
          kind: ReviewKind.posterWithoutBadge,
          scanText: '006RSNA26_T5B-SPCA-9',
          scannedAt: DateTime.utc(2026, 12, 2, 10),
        ),
      );

      expect(await provider.clearAllFulfilledRequests(), isTrue);
      expect(provider.reviewCount, 0);
      provider.dispose();
    });
  });
}
