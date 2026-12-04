import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/full_queue_pages.dart';

/// Payload limit at the 512-byte MTU the Front Desk requests (512 minus 3).
const int fullMtuLimit = 509;

/// Payload limit for an Apple central at an MTU of 185: the plugin reports
/// `maximumUpdateValueLength`, 182 (185 minus 3).
const int appleMtuLimit = 182;

/// A realistic release: UUID v4, an RSNA poster number, local timestamps with microseconds.
PosterRequest realisticRelease() {
  return PosterRequest(
    uniqueId: '3f2b8c1e-9d4a-4f6b-a2e7-5c0d18b9e4f3',
    posterNumber: 'T5B-SPCA-9',
    timestampSent: DateTime(2026, 12, 2, 11, 56, 42, 123, 456),
    timestampPulled: DateTime(2026, 12, 2, 12, 3, 17, 654, 321),
    status: RequestStatus.fulfilled,
    isSynced: false,
    releasedToBadge: 'BEGIN:VCARD\nFN:Ada Lovelace\nEMAIL:ada@example.org\nEND:VCARD',
    orderId: '006RSNA26',
    posterTitle: 'Graphene at scale',
    source: RequestSource.scan,
  );
}

int encodedLength(Map<String, dynamic> json) => utf8.encode(jsonEncode(json)).length;

Map<String, dynamic> decode(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

void main() {
  group('Queue Status (B) payload size', () {
    test('a realistic full payload fits the 509 bytes of a 512-byte MTU', () {
      final PosterRequest record = realisticRelease();
      final int full = encodedLength(record.toQueueStatusJson());
      final int medium = encodedLength(record.toQueueStatusMediumJson());
      final int short = encodedLength(record.toQueueStatusShortJson());

      // Recorded for the plan and the hardware checklist.
      // ignore: avoid_print
      print('Queue Status payload: full $full bytes, middle $medium bytes, short $short bytes');

      expect(full, lessThanOrEqualTo(fullMtuLimit));
      expect(medium, lessThan(full));
      expect(short, lessThan(medium));
      expect(full, greaterThan(appleMtuLimit));
      expect(medium, lessThanOrEqualTo(appleMtuLimit));
    });
  });

  group('BleServerService.statusPayloadBytes', () {
    test('no limit known: sends the full payload', () {
      final PosterRequest record = realisticRelease();
      final Map<String, dynamic> sent = decode(BleServerService.statusPayloadBytes(record));
      expect(sent, record.toQueueStatusJson());
    });

    test('limit 509: sends the full payload', () {
      final PosterRequest record = realisticRelease();
      final Map<String, dynamic> sent = decode(
        BleServerService.statusPayloadBytes(record, maxPayloadBytes: fullMtuLimit),
      );
      expect(sent, record.toQueueStatusJson());
    });

    test('limit 182 (Apple at MTU 185): sends the middle form', () {
      final PosterRequest record = realisticRelease();
      final Uint8List bytes = BleServerService.statusPayloadBytes(
        record,
        maxPayloadBytes: appleMtuLimit,
      );
      // ignore: avoid_print
      print('Queue Status middle form at limit $appleMtuLimit: ${bytes.length} bytes');
      expect(bytes.length, lessThanOrEqualTo(appleMtuLimit));
      expect(decode(bytes), record.toQueueStatusMediumJson());
      expect(decode(bytes).containsKey('timestampSent'), isFalse);
      expect(decode(bytes)['posterNumber'], 'T5B-SPCA-9');
    });

    test('a limit between the short and middle sizes: sends the short form', () {
      final PosterRequest record = realisticRelease();
      final int medium = encodedLength(record.toQueueStatusMediumJson());
      final int short = encodedLength(record.toQueueStatusShortJson());
      for (final int limit in <int>[short, medium - 1]) {
        final Uint8List bytes = BleServerService.statusPayloadBytes(
          record,
          maxPayloadBytes: limit,
        );
        expect(bytes.length, lessThanOrEqualTo(limit), reason: 'limit $limit');
        expect(decode(bytes), record.toQueueStatusShortJson(), reason: 'limit $limit');
      }
    });

    test('a limit exactly the full size still sends the full payload', () {
      final PosterRequest record = realisticRelease();
      final int full = encodedLength(record.toQueueStatusJson());
      final Map<String, dynamic> sent = decode(
        BleServerService.statusPayloadBytes(record, maxPayloadBytes: full),
      );
      expect(sent, record.toQueueStatusJson());
      final Map<String, dynamic> cut = decode(
        BleServerService.statusPayloadBytes(record, maxPayloadBytes: full - 1),
      );
      expect(cut, record.toQueueStatusMediumJson());
    });

    test('a limit exactly the middle size sends the middle form', () {
      final PosterRequest record = realisticRelease();
      final int medium = encodedLength(record.toQueueStatusMediumJson());
      final Map<String, dynamic> sent = decode(
        BleServerService.statusPayloadBytes(record, maxPayloadBytes: medium),
      );
      expect(sent, record.toQueueStatusMediumJson());
    });
  });

  group('BleServerService.payloadLimitFromReported', () {
    test('Android reports the ATT MTU: 3 bytes of overhead come off', () {
      expect(BleServerService.payloadLimitFromReported(512, reportsAttMtu: true), 509);
      expect(BleServerService.payloadLimitFromReported(185, reportsAttMtu: true), 182);
      expect(BleServerService.payloadLimitFromReported(23, reportsAttMtu: true), 20);
    });

    test('Apple reports maximumUpdateValueLength: used as is', () {
      expect(BleServerService.payloadLimitFromReported(182, reportsAttMtu: false), 182);
      expect(BleServerService.payloadLimitFromReported(509, reportsAttMtu: false), 509);
    });
  });

  group('LongReadSnapshots (Characteristic C read snapshot per device)', () {
    Uint8List bytesOf(String text) => Uint8List.fromList(utf8.encode(text));

    test('a change between offset 0 and a later offset does not change the bytes served', () {
      final LongReadSnapshots snapshots = LongReadSnapshots();
      String source = 'first value, long enough to need two reads';
      Uint8List encode() => bytesOf(source);

      final Uint8List atZero = snapshots.bytesFor('dev-1', 0, encode);
      source = 'second value, changed in the middle of the long read';
      final Uint8List later = snapshots.bytesFor('dev-1', 22, encode);

      expect(later, same(atZero));
      expect(utf8.decode(later), 'first value, long enough to need two reads');

      // Served through bytesFromOffset, the parts join into the first value.
      final List<int> rebuilt = <int>[
        ...bytesFromOffset(atZero, 0).take(22),
        ...bytesFromOffset(later, 22),
      ];
      expect(utf8.decode(rebuilt), 'first value, long enough to need two reads');
    });

    test('a new offset-0 read takes a fresh snapshot', () {
      final LongReadSnapshots snapshots = LongReadSnapshots();
      String source = 'old';
      Uint8List encode() => bytesOf(source);

      snapshots.bytesFor('dev-1', 0, encode);
      source = 'new';
      expect(utf8.decode(snapshots.bytesFor('dev-1', 0, encode)), 'new');
      source = 'newer';
      expect(utf8.decode(snapshots.bytesFor('dev-1', 1, encode)), 'new');
    });

    test('separate devices have separate snapshots', () {
      final LongReadSnapshots snapshots = LongReadSnapshots();
      String source = 'for device one';
      Uint8List encode() => bytesOf(source);

      snapshots.bytesFor('dev-1', 0, encode);
      source = 'for device two';
      snapshots.bytesFor('dev-2', 0, encode);
      source = 'changed again';

      expect(utf8.decode(snapshots.bytesFor('dev-1', 4, encode)), 'for device one');
      expect(utf8.decode(snapshots.bytesFor('dev-2', 4, encode)), 'for device two');
    });

    test('a later offset with no snapshot encodes fresh and keeps nothing', () {
      final LongReadSnapshots snapshots = LongReadSnapshots();
      int calls = 0;
      Uint8List encode() {
        calls++;
        return bytesOf('value $calls');
      }

      expect(utf8.decode(snapshots.bytesFor('dev-1', 3, encode)), 'value 1');
      expect(snapshots.hasSnapshot('dev-1'), isFalse);
      expect(utf8.decode(snapshots.bytesFor('dev-1', 3, encode)), 'value 2');
    });

    test('drop forgets one device; clear forgets all', () {
      final LongReadSnapshots snapshots = LongReadSnapshots();
      Uint8List encode() => bytesOf('x');
      snapshots.bytesFor('dev-1', 0, encode);
      snapshots.bytesFor('dev-2', 0, encode);

      snapshots.drop('dev-1');
      expect(snapshots.hasSnapshot('dev-1'), isFalse);
      expect(snapshots.hasSnapshot('dev-2'), isTrue);

      snapshots.clear();
      expect(snapshots.hasSnapshot('dev-2'), isFalse);
    });
  });

  group('BleServerService.sameUuid', () {
    test('a 4-character id matches its full Bluetooth base UUID', () {
      expect(
        BleServerService.sameUuid('A002', BleServerService.queueStatusCharacteristicUuid),
        isTrue,
      );
      expect(
        BleServerService.sameUuid(BleServerService.fullQueueSyncCharacteristicUuid, 'a003'),
        isTrue,
      );
    });

    test('an 8-character id matches its full Bluetooth base UUID', () {
      expect(
        BleServerService.sameUuid('0000a001', BleServerService.requestCharacteristicUuid),
        isTrue,
      );
    });

    test('case is ignored', () {
      expect(
        BleServerService.sameUuid(
          '0000a002-0000-1000-8000-00805f9b34fb',
          BleServerService.queueStatusCharacteristicUuid,
        ),
        isTrue,
      );
    });

    test('a different id does not match', () {
      expect(
        BleServerService.sameUuid('A001', BleServerService.queueStatusCharacteristicUuid),
        isFalse,
      );
      expect(
        BleServerService.sameUuid(
          '0000A002-0000-1000-8000-00805F9B34FC',
          BleServerService.queueStatusCharacteristicUuid,
        ),
        isFalse,
      );
      expect(
        BleServerService.sameUuid('A002', '0000A002-0000-1000-8000-00805F9B34FC'),
        isFalse,
      );
    });
  });

  group('BleServerService.smallestLimit (payload limit per device)', () {
    test('no devices: no limit', () {
      expect(BleServerService.smallestLimit(<int>[]), isNull);
    });

    test('one device: its limit', () {
      expect(BleServerService.smallestLimit(<int>[509]), 509);
    });

    test('several devices: the smallest applies', () {
      expect(BleServerService.smallestLimit(<int>[509, 182, 244]), 182);
    });

    test('removing the smallest device raises the limit to the next', () {
      final Map<String, int> limits = <String, int>{'a': 509, 'b': 182};
      expect(BleServerService.smallestLimit(limits.values), 182);
      limits.remove('b');
      expect(BleServerService.smallestLimit(limits.values), 509);
      limits.remove('a');
      expect(BleServerService.smallestLimit(limits.values), isNull);
    });
  });

  // Work order poster-runner-2026-12-02-05, criterion 3. After a hot restart
  // on the Mac, the plugin reported a failed start ("Advertising has already
  // started.") while the platform was still advertising, and every status
  // update was refused. The plugin is stood in for by queryAdvertising.
  group('advertising already started', () {
    late int queries;
    BleServerService server({required bool? platform, bool queryThrows = false}) {
      queries = 0;
      return BleServerService(
        queryAdvertising: () async {
          queries++;
          if (queryThrows) throw StateError('no plugin');
          return platform;
        },
      );
    }

    test('Apple "already started" while the platform advertises counts as advertising', () async {
      final BleServerService s = server(platform: true);
      await s.handleAdvertisingStatusUpdate(false, 'Advertising has already started.');
      expect(s.isAdvertising, isTrue);
      // No client subscribed: the update is left for the reconnect, not refused
      // as not advertising.
      await expectLater(
        s.sendStatusUpdate(realisticRelease()),
        throwsA(isA<NoStatusSubscriberException>()),
      );
    });

    test('Android "Already started" while the platform advertises counts as advertising', () async {
      final BleServerService s = server(platform: true);
      await s.handleAdvertisingStatusUpdate(false, 'Already started');
      expect(s.isAdvertising, isTrue);
    });

    test('a failed start the platform confirms is not advertising: sends are refused', () async {
      final BleServerService s = server(platform: false);
      await s.handleAdvertisingStatusUpdate(false, 'Too many advertisers');
      expect(s.isAdvertising, isFalse);
      await expectLater(s.sendStatusUpdate(realisticRelease()), throwsStateError);
    });

    test('a query that fails counts as not advertising', () async {
      final BleServerService s = server(platform: true, queryThrows: true);
      await s.handleAdvertisingStatusUpdate(false, 'Advertising has already started.');
      expect(s.isAdvertising, isFalse);
      await expectLater(s.sendStatusUpdate(realisticRelease()), throwsStateError);
    });

    test('a plain start or stop is taken as reported, without asking', () async {
      final BleServerService s = server(platform: false);
      await s.handleAdvertisingStatusUpdate(true, null);
      expect(s.isAdvertising, isTrue);
      await s.handleAdvertisingStatusUpdate(false, null);
      expect(s.isAdvertising, isFalse);
      expect(queries, 0);
    });

    test('with no report at all, a send is refused without asking (Android caches its answer)', () async {
      final BleServerService s = server(platform: true);
      await expectLater(s.sendStatusUpdate(realisticRelease()), throwsStateError);
      expect(queries, 0);
    });

    test('a platform answer that comes back after a newer report is ignored', () async {
      final Completer<bool?> answer = Completer<bool?>();
      final BleServerService s = BleServerService(queryAdvertising: () => answer.future);
      final Future<void> failed = s.handleAdvertisingStatusUpdate(false, 'Already started');
      await s.handleAdvertisingStatusUpdate(false, null); // a stop reported meanwhile
      answer.complete(true);
      await failed;
      expect(s.isAdvertising, isFalse);
    });
  });

  // A status update counts as sent only when a Front Desk is subscribed to
  // Characteristic B. The plugin's send is stood in for by updateCharacteristic.
  group('subscribers to Queue Status (B)', () {
    const String b = BleServerService.queueStatusCharacteristicUuid;
    late List<String> sentOn;
    late List<Uint8List> sentValues;
    late List<String> subscribed;

    Future<BleServerService> advertisingServer() async {
      sentOn = <String>[];
      sentValues = <Uint8List>[];
      subscribed = <String>[];
      final BleServerService s = BleServerService(
        queryAdvertising: () async => true,
        updateCharacteristic: (String characteristicId, Uint8List value) async {
          sentOn.add(characteristicId);
          sentValues.add(value);
        },
      );
      s.onStatusSubscribed = subscribed.add;
      await s.handleAdvertisingStatusUpdate(true, null);
      return s;
    }

    test('subscribe adds the device and calls onStatusSubscribed; unsubscribe removes it', () async {
      final BleServerService s = await advertisingServer();
      expect(s.hasStatusSubscriber, isFalse);
      s.handleSubscriptionChange('fd-1', b, true, null);
      expect(s.hasStatusSubscriber, isTrue);
      expect(subscribed, <String>['fd-1']);
      s.handleSubscriptionChange('fd-1', b, false, null);
      expect(s.hasStatusSubscriber, isFalse);
      expect(subscribed, <String>['fd-1']);
    });

    test('the short UUID form (A002, any case) counts as B', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', 'a002', true, null);
      expect(s.hasStatusSubscriber, isTrue);
      s.handleSubscriptionChange('fd-1', 'A002', false, null);
      expect(s.hasStatusSubscriber, isFalse);
    });

    test('other characteristics are ignored', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', BleServerService.requestCharacteristicUuid, true, null);
      s.handleSubscriptionChange('fd-1', BleServerService.fullQueueSyncCharacteristicUuid, true, null);
      expect(s.hasStatusSubscriber, isFalse);
      expect(subscribed, isEmpty);
      s.handleSubscriptionChange('fd-1', b, true, null);
      s.handleSubscriptionChange('fd-1', 'A003', false, null);
      expect(s.hasStatusSubscriber, isTrue);
    });

    test('a disconnect removes that device only; an empty device id removes all', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', b, true, null);
      s.handleSubscriptionChange('fd-2', b, true, null);
      s.handleConnectionStateChange('fd-1', false);
      expect(s.hasStatusSubscriber, isTrue);
      s.handleConnectionStateChange('fd-2', false);
      expect(s.hasStatusSubscriber, isFalse);

      s.handleSubscriptionChange('fd-1', b, true, null);
      s.handleSubscriptionChange('fd-2', b, true, null);
      s.handleConnectionStateChange('', false);
      expect(s.hasStatusSubscriber, isFalse);
    });

    test('a connected client that is not subscribed does not count', () async {
      final BleServerService s = await advertisingServer();
      s.handleConnectionStateChange('fd-1', true);
      expect(s.isClientConnected, isTrue);
      expect(s.hasStatusSubscriber, isFalse);
    });

    test('with no subscriber, a send throws and nothing reaches the plugin', () async {
      final BleServerService s = await advertisingServer();
      s.handleConnectionStateChange('fd-1', true);
      await expectLater(
        s.sendStatusUpdate(realisticRelease()),
        throwsA(isA<NoStatusSubscriberException>()),
      );
      expect(sentOn, isEmpty);
    });

    test('not advertising is still refused first, as before', () async {
      final BleServerService s = BleServerService(
        queryAdvertising: () async => false,
        updateCharacteristic: (String characteristicId, Uint8List value) async {},
      );
      await expectLater(s.sendStatusUpdate(realisticRelease()), throwsStateError);
    });

    test('with a subscriber, a send goes to the plugin on B with the payload', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', b, true, null);
      await s.sendStatusUpdate(realisticRelease());
      expect(sentOn, <String>[b]);
      expect(decode(sentValues.single), realisticRelease().toQueueStatusJson());
    });

    test('Bluetooth not powered on forgets the subscribers and the payload limits', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', b, true, null);
      s.handleMtuChange('fd-1', 185);
      expect(s.maxPayloadBytes, isNotNull);

      s.handleBleStateChange(true);
      expect(s.hasStatusSubscriber, isTrue);
      expect(s.maxPayloadBytes, isNotNull);

      s.handleBleStateChange(false);
      expect(s.hasStatusSubscriber, isFalse);
      expect(s.maxPayloadBytes, isNull);
      await expectLater(
        s.sendStatusUpdate(realisticRelease()),
        throwsA(isA<NoStatusSubscriberException>()),
      );
      expect(sentOn, isEmpty);
    });

    test('stopping advertising forgets the subscribers', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', b, true, null);
      await s.stopAdvertising(); // the plugin call fails in a test; caught and logged
      expect(s.hasStatusSubscriber, isFalse);
    });

    test('after the subscriber unsubscribes, the next send throws again', () async {
      final BleServerService s = await advertisingServer();
      s.handleSubscriptionChange('fd-1', b, true, null);
      await s.sendStatusUpdate(realisticRelease());
      s.handleSubscriptionChange('fd-1', b, false, null);
      await expectLater(
        s.sendStatusUpdate(realisticRelease()),
        throwsA(isA<NoStatusSubscriberException>()),
      );
      expect(sentOn, hasLength(1));
    });
  });
}
