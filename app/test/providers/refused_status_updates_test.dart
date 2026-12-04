// Work order poster-runner-2026-12-02-05, criterion 4: releases made while the
// Back Office refused to send status updates ("Not advertising") still reach
// the Front Desk at the next reconnect. Real Back Office and Front Desk
// providers over Hive; the plugin is stood in for. Each refused send is tried
// three times, 2 s apart, so these tests take about 10 s each.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/providers/front_desk_provider.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/full_queue_pages.dart';
import 'package:app/services/sync_service.dart';

import '../helpers/full_queue_radio.dart';
import '../helpers/hive_test_helper.dart';

/// Whether the platform says it is advertising, as the stand-in plugin answers
class StandInPlatform {
  bool advertising = false;
}

/// A Back Office server whose own gate decides, with the radio stood in for
///
/// The real [BleServerService.sendStatusUpdate] runs first, so its advertising
/// check refuses or passes exactly as in the app. A Front Desk is subscribed
/// to Characteristic B (see setUp) and the plugin's send is a no-op; a send
/// that passes is delivered to the Front Desk as the Characteristic B bytes
/// it would carry.
class StandInServer extends BleServerService {
  StandInServer(this.platform, this.frontDesk)
      : super(
          queryAdvertising: () async => platform.advertising,
          updateCharacteristic: (String characteristicId, Uint8List value) async {},
        );

  final StandInPlatform platform;
  final FrontDeskProvider frontDesk;

  /// Status updates that got through, in order
  final List<String> delivered = <String>[];

  @override
  Future<void> sendStatusUpdate(PosterRequest request) async {
    await super.sendStatusUpdate(request);
    final List<int> bytes = BleServerService.statusPayloadBytes(request, maxPayloadBytes: 182);
    await frontDesk.handleStatusUpdate(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
    delivered.add(request.uniqueId);
  }
}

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
  late StandInPlatform platform;
  late StandInServer server;
  late SyncService sync;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    backOffice = BackOfficeProvider(hive.persistenceService);
    frontDesk = FrontDeskProvider(hive.persistenceService);
    make = RecordFactory(5);
    platform = StandInPlatform();
    server = StandInServer(platform, frontDesk);
    server.handleSubscriptionChange('front-desk', BleServerService.queueStatusCharacteristicUuid, true, null);
    sync = SyncService(
      bleServerService: server,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      backOfficeProvider: backOffice,
    );
    backOffice.setSyncService(sync);
  });

  tearDown(() async {
    frontDesk.dispose();
    backOffice.dispose();
    await hive.dispose();
  });

  /// Queue two requests and release both by scan while sends are refused
  Future<List<PosterRequest>> releaseTwoWhileRefused() async {
    for (final PosterRequest r in <PosterRequest>[make.active(), make.active()]) {
      await backOffice.handleIncomingRequest(requestMessage(r));
    }
    final List<PosterRequest> released = <PosterRequest>[];
    for (final PosterRequest queued in List<PosterRequest>.of(backOffice.activeQueue)) {
      released.add((await backOffice.release(queued, badge: 'BADGE-RUNNER'))!);
    }
    expect(server.isAdvertising, isFalse);
    expect(server.delivered, isEmpty);
    for (final PosterRequest r in released) {
      expect(hive.persistenceService.getFulfilledRequest(r.uniqueId)!.isSynced, isFalse);
    }
    expect(hive.persistenceService.getAllDeliveredAudit(), isEmpty);
    return released;
  }

  Set<String> idsOf(Iterable<PosterRequest> records) => records.map((PosterRequest r) => r.uniqueId).toSet();

  test('refused releases are pushed in Step 2 of the next reconnect', () async {
    final List<PosterRequest> released = await releaseTwoWhileRefused();

    // The next start fails with "already started" while the platform is in
    // fact advertising: the fix counts that as advertising. Then the Back
    // Office runs its handshake.
    platform.advertising = true;
    await server.handleAdvertisingStatusUpdate(false, 'Advertising has already started.');
    expect(await sync.executeReconnectionHandshake(), isTrue);

    expect(server.delivered, idsOf(released).toList());
    for (final PosterRequest r in released) {
      expect(hive.persistenceService.getFulfilledRequest(r.uniqueId)!.isSynced, isTrue);
    }
    final List<PosterRequest> audit = hive.persistenceService.getAllDeliveredAudit();
    expect(idsOf(audit), idsOf(released));
    for (final PosterRequest r in audit) {
      expect(r.status, RequestStatus.fulfilled);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('still refused: the Front Desk gets them from the paged read in Step 3', () async {
    final List<PosterRequest> released = await releaseTwoWhileRefused();

    // Sends are still refused, but Characteristic C serves every fulfilled
    // record whatever its isSynced flag.
    final StandInRadio radio = StandInRadio(
      FullQueuePageServer(records: backOffice.getFullQueueState, budgetFor: (_) => pageBudget(182)),
      mtu: 185,
    );
    await SyncService.reconcileDeliveredAudit(hive.persistenceService, await radio.readAll());

    expect(server.delivered, isEmpty);
    expect(idsOf(hive.persistenceService.getAllDeliveredAudit()), idsOf(released));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
