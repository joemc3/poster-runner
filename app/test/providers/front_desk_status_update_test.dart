import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/providers/front_desk_provider.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/full_queue_pages.dart';
import 'package:app/services/sync_service.dart';

import '../helpers/hive_test_helper.dart';

final DateTime sentAt = DateTime(2026, 12, 2, 11, 56, 42, 123, 456);
final DateTime pulledAt = DateTime(2026, 12, 2, 12, 3, 17, 654, 321);

DateTime toMilliseconds(DateTime t) =>
    DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch, isUtc: t.isUtc);

/// A UUID-length id, so payload sizes are realistic.
const String shortFormId = '3f2b8c1e-9d4a-4f6b-a2e7-5c0d18b9e4f3';

/// A release as the Back Office holds it, with local fields the wire must not carry.
PosterRequest backOfficeRelease(String uniqueId, {String posterNumber = 'T5B-SPCA-9'}) {
  return PosterRequest(
    uniqueId: uniqueId,
    posterNumber: posterNumber,
    timestampSent: sentAt,
    timestampPulled: pulledAt,
    status: RequestStatus.fulfilled,
    releasedToBadge: 'BEGIN:VCARD\nFN:Ada Lovelace\nEND:VCARD',
    orderId: '006RSNA26',
    source: RequestSource.scan,
  );
}

/// What the Front Desk decodes from a Characteristic B indication.
Map<String, dynamic> overTheWire(Map<String, dynamic> payload) =>
    jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;

/// What the Front Desk decodes from a Characteristic C paged read (see BleService.readFullQueueSync).
Future<List<PosterRequest>> fullSyncRead(List<PosterRequest> backOfficeRecords) {
  final FullQueuePageServer server = FullQueuePageServer(
    records: () => backOfficeRecords,
    budgetFor: (_) => kDefaultPageBudget,
  );
  return readAllPages(
    write: (List<int> bytes) async => server.handleWrite('front-desk', 0, bytes),
    read: () async => server.handleRead('front-desk', 0),
  );
}

void main() {
  late HiveTestEnvironment hive;
  late FrontDeskProvider provider;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    provider = FrontDeskProvider(hive.persistenceService);
  });

  tearDown(() async {
    provider.dispose();
    await hive.dispose();
  });

  group('FrontDeskProvider.handleStatusUpdate, known request', () {
    test('a request this Front Desk sent becomes delivered as before', () async {
      final PosterRequest submitted = PosterRequest(
        uniqueId: 'id-known',
        posterNumber: 'A457',
        timestampSent: DateTime(2026, 12, 2, 9),
        status: RequestStatus.sent,
        isSynced: true,
      );
      await hive.persistenceService.saveSubmittedRequest(submitted);

      // The Back Office's copy has a different poster number and sent time;
      // a known request keeps its own, as it did before Stage 3.
      await provider.handleStatusUpdate(
        overTheWire(backOfficeRelease('id-known').toQueueStatusJson()),
      );

      final PosterRequest? delivered = hive.persistenceService.getDeliveredAuditEntry('id-known');
      expect(
        delivered,
        submitted.copyWith(
          status: RequestStatus.fulfilled,
          timestampPulled: pulledAt,
          isSynced: true,
        ),
      );
      expect(hive.persistenceService.getAllDeliveredAudit(), hasLength(1));
    });

    test('the short form round-trips for a known request', () async {
      final PosterRequest submitted = PosterRequest(
        uniqueId: shortFormId,
        posterNumber: 'T5B-SPCA-9',
        timestampSent: sentAt,
        status: RequestStatus.sent,
        isSynced: true,
      );
      await hive.persistenceService.saveSubmittedRequest(submitted);

      // The Back Office falls back to the short form when the client's limit is
      // too small for the middle form (here, exactly the short form's size).
      final PosterRequest release = backOfficeRelease(shortFormId);
      final int shortSize = utf8.encode(jsonEncode(release.toQueueStatusShortJson())).length;
      final List<int> bytes = BleServerService.statusPayloadBytes(
        release,
        maxPayloadBytes: shortSize,
      );
      final Map<String, dynamic> payload = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(payload.keys.toSet(), <String>{'uniqueId', 'status', 'timestampPulled'});

      await provider.handleStatusUpdate(payload);

      final PosterRequest? delivered = hive.persistenceService.getDeliveredAuditEntry(shortFormId);
      expect(delivered?.status, RequestStatus.fulfilled);
      expect(delivered?.posterNumber, 'T5B-SPCA-9');
      expect(delivered?.timestampSent, sentAt);
      expect(delivered?.timestampPulled, pulledAt);
      expect(delivered?.isSynced, isTrue);
    });
  });

  group('FrontDeskProvider.handleStatusUpdate, request this Front Desk never sent', () {
    test('creates a delivered record, stored before listeners are notified', () async {
      final List<bool> storedAtNotification = <bool>[];
      provider.addListener(() {
        storedAtNotification.add(hive.persistenceService.getDeliveredAuditEntry('id-scan') != null);
      });

      await provider.handleStatusUpdate(
        overTheWire(backOfficeRelease('id-scan').toQueueStatusJson()),
      );

      expect(storedAtNotification, isNotEmpty);
      expect(storedAtNotification, everyElement(isTrue));

      final PosterRequest expected = PosterRequest(
        uniqueId: 'id-scan',
        posterNumber: 'T5B-SPCA-9',
        timestampSent: sentAt,
        timestampPulled: pulledAt,
        status: RequestStatus.fulfilled,
        isSynced: true,
      );
      expect(hive.persistenceService.getDeliveredAuditEntry('id-scan'), expected);
      expect(provider.getDeliveredAudit(), <PosterRequest>[expected]);
      expect(hive.persistenceService.getSubmittedRequest('id-scan'), isNull);

      // Hive stores DateTime to the millisecond, so a restart drops the microseconds.
      await hive.restart();
      final PosterRequest? restored = hive.persistenceService.getDeliveredAuditEntry('id-scan');
      expect(
        restored,
        expected.copyWith(
          timestampSent: toMilliseconds(sentAt),
          timestampPulled: toMilliseconds(pulledAt),
        ),
      );
      expect(restored?.releasedToBadge, isNull);
      expect(restored?.orderId, isNull);
      expect(restored?.posterTitle, isNull);
      expect(restored?.source, isNull);
    });

    test('the middle form (Apple at MTU 185) creates the delivered record', () async {
      // What the Back Office sends at a limit of 182: no timestampSent.
      final List<int> bytes = BleServerService.statusPayloadBytes(
        backOfficeRelease(shortFormId),
        maxPayloadBytes: 182,
      );
      final Map<String, dynamic> payload = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(
        payload.keys.toSet(),
        <String>{'uniqueId', 'status', 'timestampPulled', 'posterNumber'},
      );

      await provider.handleStatusUpdate(payload);

      final PosterRequest expected = PosterRequest(
        uniqueId: shortFormId,
        posterNumber: 'T5B-SPCA-9',
        timestampSent: pulledAt,
        timestampPulled: pulledAt,
        status: RequestStatus.fulfilled,
        isSynced: true,
      );
      expect(hive.persistenceService.getDeliveredAuditEntry(shortFormId), expected);
      expect(provider.getDeliveredAudit(), <PosterRequest>[expected]);
      expect(hive.persistenceService.getSubmittedRequest(shortFormId), isNull);
    });

    test('a missing or unreadable timestampSent falls back to timestampPulled', () async {
      final Map<String, dynamic> missing = overTheWire(
        backOfficeRelease('id-missing').toQueueStatusJson(),
      )..remove('timestampSent');
      final Map<String, dynamic> unreadable = overTheWire(
        backOfficeRelease('id-garbled').toQueueStatusJson(),
      )..['timestampSent'] = 'not a date';

      await provider.handleStatusUpdate(missing);
      await provider.handleStatusUpdate(unreadable);

      expect(hive.persistenceService.getDeliveredAuditEntry('id-missing')?.timestampSent, pulledAt);
      expect(hive.persistenceService.getDeliveredAuditEntry('id-garbled')?.timestampSent, pulledAt);
    });

    test('without a poster number (an older Back Office) it is dropped', () async {
      int notifications = 0;
      provider.addListener(() => notifications++);

      final Map<String, dynamic> shortForm = overTheWire(
        backOfficeRelease('id-old').toQueueStatusShortJson(),
      );
      final Map<String, dynamic> emptyNumber = overTheWire(
        backOfficeRelease('id-empty', posterNumber: '').toQueueStatusJson(),
      );

      await expectLater(provider.handleStatusUpdate(shortForm), completes);
      await expectLater(provider.handleStatusUpdate(emptyNumber), completes);

      expect(hive.persistenceService.getAllDeliveredAudit(), isEmpty);
      expect(hive.persistenceService.getAllSubmittedRequests(), isEmpty);
      expect(notifications, 0);
    });

    test('a status other than fulfilled is dropped', () async {
      final Map<String, dynamic> pending = overTheWire(
        backOfficeRelease('id-pending').copyWith(status: RequestStatus.pending).toQueueStatusJson(),
      );

      await expectLater(provider.handleStatusUpdate(pending), completes);

      expect(hive.persistenceService.getAllDeliveredAudit(), isEmpty);
    });

    test('the same release arriving twice live leaves one record', () async {
      final Map<String, dynamic> payload = overTheWire(
        backOfficeRelease('id-twice').toQueueStatusJson(),
      );

      await provider.handleStatusUpdate(payload);
      await provider.handleStatusUpdate(payload);

      expect(hive.persistenceService.getAllDeliveredAudit(), hasLength(1));
      expect(hive.persistenceService.getDeliveredAuditCount(), 1);
    });

    test('live, then the full-sync read, leaves one record', () async {
      final PosterRequest release = backOfficeRelease('id-both');

      await provider.handleStatusUpdate(overTheWire(release.toQueueStatusJson()));
      final int saved = await SyncService.reconcileDeliveredAudit(
        hive.persistenceService,
        await fullSyncRead(<PosterRequest>[release]),
      );

      expect(saved, 1);
      final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
      expect(audit, hasLength(1));
      expect(audit.single.uniqueId, 'id-both');
      expect(audit.single.posterNumber, 'T5B-SPCA-9');
      expect(audit.single.status, RequestStatus.fulfilled);
    });

    test('the full-sync read, then live, leaves one record', () async {
      final PosterRequest release = backOfficeRelease('id-both');
      final PosterRequest queued = PosterRequest(
        uniqueId: 'id-queued',
        posterNumber: 'B211',
        timestampSent: sentAt,
        status: RequestStatus.pending,
      );

      final int saved = await SyncService.reconcileDeliveredAudit(
        hive.persistenceService,
        await fullSyncRead(<PosterRequest>[release, queued]),
      );
      await provider.handleStatusUpdate(overTheWire(release.toQueueStatusJson()));

      expect(saved, 1);
      final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
      expect(audit, hasLength(1));
      expect(audit.single.uniqueId, 'id-both');
      expect(audit.single.timestampPulled, pulledAt);
    });
  });
}
