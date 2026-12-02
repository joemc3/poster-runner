import 'package:flutter_test/flutter_test.dart';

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

const String badgeText = 'BEGIN:VCARD;FN:Ada Lovelace;EMAIL:ada@example.org;END:VCARD';

void main() {
  late HiveTestEnvironment hive;
  late BackOfficeProvider provider;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    provider = BackOfficeProvider(hive.persistenceService);
  });

  tearDown(() async {
    provider.dispose();
    await hive.dispose();
  });

  group('shared release step', () {
    test('PULL releases through the release step with badge and source', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );
      expect(provider.activeQueue.single.source, RequestSource.frontDesk);

      final bool ok = await provider.fulfillRequest(provider.activeQueue.single, badge: 'BADGE-1');

      expect(ok, isTrue);
      expect(provider.activeQueue, isEmpty);
      expect(hive.persistenceService.getQueuedRequest('id-1'), isNull);
      final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
      expect(stored?.status, RequestStatus.fulfilled);
      expect(stored?.releasedToBadge, 'BADGE-1');
      expect(stored?.source, RequestSource.frontDesk);
      expect(stored?.isSynced, isFalse);
      expect(stored?.timestampPulled, isNotNull);
    });

    test('a scan of a queued poster releases it through the same step', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );
      int notifications = 0;
      provider.addListener(() => notifications++);

      final PosterRequest match = provider.findQueuedMatch('A457')!;
      final DateTime releasedAt = DateTime.utc(2026, 12, 2, 9, 30);
      final PosterRequest? released = await provider.release(
        match,
        badge: badgeText,
        orderId: 'ORDER-77',
        posterTitle: 'Graphene at scale',
        now: releasedAt,
      );

      expect(released, isNotNull);
      expect(notifications, greaterThan(0));
      expect(provider.activeQueue, isEmpty);
      expect(hive.persistenceService.getQueuedCount(), 0);
      final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
      expect(stored, released);
      expect(stored?.uniqueId, 'id-1');
      expect(stored?.posterNumber, 'A457');
      expect(stored?.timestampSent, DateTime.utc(2026, 12, 2, 9));
      expect(stored?.timestampPulled, releasedAt);
      expect(stored?.status, RequestStatus.fulfilled);
      expect(stored?.releasedToBadge, badgeText);
      expect(stored?.orderId, 'ORDER-77');
      expect(stored?.posterTitle, 'Graphene at scale');
      expect(stored?.source, RequestSource.frontDesk);
    });

    test('a poster not in the queue is released as a new scan record', () async {
      final DateTime scannedAt = DateTime.utc(2026, 12, 2, 10, 15);

      final PosterRequest? released = await provider.releaseUnqueued(
        ' c003 ',
        badge: 'BADGE-2',
        orderId: 'ORDER-9',
        posterTitle: 'Late poster',
        scannedAt: scannedAt,
      );

      expect(released, isNotNull);
      expect(released!.uniqueId, matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(released.posterNumber, 'C003');
      expect(released.timestampSent, scannedAt);
      expect(released.source, RequestSource.scan);
      expect(released.status, RequestStatus.fulfilled);
      expect(released.releasedToBadge, 'BADGE-2');
      expect(released.orderId, 'ORDER-9');
      expect(released.posterTitle, 'Late poster');
      expect(hive.persistenceService.getFulfilledRequest(released.uniqueId), released);
      expect(provider.activeQueue, isEmpty);

      final PosterRequest? second = await provider.releaseUnqueued('C003', badge: 'BADGE-3');
      expect(second!.uniqueId, isNot(released.uniqueId));
    });
  });

  group('findQueuedMatch', () {
    test('two queued requests for one poster number match the oldest', () async {
      await provider.handleIncomingRequest(
        requestMessage('newer', 'A457', DateTime.utc(2026, 12, 2, 11)),
      );
      await provider.handleIncomingRequest(
        requestMessage('older', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );

      expect(provider.findQueuedMatch('A457')?.uniqueId, 'older');
    });

    test('an order ID match is preferred when a queued request has one', () async {
      await provider.handleIncomingRequest(
        requestMessage('older', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );
      await provider.addRequestToQueue(
        PosterRequest(
          uniqueId: 'with-order',
          posterNumber: 'A457',
          timestampSent: DateTime.utc(2026, 12, 2, 11),
          status: RequestStatus.sent,
          isSynced: true,
          orderId: 'ORDER-77',
          source: RequestSource.frontDesk,
        ),
      );

      expect(provider.findQueuedMatch('A457', orderId: 'ORDER-77')?.uniqueId, 'with-order');
      // An order ID nobody has falls back to the poster number, oldest first.
      expect(provider.findQueuedMatch('A457', orderId: 'ORDER-00')?.uniqueId, 'older');
    });

    test('a poster-number fallback skips requests with a different order ID', () async {
      await provider.addRequestToQueue(
        PosterRequest(
          uniqueId: 'other-order',
          posterNumber: 'A457',
          timestampSent: DateTime.utc(2026, 12, 2, 8),
          status: RequestStatus.sent,
          isSynced: true,
          orderId: 'ORDER-11',
          source: RequestSource.frontDesk,
        ),
      );
      await provider.handleIncomingRequest(
        requestMessage('no-order', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );

      // ORDER-22 has no queued request: the fallback matches on poster number,
      // but never the request that belongs to ORDER-11.
      expect(provider.findQueuedMatch('A457', orderId: 'ORDER-22')?.uniqueId, 'no-order');
      expect(
        provider
            .findQueuedMatches('A457', orderId: 'ORDER-22')
            .map((PosterRequest r) => r.uniqueId),
        <String>['no-order'],
      );
      // Without an order ID both match, oldest first.
      expect(provider.findQueuedMatches('A457').map((PosterRequest r) => r.uniqueId), <String>[
        'other-order',
        'no-order',
      ]);
      expect(
        provider
            .findQueuedMatches('A457', orderId: 'ORDER-11')
            .map((PosterRequest r) => r.uniqueId),
        <String>['other-order'],
      );
    });

    test('findEarlierRelease skips a release with a different order ID', () async {
      await provider.releaseUnqueued('A457', badge: 'BADGE-1', orderId: 'ORDER-11');

      expect(provider.findEarlierRelease('A457', orderId: 'ORDER-22'), isNull);
      expect(provider.findEarlierRelease('A457', orderId: 'ORDER-11')?.releasedToBadge, 'BADGE-1');
      expect(provider.findEarlierRelease('A457')?.releasedToBadge, 'BADGE-1');
    });

    test('two posters on one order match only their own poster number', () async {
      for (final String number in <String>['T5B-SPCA-9', 'T5B-SPCA-10']) {
        await provider.addRequestToQueue(
          PosterRequest(
            uniqueId: 'queued-$number',
            posterNumber: number,
            timestampSent: DateTime.utc(2026, 12, 2, 9),
            status: RequestStatus.sent,
            isSynced: true,
            orderId: '006RSNA26',
            source: RequestSource.frontDesk,
          ),
        );
      }

      expect(
        provider
            .findQueuedMatches('T5B-SPCA-10', orderId: '006RSNA26')
            .map((PosterRequest r) => r.uniqueId),
        <String>['queued-T5B-SPCA-10'],
      );

      await provider.release(provider.findQueuedMatch('T5B-SPCA-9')!, badge: 'BADGE-1');

      expect(provider.findEarlierRelease('T5B-SPCA-10', orderId: '006RSNA26'), isNull);
      expect(
        provider.findEarlierRelease('T5B-SPCA-9', orderId: '006RSNA26')?.releasedToBadge,
        'BADGE-1',
      );
      expect(
        provider
            .findQueuedMatches('T5B-SPCA-10', orderId: '006RSNA26')
            .map((PosterRequest r) => r.uniqueId),
        <String>['queued-T5B-SPCA-10'],
      );
    });

    test('poster numbers are normalized', () async {
      await provider.handleIncomingRequest(
        requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9)),
      );

      expect(provider.findQueuedMatch(' a457 ')?.uniqueId, 'id-1');
      expect(provider.findQueuedMatch('A458'), isNull);
    });
  });

  test('a queued entry already in fulfilled storage is not loaded into the queue', () async {
    final PosterRequest queued = PosterRequest(
      uniqueId: 'half-done',
      posterNumber: 'A457',
      timestampSent: DateTime.utc(2026, 12, 2, 9),
      status: RequestStatus.sent,
      isSynced: true,
      source: RequestSource.frontDesk,
    );
    // A release whose fulfilled save landed but whose queue removal did not
    await hive.persistenceService.saveQueuedRequest(queued);
    await hive.persistenceService.saveFulfilledRequest(
      queued.copyWith(
        status: RequestStatus.fulfilled,
        timestampPulled: DateTime.utc(2026, 12, 2, 9, 30),
        releasedToBadge: 'BADGE-1',
      ),
    );
    await hive.persistenceService.saveQueuedRequest(
      PosterRequest(
        uniqueId: 'still-queued',
        posterNumber: 'B211',
        timestampSent: DateTime.utc(2026, 12, 2, 10),
        status: RequestStatus.sent,
        isSynced: true,
        source: RequestSource.frontDesk,
      ),
    );
    provider.dispose();

    await hive.restart();
    provider = BackOfficeProvider(hive.persistenceService);

    expect(provider.activeQueue.map((PosterRequest r) => r.uniqueId), <String>['still-queued']);
    expect(provider.findEarlierRelease('A457')?.releasedToBadge, 'BADGE-1');

    // The stale entry is also deleted from the box, so clearing the fulfilled
    // log cannot bring it back as pending.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(hive.persistenceService.getQueuedRequest('half-done'), isNull);
    await provider.clearAllFulfilledRequests();
    provider.dispose();
    await hive.restart();
    provider = BackOfficeProvider(hive.persistenceService);
    expect(provider.activeQueue.map((PosterRequest r) => r.uniqueId), <String>['still-queued']);
  });

  test('findEarlierRelease returns the latest release with its badge and time', () async {
    await provider.releaseUnqueued(
      'A457',
      badge: 'BADGE-FIRST',
      scannedAt: DateTime.utc(2026, 12, 2, 9),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final PosterRequest? latest = await provider.releaseUnqueued(
      'A457',
      badge: 'BADGE-LATEST',
      scannedAt: DateTime.utc(2026, 12, 2, 10),
    );

    final PosterRequest? earlier = provider.findEarlierRelease(' a457 ');
    expect(earlier?.uniqueId, latest!.uniqueId);
    expect(earlier?.releasedToBadge, 'BADGE-LATEST');
    expect(earlier?.timestampPulled, latest.timestampPulled);
    expect(provider.findEarlierRelease('B211'), isNull);
  });

  test('badge text is not in the full queue state sent over Bluetooth', () async {
    await provider.handleIncomingRequest(
      requestMessage('queued', 'B211', DateTime.utc(2026, 12, 2, 9)),
    );
    await provider.handleIncomingRequest(
      requestMessage('id-1', 'A457', DateTime.utc(2026, 12, 2, 9, 5)),
    );
    await provider.release(
      provider.findQueuedMatch('A457')!,
      badge: badgeText,
      orderId: 'ORDER-77',
      posterTitle: 'Graphene at scale',
    );
    await provider.releaseUnqueued('C003', badge: badgeText);

    final List<Map<String, dynamic>> payload = provider
        .getFullQueueState()
        .map((PosterRequest r) => r.toJson())
        .toList();

    expect(payload, hasLength(3));
    expect(payload.toString(), isNot(contains(badgeText)));
    expect(payload.toString(), isNot(contains('ORDER-77')));
    for (final Map<String, dynamic> item in payload) {
      expect(item.keys.toSet(), <String>{
        'uniqueId',
        'posterNumber',
        'timestampSent',
        'timestampPulled',
        'status',
      });
    }
  });

  group('needs-review list', () {
    ReviewItem item(String id, DateTime at) {
      return ReviewItem(
        id: id,
        kind: ReviewKind.posterWithoutBadge,
        scanText: 'POSTER|A457',
        scannedAt: at,
        posterNumber: 'A457',
      );
    }

    test('add, remove and clear keep the count and notify', () async {
      int notifications = 0;
      provider.addListener(() => notifications++);

      expect(await provider.addReviewItem(item('r-old', DateTime.utc(2026, 12, 2, 9))), isTrue);
      expect(await provider.addReviewItem(item('r-new', DateTime.utc(2026, 12, 2, 10))), isTrue);
      expect(provider.reviewCount, 2);
      expect(provider.reviewItems.map((ReviewItem r) => r.id), <String>['r-new', 'r-old']);
      expect(notifications, 2);

      expect(await provider.removeReviewItem('r-old'), isTrue);
      expect(await provider.removeReviewItem('missing'), isFalse);
      expect(provider.reviewCount, 1);
      expect(notifications, 3);

      expect(await provider.clearReviewItems(), isTrue);
      expect(provider.reviewCount, 0);
      expect(provider.reviewItems, isEmpty);
      expect(notifications, 4);
    });

    test('review items survive a restart', () async {
      await provider.addReviewItem(item('r-1', DateTime.utc(2026, 12, 2, 9)));
      provider.dispose();

      await hive.restart();
      provider = BackOfficeProvider(hive.persistenceService);
      expect(provider.reviewCount, 1);
      expect(provider.reviewItems.single.id, 'r-1');
    });
  });
}
