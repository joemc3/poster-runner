// A status update made while no Front Desk is subscribed to Characteristic B
// stays unsynced on the Back Office, shows in its unsynced count, and reaches
// the Front Desk once at the next reconnect: Step 2 of the handshake that the
// subscription starts sends it over B, and the Step 3 paged read over C
// serves it too (the delivered audit keeps one record per uniqueId).
//
// Real Back Office and Front Desk providers over Hive, the real
// BleServerService and SyncService; only the plugin is stood in for. A send on
// B is delivered to the Front Desk as the bytes it would carry. The handshake
// waits are 10 ms here (2 s in the app).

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

  /// Handshakes started by subscriptions to B, not yet awaited
  late List<Future<bool>> handshakes;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    // Both roles over one store: their boxes differ.
    backOffice = BackOfficeProvider(hive.persistenceService);
    frontDesk = FrontDeskProvider(hive.persistenceService);
    make = RecordFactory(11);
    sentOverB = <String>[];
    handshakes = <Future<bool>>[];

    server = BleServerService(
      queryAdvertising: () async => true,
      updateCharacteristic: (String characteristicId, Uint8List value) async {
        expect(characteristicId, characteristicB);
        final Map<String, dynamic> payload = jsonDecode(utf8.decode(value)) as Map<String, dynamic>;
        sentOverB.add(payload['uniqueId'] as String);
        await frontDesk.handleStatusUpdate(payload);
      },
    );
    await server.handleAdvertisingStatusUpdate(true, null);
    sync = SyncService(
      bleServerService: server,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      backOfficeProvider: backOffice,
      handshakeStepWait: stepWait,
    );
    backOffice.setSyncService(sync);
    // The app's wiring: a subscription to B starts the Back Office handshake.
    final Future<bool> Function(String) start = BleInitializer.handshakeOnStatusSubscribe(sync);
    server.onStatusSubscribed = (String deviceId) => handshakes.add(start(deviceId));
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
}
