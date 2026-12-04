// A status update made while no Front Desk is subscribed to Characteristic B
// stays unsynced on the Back Office, shows in its unsynced count, and reaches
// the Front Desk once at the next reconnect: Step 2 of the handshake that the
// subscription starts sends it over B, and the Step 3 paged read over C
// serves it too (the delivered audit keeps one record per uniqueId).
//
// Real Back Office and Front Desk providers over Hive, the real
// BleServerService and SyncService; only the plugin is stood in for. A send on
// B is delivered to the Front Desk as the bytes it would carry. The handshake
// waits, the pacing and the retry delays are a few ms here (seconds in the
// app).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/providers/front_desk_provider.dart';
import 'package:app/services/ble_initializer.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/ble_service.dart';
import 'package:app/services/full_queue_pages.dart';
import 'package:app/services/sync_service.dart';

import '../helpers/full_queue_radio.dart';
import '../helpers/hive_test_helper.dart';

const String frontDeskId = 'front-desk';
const String characteristicB = BleServerService.queueStatusCharacteristicUuid;
const Duration stepWait = Duration(milliseconds: 10);
const Duration pacing = Duration(milliseconds: 20);

/// A Front Desk BleService with no plugin behind it: Step 1 writes are
/// counted, Step 3 is the real paged read over a [StandInRadio]
class FakeFrontDeskBle implements BleService {
  FakeFrontDeskBle(this.radio);

  final StandInRadio radio;

  /// What each Step 3 read returned, in order
  final List<List<PosterRequest>> reads = <List<PosterRequest>>[];

  @override
  bool get isConnected => true;

  @override
  Future<void> writeRequest(PosterRequest request) async {}

  @override
  Future<List<PosterRequest>> readFullQueueSync() async {
    final List<PosterRequest> read = await radio.readAll();
    reads.add(read);
    return read;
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

void main() {
  late HiveTestEnvironment hive;
  late BackOfficeProvider backOffice;
  late FrontDeskProvider frontDesk;
  late RecordFactory make;
  late BleServerService server;
  late SyncService sync;

  /// uniqueIds of the status updates that went over B, in order
  late List<String> sentOverB;

  /// uniqueIds of every send the plugin was asked for, failed ones included
  late List<String> sendAttempts;

  /// Runs inside each plugin send, before it succeeds or fails
  Future<void> Function(String uniqueId)? duringSend;

  /// The next this many plugin sends fail
  late int failNextSends;

  /// Handshakes started by subscriptions to B, not yet awaited
  late List<Future<bool>> handshakes;

  /// A Back Office SyncService over [server], with short waits and [pacingBetweenSends], wired as the app does
  void useSync(Duration pacingBetweenSends) {
    sync = SyncService(
      bleServerService: server,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      backOfficeProvider: backOffice,
      handshakeStepWait: stepWait,
      statusUpdatePacing: pacingBetweenSends,
      statusRetryDelay: const Duration(milliseconds: 1),
      subscriberHandshakeRetryDelay: const Duration(milliseconds: 10),
    );
    backOffice.setSyncService(sync);
    // The app's wiring: a subscription to B starts the Back Office handshake.
    final Future<bool> Function(String) start = BleInitializer.handshakeOnStatusSubscribe(sync);
    server.onStatusSubscribed = (String deviceId) => handshakes.add(start(deviceId));
  }

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    // Both roles over one store: their boxes differ.
    backOffice = BackOfficeProvider(hive.persistenceService);
    frontDesk = FrontDeskProvider(hive.persistenceService);
    make = RecordFactory(11);
    sentOverB = <String>[];
    sendAttempts = <String>[];
    duringSend = null;
    failNextSends = 0;
    handshakes = <Future<bool>>[];

    server = BleServerService(
      queryAdvertising: () async => true,
      updateCharacteristic: (String characteristicId, Uint8List value) async {
        expect(characteristicId, characteristicB);
        final Map<String, dynamic> payload = jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
        final String uniqueId = payload['uniqueId'] as String;
        sendAttempts.add(uniqueId);
        await duringSend?.call(uniqueId);
        if (failNextSends > 0) {
          failNextSends--;
          throw StateError('stand-in send failure');
        }
        sentOverB.add(uniqueId);
        await frontDesk.handleStatusUpdate(payload);
      },
    );
    await server.handleAdvertisingStatusUpdate(true, null);
    useSync(pacing);
  });

  tearDown(() async {
    frontDesk.dispose();
    backOffice.dispose();
    await hive.dispose();
  });

  /// A request from the Front Desk, queued on the Back Office, then released
  Future<PosterRequest> releaseOne() async {
    final PosterRequest request = make.active();
    await backOffice.handleIncomingRequest(requestMessage(request));
    final PosterRequest queued =
        backOffice.activeQueue.firstWhere((PosterRequest r) => r.uniqueId == request.uniqueId);
    return (await backOffice.release(queued, badge: 'BADGE-RUNNER'))!;
  }

  /// The Front Desk subscribes to B; returns the results of the handshakes it started
  Future<List<bool>> subscribe() async {
    server.handleSubscriptionChange(frontDeskId, characteristicB, true, null);
    final List<Future<bool>> started = List<Future<bool>>.of(handshakes);
    handshakes.clear();
    return Future.wait(started);
  }

  /// Wait (at most 5 s) until [done] holds
  Future<void> waitUntil(bool Function() done) async {
    final Stopwatch clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > const Duration(seconds: 5)) fail('timed out waiting');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  bool syncedOnBackOffice(PosterRequest r) =>
      hive.persistenceService.getFulfilledRequest(r.uniqueId)!.isSynced;

  int timesInAudit(PosterRequest r) => hive.persistenceService
      .getAllDeliveredAudit()
      .where((PosterRequest a) => a.uniqueId == r.uniqueId)
      .length;

  void expectWaiting(PosterRequest r) {
    expect(syncedOnBackOffice(r), isFalse);
    expect(sentOverB, isNot(contains(r.uniqueId)));
    expect(timesInAudit(r), 0);
  }

  void expectDeliveredOnce(PosterRequest r) {
    expect(syncedOnBackOffice(r), isTrue);
    expect(sentOverB.where((String id) => id == r.uniqueId), hasLength(1));
    expect(timesInAudit(r), 1);
  }

  test('no client: the release stays unsynced; a subscription sends it over B once', () async {
    final PosterRequest released = await releaseOne();
    expectWaiting(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);

    // A handshake with no one subscribed fails in Step 2 and marks nothing.
    expect(await sync.executeReconnectionHandshake(), isFalse);
    expectWaiting(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);

    expect(await subscribe(), <bool>[true]);
    expectDeliveredOnce(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);

    // A second reconnect sends nothing more.
    server.handleSubscriptionChange(frontDeskId, characteristicB, false, null);
    expect(await subscribe(), <bool>[true]);
    expect(sentOverB, <String>[released.uniqueId]);
    expect(timesInAudit(released), 1);
  });

  test('a client connected but not subscribed: the release stays unsynced until it subscribes',
      () async {
    server.handleConnectionStateChange(frontDeskId, true);
    expect(server.isClientConnected, isTrue);
    expect(server.hasStatusSubscriber, isFalse);

    final PosterRequest released = await releaseOne();
    expectWaiting(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);

    expect(await subscribe(), <bool>[true]);
    expectDeliveredOnce(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);

    server.handleSubscriptionChange(frontDeskId, characteristicB, false, null);
    expect(await subscribe(), <bool>[true]);
    expect(sentOverB, <String>[released.uniqueId]);
  });

  test('a subscribed client gets the release at once, and it is synced', () async {
    expect(await subscribe(), <bool>[true]); // nothing waiting
    expect(sentOverB, isEmpty);

    final PosterRequest released = await releaseOne();
    expectDeliveredOnce(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
  });

  test('after the subscriber unsubscribes or disconnects, the next release stays unsynced',
      () async {
    await subscribe();
    final PosterRequest whileSubscribed = await releaseOne();
    expectDeliveredOnce(whileSubscribed);

    server.handleSubscriptionChange(frontDeskId, characteristicB, false, null);
    final PosterRequest afterUnsubscribe = await releaseOne();
    expectWaiting(afterUnsubscribe);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);

    await subscribe();
    expectDeliveredOnce(afterUnsubscribe);

    server.handleConnectionStateChange(frontDeskId, false);
    final PosterRequest afterDisconnect = await releaseOne();
    expectWaiting(afterDisconnect);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);
    expect(sentOverB, <String>[whileSubscribed.uniqueId, afterUnsubscribe.uniqueId]);
  });

  /// Both sides of a reconnect at once: the Front Desk subscribes to B (the
  /// Back Office handshake starts) and runs its own handshake, whose Step 3
  /// is the paged read of C over the Back Office's records
  Future<FakeFrontDeskBle> fullReconnect() async {
    final StandInRadio radio = StandInRadio(
      FullQueuePageServer(records: backOffice.getFullQueueState, budgetFor: (_) => pageBudget(182)),
      mtu: 185,
    );
    final FakeFrontDeskBle ble = FakeFrontDeskBle(radio);
    final SyncService frontDeskSync = SyncService(
      bleService: ble,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      frontDeskProvider: frontDesk,
      handshakeStepWait: stepWait,
    );
    final Future<bool> frontDeskHandshake = frontDeskSync.executeReconnectionHandshake();
    final Future<List<bool>> backOfficeHandshakes = subscribe();
    expect(await frontDeskHandshake, isTrue);
    expect(await backOfficeHandshakes, <bool>[true]);
    return ble;
  }

  test('a full reconnect (Step 2 over B, Step 3 over C) leaves the Front Desk with the record once',
      () async {
    final PosterRequest released = await releaseOne();
    expectWaiting(released);

    final FakeFrontDeskBle ble = await fullReconnect();

    expect(ble.reads.single.map((PosterRequest r) => r.uniqueId), contains(released.uniqueId));
    expectDeliveredOnce(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
    expect(hive.persistenceService.getAllDeliveredAudit(), hasLength(1));
  });

  test('a record an older build marked synced but never sent arrives through Step 3, not B',
      () async {
    final PosterRequest lost = make.fulfilled().copyWith(isSynced: true);
    await hive.persistenceService.saveFulfilledRequest(lost);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
    expect(timesInAudit(lost), 0);

    await fullReconnect();

    expect(sentOverB, isEmpty);
    expect(timesInAudit(lost), 1);
    expect(syncedOnBackOffice(lost), isTrue);

    // The next reconnect neither pushes it over B nor doubles it.
    server.handleSubscriptionChange(frontDeskId, characteristicB, false, null);
    await fullReconnect();
    expect(sentOverB, isEmpty);
    expect(timesInAudit(lost), 1);
  });

  test('the Back Office notifies its listeners when Step 2 marks records synced', () async {
    await releaseOne();
    await releaseOne();
    await pumpEventQueue();
    expect(backOffice.getUnsyncedFulfilledCount(), 2);

    // The count each rebuild of the live queue screen would show.
    final List<int> countsSeen = <int>[];
    backOffice.addListener(() => countsSeen.add(backOffice.getUnsyncedFulfilledCount()));

    expect(await subscribe(), <bool>[true]);
    await pumpEventQueue();

    expect(sentOverB, hasLength(2));
    expect(countsSeen, isNotEmpty);
    expect(countsSeen.last, 0);
  });

  // Review round 1, finding 1: the plugin has no flow control, so Step 2
  // paces its sends.
  test('Step 2 sends are paced apart', () async {
    expect(SyncService.defaultStatusUpdatePacing, const Duration(milliseconds: 150));
    for (int i = 0; i < 3; i++) {
      await releaseOne();
    }
    final Stopwatch clock = Stopwatch()..start();
    final List<Duration> sentAt = <Duration>[];
    duringSend = (_) async => sentAt.add(clock.elapsed);

    expect(await subscribe(), <bool>[true]);

    expect(sentOverB, hasLength(3));
    expect(sentAt[1] - sentAt[0], greaterThanOrEqualTo(pacing));
    expect(sentAt[2] - sentAt[1], greaterThanOrEqualTo(pacing));
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
  });

  // Review round 1, finding 3: Clear All while an update is being sent must
  // not bring the record back when it is marked synced.
  test('a record cleared while Step 2 sends it stays gone', () async {
    final PosterRequest released = await releaseOne();
    duringSend = (_) async {
      expect(await backOffice.clearAllFulfilledRequests(), isTrue);
    };

    expect(await subscribe(), <bool>[true]);

    expect(sentOverB, <String>[released.uniqueId]);
    expect(hive.persistenceService.getFulfilledRequest(released.uniqueId), isNull);
    expect(backOffice.getFulfilledRequests(), isEmpty);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
  });

  test('a record cleared while it is sent live stays gone', () async {
    await subscribe();
    duringSend = (_) async {
      expect(await backOffice.clearAllFulfilledRequests(), isTrue);
    };

    final PosterRequest released = await releaseOne();

    expect(sentOverB, <String>[released.uniqueId]);
    expect(hive.persistenceService.getFulfilledRequest(released.uniqueId), isNull);
    expect(backOffice.getFulfilledRequests(), isEmpty);
  });

  // Review round 1, finding 4: a failed handshake started by a subscription
  // is tried again while the Front Desk stays subscribed.
  test('a failed subscriber handshake is tried again; the retry sends the record once', () async {
    final PosterRequest released = await releaseOne();
    failNextSends = SyncService.maxRetries; // every try of the first handshake's send

    expect(await subscribe(), <bool>[true]);

    expect(sendAttempts, hasLength(SyncService.maxRetries + 1));
    expectDeliveredOnce(released);
    expect(sentOverB, <String>[released.uniqueId]);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
  });

  test('subscriber handshakes stop after three tries', () async {
    final PosterRequest released = await releaseOne();
    failNextSends = 1000;

    expect(await subscribe(), <bool>[false]);

    expect(SyncService.subscriberHandshakeTries, 3);
    expect(sendAttempts, hasLength(SyncService.subscriberHandshakeTries * SyncService.maxRetries));
    expectWaiting(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 1);
  });

  test('subscriber handshakes stop as soon as no one is subscribed', () async {
    final PosterRequest released = await releaseOne();
    // A retry delay of a minute: had the handshake been tried again, the
    // test would time out.
    final SyncService patient = SyncService(
      bleServerService: server,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      backOfficeProvider: backOffice,
      handshakeStepWait: stepWait,
      statusRetryDelay: const Duration(milliseconds: 1),
      subscriberHandshakeRetryDelay: const Duration(minutes: 1),
    );
    final Future<bool> Function(String) start = BleInitializer.handshakeOnStatusSubscribe(patient);
    server.onStatusSubscribed = (String deviceId) => handshakes.add(start(deviceId));
    failNextSends = 1000;
    duringSend = (_) async {
      server.handleSubscriptionChange(frontDeskId, characteristicB, false, null);
    };

    expect(await subscribe(), <bool>[false]);

    expect(sendAttempts, hasLength(1)); // the send was not tried again either
    expectWaiting(released);
  }, timeout: const Timeout(Duration(seconds: 10)));

  // Review round 1, finding 5: a live send and Step 2 do not send the same
  // record twice.
  test('Step 2 waits for a live send in flight and does not send the record again', () async {
    await subscribe();
    final Completer<void> gate = Completer<void>();
    duringSend = (_) => gate.future;

    final Future<PosterRequest> releasing = releaseOne();
    await waitUntil(() => sendAttempts.isNotEmpty);
    final Future<bool> handshake = sync.executeReconnectionHandshake();
    await Future<void>.delayed(stepWait * 3); // Step 2 is waiting for the live send
    expect(sendAttempts, hasLength(1));

    duringSend = null;
    gate.complete();
    final PosterRequest released = await releasing;
    expect(await handshake, isTrue);
    expectDeliveredOnce(released);
    expect(sendAttempts, <String>[released.uniqueId]);
  });

  // Review round 2, finding 1: a live send that fails while Step 2 waits for
  // it is sent by Step 2.
  test('a live send that fails every try while Step 2 runs is sent by Step 2, once', () async {
    await subscribe();
    final Completer<void> gate = Completer<void>();
    duringSend = (_) => gate.future;
    failNextSends = SyncService.maxRetries; // every try of the live send

    final Future<PosterRequest> releasing = releaseOne();
    await waitUntil(() => sendAttempts.isNotEmpty);
    final Future<bool> handshake = sync.executeReconnectionHandshake();
    await Future<void>.delayed(stepWait * 3);

    duringSend = null;
    gate.complete();
    final PosterRequest released = await releasing;
    expect(await handshake, isTrue);

    expect(sendAttempts, hasLength(SyncService.maxRetries + 1));
    expectDeliveredOnce(released);
    expect(backOffice.getUnsyncedFulfilledCount(), 0);
  });

  test('a live send of a record Step 2 is sending is not made', () async {
    final PosterRequest released = await releaseOne();
    final Completer<void> gate = Completer<void>();
    duringSend = (_) => gate.future;

    server.handleSubscriptionChange(frontDeskId, characteristicB, true, null);
    await waitUntil(() => sendAttempts.isNotEmpty);
    expect(await sync.sendStatusUpdate(released), isTrue);
    expect(sendAttempts, hasLength(1));

    duringSend = null;
    gate.complete();
    expect(await Future.wait(handshakes), <bool>[true]);
    expectDeliveredOnce(released);
    expect(sendAttempts, <String>[released.uniqueId]);
  });

  // Review round 2, finding 3: one subscriber handshake loop at a time.
  test('two subscriptions while handshakes keep failing make at most three handshakes', () async {
    final PosterRequest released = await releaseOne();
    failNextSends = 1000;

    server.handleSubscriptionChange(frontDeskId, characteristicB, true, null);
    server.handleSubscriptionChange('front-desk-2', characteristicB, true, null);
    expect(handshakes, hasLength(2));
    expect(identical(handshakes[0], handshakes[1]), isTrue);
    expect(await Future.wait(handshakes), <bool>[false, false]);

    // Three handshakes, each trying its one send three times.
    expect(sendAttempts, hasLength(SyncService.subscriberHandshakeTries * SyncService.maxRetries));
    expectWaiting(released);
  });

  // Review round 2, finding 4: one pacing gate for every send on B.
  test('a live send right after a Step 2 send is spaced by the pacing', () async {
    const Duration widePacing = Duration(milliseconds: 200);
    useSync(widePacing);
    final PosterRequest waiting = await releaseOne();
    final Stopwatch clock = Stopwatch()..start();
    final List<Duration> sentAt = <Duration>[];
    duringSend = (_) async => sentAt.add(clock.elapsed);

    expect(await subscribe(), <bool>[true]);
    final PosterRequest live = await releaseOne();

    expect(sendAttempts, <String>[waiting.uniqueId, live.uniqueId]);
    expect(sentAt[1] - sentAt[0], greaterThanOrEqualTo(widePacing));
    expectDeliveredOnce(waiting);
    expectDeliveredOnce(live);
  });
}
