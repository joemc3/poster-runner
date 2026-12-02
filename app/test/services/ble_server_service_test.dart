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

  group('BleServerService.readResultAtOffset (Characteristic C long read)', () {
    final Uint8List data = Uint8List.fromList(List<int>.generate(300, (int i) => i % 256));

    test('offset 0 returns the whole value', () {
      final result = BleServerService.readResultAtOffset(data, 0);
      expect(result.status, 0);
      expect(result.offset, 0);
      expect(result.value, data);
    });

    test('a mid offset returns the rest from that offset', () {
      final result = BleServerService.readResultAtOffset(data, 179);
      expect(result.status, 0);
      expect(result.offset, 179);
      expect(result.value, data.sublist(179));
      expect(result.value.length, 121);
    });

    test('an offset equal to the length returns an empty value', () {
      final result = BleServerService.readResultAtOffset(data, data.length);
      expect(result.status, 0);
      expect(result.offset, data.length);
      expect(result.value, isEmpty);
    });

    // ble_peripheral 2.4.0 ignores `status` on a read reply and turns a null
    // result into a [0x00] success (lib/src/pigeon/ble_callback_handler.dart),
    // so an empty success is what the client gets either way; say so plainly.
    test('an offset past the end, or negative, is an empty success', () {
      for (final int offset in <int>[data.length + 1, data.length + 500, -1]) {
        final result = BleServerService.readResultAtOffset(data, offset);
        expect(result.status, 0, reason: 'offset $offset');
        expect(result.offset, offset, reason: 'offset $offset');
        expect(result.value, isEmpty, reason: 'offset $offset');
      }
    });

    test('the parts read in order rebuild the value', () {
      final List<int> rebuilt = <int>[];
      int offset = 0;
      while (true) {
        final result = BleServerService.readResultAtOffset(data, offset);
        expect(result.status, 0);
        if (result.value.isEmpty) break;
        // A client takes at most MTU minus 1 bytes per read; 184 at an MTU of 185.
        final List<int> part = result.value.take(184).toList();
        rebuilt.addAll(part);
        offset += part.length;
        if (part.length < 184) break;
      }
      expect(rebuilt, data);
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

      // Served through readResultAtOffset, the parts join into the first value.
      final List<int> rebuilt = <int>[
        ...BleServerService.readResultAtOffset(atZero, 0).value.take(22),
        ...BleServerService.readResultAtOffset(later, 22).value,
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
}
