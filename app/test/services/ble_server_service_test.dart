import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/services/ble_server_service.dart';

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

    test('an offset past the end is an error with an empty value', () {
      final result = BleServerService.readResultAtOffset(data, data.length + 1);
      expect(result.status, isNot(0));
      expect(result.status, isNotNull);
      expect(result.value, isEmpty);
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
}
