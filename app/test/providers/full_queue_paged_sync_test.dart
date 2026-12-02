import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/providers/front_desk_provider.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/ble_service.dart';
import 'package:app/services/full_queue_pages.dart';
import 'package:app/services/sync_service.dart';

import '../helpers/full_queue_radio.dart';
import '../helpers/hive_test_helper.dart';

/// A Front Desk BleService with no plugin behind it
///
/// SyncService calls only public members of BleService, so the handshake runs
/// against this stand-in: writes of Characteristic A are recorded, and the
/// Characteristic C read is the real paged read over a [StandInRadio].
class FakeFrontDeskBle implements BleService {
  FakeFrontDeskBle(this.radio);

  final StandInRadio radio;

  /// What the handshake did, in order
  final List<String> events = <String>[];

  /// Called after each Characteristic A write (the Back Office's Step 2 reacts to it)
  void Function(PosterRequest request)? onRequestWritten;

  @override
  bool get isConnected => true;

  @override
  Future<void> writeRequest(PosterRequest request) async {
    events.add('step 1: write ${request.uniqueId}');
    onRequestWritten?.call(request);
  }

  /// Step 3 reads running now, and the most that ever ran at once
  int readsInFlight = 0;
  int mostReadsInFlight = 0;

  /// What each Step 3 read returned, in order
  final List<List<PosterRequest>> reads = <List<PosterRequest>>[];

  /// When set, the next Step 3 read waits for it before reading (it is used once)
  Completer<void>? holdNextRead;

  @override
  Future<List<PosterRequest>> readFullQueueSync() async {
    events.add('step 3: paged read');
    readsInFlight++;
    mostReadsInFlight = readsInFlight > mostReadsInFlight ? readsInFlight : mostReadsInFlight;
    try {
      final Completer<void>? hold = holdNextRead;
      holdNextRead = null;
      if (hold != null) await hold.future;
      final List<PosterRequest> read = await readAllPages(write: radio.write, read: radio.read);
      reads.add(read);
      return read;
    } finally {
      readsInFlight--;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Characteristic A as BleServerService hands it on
Map<String, dynamic> requestMessage(PosterRequest r) => <String, dynamic>{
      'uniqueId': r.uniqueId,
      'posterNumber': r.posterNumber,
      'timestampSent': r.timestampSent.toIso8601String(),
    };

/// A release delivered live: the real Characteristic B bytes, decoded as the Front Desk does
Future<void> deliverLive(FrontDeskProvider frontDesk, PosterRequest release) {
  final List<int> bytes = BleServerService.statusPayloadBytes(release, maxPayloadBytes: 182);
  return frontDesk.handleStatusUpdate(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
}

Set<String> idsOf(Iterable<PosterRequest> records) =>
    records.map((PosterRequest r) => r.uniqueId).toSet();

void main() {
  late HiveTestEnvironment hive;
  late BackOfficeProvider backOffice;
  late FrontDeskProvider frontDesk;
  late RecordFactory make;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    // Both roles over one store: their boxes differ.
    backOffice = BackOfficeProvider(hive.persistenceService);
    frontDesk = FrontDeskProvider(hive.persistenceService);
    make = RecordFactory(3);
  });

  tearDown(() async {
    frontDesk.dispose();
    backOffice.dispose();
    await hive.dispose();
  });

  /// Fill the Back Office: [fulfilled] releases and the [queued] requests
  Future<void> seedBackOffice({required int fulfilled, required List<PosterRequest> queued}) async {
    for (int i = 0; i < fulfilled; i++) {
      await hive.persistenceService.saveFulfilledRequest(make.fulfilled());
    }
    for (final PosterRequest r in queued) {
      await backOffice.handleIncomingRequest(requestMessage(r));
    }
  }

  FullQueuePageServer serverOverBackOffice() => FullQueuePageServer(
        records: backOffice.getFullQueueState,
        budgetFor: (_) => pageBudget(182),
      );

  // Work order criterion 3: releases between pages, a queued poster and a
  // scan release, delivered live on B; the read reconciled; the Front Desk's
  // delivered audit ends as the Back Office's fulfilled list, each once.
  test('C3: releases between pages end with the delivered audit matching the Back Office',
      () async {
    // Queued ids placed in uniqueId order: "1..." early, "e..." late.
    final PosterRequest earlyQueued = make.active(firstHex: '1');
    final PosterRequest lateQueued = make.active(firstHex: 'e');
    final PosterRequest lastQueued = make.active(firstHex: 'f');
    await seedBackOffice(fulfilled: 24, queued: <PosterRequest>[earlyQueued, lateQueued, lastQueued]);
    expect(backOffice.activeQueue, hasLength(3));

    final StandInRadio radio = StandInRadio(serverOverBackOffice(), mtu: 185);
    final List<PosterRequest> releasedMidRead = <PosterRequest>[];
    String? cursorAtRelease;
    radio.beforeWrite = (String cursor) async {
      // Once, half-way through the list: past "early", short of "late".
      if (cursorAtRelease != null || cursor.compareTo('8') < 0) return;
      cursorAtRelease = cursor;
      for (final PosterRequest queued in <PosterRequest>[earlyQueued, lateQueued]) {
        final PosterRequest record =
            backOffice.activeQueue.firstWhere((PosterRequest r) => r.uniqueId == queued.uniqueId);
        final PosterRequest? release = await backOffice.release(record, badge: 'BADGE-RUNNER');
        releasedMidRead.add(release!);
        await deliverLive(frontDesk, release);
      }
      final PosterRequest? scanned = await backOffice.releaseUnqueued(
        'T5B-SPCA-9',
        badge: 'BEGIN:VCARD\nFN:Ada Lovelace\nEND:VCARD',
        orderId: '006RSNA26',
      );
      releasedMidRead.add(scanned!);
      await deliverLive(frontDesk, scanned);
    };

    final List<PosterRequest> read = await radio.readAll();
    await SyncService.reconcileDeliveredAudit(hive.persistenceService, read);

    expect(cursorAtRelease, isNotNull);
    expect(earlyQueued.uniqueId.compareTo(cursorAtRelease!), lessThan(0)); // its page was already read
    expect(lateQueued.uniqueId.compareTo(cursorAtRelease!), greaterThan(0)); // its page was not
    expect(releasedMidRead, hasLength(3));

    // The read has no record twice; "early" came in its old state (still queued),
    // "late" in its new one (fulfilled).
    expect(idsOf(read), hasLength(read.length));
    PosterRequest inRead(String id) => read.firstWhere((PosterRequest r) => r.uniqueId == id);
    expect(inRead(earlyQueued.uniqueId).status, RequestStatus.sent);
    expect(inRead(lateQueued.uniqueId).status, RequestStatus.fulfilled);
    expect(inRead(lastQueued.uniqueId).status, RequestStatus.sent);

    final List<PosterRequest> fulfilledOnBackOffice = backOffice.getFulfilledRequests();
    expect(fulfilledOnBackOffice, hasLength(27));
    final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
    expect(audit, hasLength(fulfilledOnBackOffice.length));
    expect(idsOf(audit), idsOf(fulfilledOnBackOffice));
    for (final PosterRequest r in audit) {
      expect(r.status, RequestStatus.fulfilled, reason: r.uniqueId);
    }
  });

  SyncService frontDeskSync(FakeFrontDeskBle ble, {Duration? waitLimit}) => SyncService(
        bleService: ble,
        connectionProvider: BleConnectionProvider(),
        persistenceService: hive.persistenceService,
        frontDeskProvider: frontDesk,
        handshakeWaitLimit: waitLimit ?? SyncService.defaultHandshakeWaitLimit,
      );

  // Work order criterion 4: a drop part-way fails Step 3 through the real
  // SyncService path, nothing partial is saved, and the next handshake reads
  // the whole list with nothing doubled. Each handshake waits 2 s in Step 2.
  test('C4: a drop mid-read saves nothing; the next handshake reads the whole list once',
      () async {
    await seedBackOffice(fulfilled: 12, queued: <PosterRequest>[make.active(), make.active()]);
    // The Front Desk already holds one delivered record from an earlier sync.
    final PosterRequest earlier = backOffice.getFulfilledRequests().first.copyWith(isSynced: true);
    await hive.persistenceService.saveToDeliveredAudit(earlier);
    final List<PosterRequest> auditBefore = hive.persistenceService.getAllDeliveredAudit();

    final FullQueuePageServer server = serverOverBackOffice();
    final StandInRadio radio = StandInRadio(server, mtu: 185, dropAfterPages: 5);
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final SyncService sync = frontDeskSync(ble);

    expect(await sync.executeReconnectionHandshake(), isFalse);
    expect(radio.pages, 5);
    expect(hive.persistenceService.getAllDeliveredAudit(), auditBefore);

    radio.dropAfterPages = null;
    expect(await sync.executeReconnectionHandshake(), isTrue);

    final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
    expect(audit, hasLength(12));
    expect(idsOf(audit), idsOf(backOffice.getFulfilledRequests()));
  }, timeout: const Timeout(Duration(seconds: 30)));

  // Work order criterion 5: the handshake keeps its order. Step 1 writes the
  // unsynced request; the Back Office's Step 2 status update reaches the
  // Front Desk while it waits; then Step 3 reads the pages.
  test('C5: the handshake runs unsynced requests, then status updates, then the paged read',
      () async {
    await seedBackOffice(fulfilled: 4, queued: <PosterRequest>[]);
    final PosterRequest unsynced = PosterRequest(
      uniqueId: make.uuidV4(),
      posterNumber: 'A457',
      timestampSent: DateTime(2026, 12, 2, 9, 15, 0, 123, 456),
      status: RequestStatus.sent,
      isSynced: false,
    );
    await hive.persistenceService.saveSubmittedRequest(unsynced);

    final StandInRadio radio = StandInRadio(serverOverBackOffice(), mtu: 185);
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final SyncService sync = frontDeskSync(ble);
    final List<Future<void>> backOfficeSteps = <Future<void>>[];
    ble.onRequestWritten = (PosterRequest request) {
      // The Back Office queues it, releases it, and pushes the status update.
      backOfficeSteps.add(() async {
        await backOffice.handleIncomingRequest(requestMessage(request));
        final PosterRequest? release =
            await backOffice.release(backOffice.activeQueue.single, badge: 'BADGE-1');
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await sync.handleIncomingStatusUpdate(
          jsonDecode(utf8.decode(BleServerService.statusPayloadBytes(release!))) as Map<String, dynamic>,
        );
        ble.events.add('step 2: status update ${request.uniqueId}');
      }());
    };

    expect(await sync.executeReconnectionHandshake(), isTrue);
    await Future.wait(backOfficeSteps);

    expect(ble.events, <String>[
      'step 1: write ${unsynced.uniqueId}',
      'step 2: status update ${unsynced.uniqueId}',
      'step 3: paged read',
    ]);
    expect(hive.persistenceService.getSubmittedRequest(unsynced.uniqueId)!.isSynced, isTrue);
    final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
    expect(idsOf(audit), idsOf(backOffice.getFulfilledRequests()));
    expect(audit, hasLength(5));
  }, timeout: const Timeout(Duration(seconds: 30)));

  // Review round 1, finding 2: the Front Desk starts a handshake on every
  // connect. Two at once would share one cursor on the Back Office, and one
  // read could skip records. The second waits for the first, then runs its own.
  test('two overlapping handshakes run one after the other, each reading the whole list',
      () async {
    await seedBackOffice(fulfilled: 10, queued: <PosterRequest>[make.active(), make.active()]);

    final StandInRadio radio = StandInRadio(serverOverBackOffice(), mtu: 185);
    // A pause before each page request, so two reads running at once would interleave.
    radio.beforeWrite = (_) => Future<void>.delayed(const Duration(milliseconds: 5));
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final SyncService sync = frontDeskSync(ble);

    final Future<bool> first = sync.executeReconnectionHandshake();
    final Future<bool> second = sync.executeReconnectionHandshake();

    expect(await Future.wait(<Future<bool>>[first, second]), <bool>[true, true]);
    expect(ble.events, <String>['step 3: paged read', 'step 3: paged read']);
    expect(ble.mostReadsInFlight, 1);
    expect(ble.reads, hasLength(2));
    final Set<String> wholeList = idsOf(backOffice.getFullQueueState());
    for (final List<PosterRequest> read in ble.reads) {
      expect(read, hasLength(wholeList.length));
      expect(idsOf(read), wholeList);
    }
    final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
    expect(audit, hasLength(10));
    expect(idsOf(audit), idsOf(backOffice.getFulfilledRequests()));
  }, timeout: const Timeout(Duration(seconds: 30)));

  // Review round 2, finding 2: at most one handshake waits behind the running
  // one. Three calls while none has finished make two runs: the first, then
  // one that the second and third share.
  test('three overlapping handshakes make two runs; the second and third share one', () async {
    await seedBackOffice(fulfilled: 6, queued: <PosterRequest>[make.active()]);

    final StandInRadio radio = StandInRadio(serverOverBackOffice(), mtu: 185);
    radio.beforeWrite = (_) => Future<void>.delayed(const Duration(milliseconds: 5));
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final SyncService sync = frontDeskSync(ble);

    final Future<bool> first = sync.executeReconnectionHandshake();
    final Future<bool> second = sync.executeReconnectionHandshake();
    final Future<bool> third = sync.executeReconnectionHandshake();

    expect(identical(second, third), isTrue);
    expect(await Future.wait(<Future<bool>>[first, second, third]), <bool>[true, true, true]);
    expect(ble.events, <String>['step 3: paged read', 'step 3: paged read']);
    expect(ble.mostReadsInFlight, 1);
    expect(ble.reads, hasLength(2));
    final Set<String> wholeList = idsOf(backOffice.getFullQueueState());
    for (final List<PosterRequest> read in ble.reads) {
      expect(idsOf(read), wholeList);
    }

    // With nothing running, the next call runs at once and alone.
    expect(await sync.executeReconnectionHandshake(), isTrue);
    expect(ble.reads, hasLength(3));
  }, timeout: const Timeout(Duration(seconds: 30)));

  // Review round 2, finding 2: a running handshake that never finishes does
  // not block the next one past the wait limit (here 50 ms, 10 minutes in the app).
  test('a waiting handshake runs anyway once the running one passes the wait limit', () async {
    await seedBackOffice(fulfilled: 5, queued: <PosterRequest>[make.active()]);

    final StandInRadio radio = StandInRadio(serverOverBackOffice(), mtu: 185);
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final Completer<void> hung = Completer<void>();
    ble.holdNextRead = hung; // the first handshake's Step 3 never returns
    final SyncService sync =
        frontDeskSync(ble, waitLimit: const Duration(milliseconds: 50));
    expect(SyncService.defaultHandshakeWaitLimit, const Duration(minutes: 10));

    bool firstDone = false;
    final Future<bool> first = sync.executeReconnectionHandshake()..then((_) => firstDone = true);
    final Future<bool> second = sync.executeReconnectionHandshake();

    expect(await second, isTrue);
    expect(firstDone, isFalse);
    expect(ble.reads, hasLength(1));
    expect(idsOf(ble.reads.single), idsOf(backOffice.getFullQueueState()));
    expect(idsOf(hive.persistenceService.getAllDeliveredAudit()),
        idsOf(backOffice.getFulfilledRequests()));

    // Let the hung one end, so nothing is left running after the test.
    hung.complete();
    expect(await first, isTrue);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
