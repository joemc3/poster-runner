import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/services/ble_server_service.dart';

/// Payload limit at the 512-byte MTU the Front Desk requests (512 minus 3).
const int fullMtuLimit = 509;

/// Payload limit at an MTU of 185, which an Apple central may choose (185 minus 3).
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
      final int short = encodedLength(record.toQueueStatusShortJson());

      // Recorded for the plan and the hardware checklist.
      // ignore: avoid_print
      print('Queue Status payload: full $full bytes, short $short bytes');

      expect(full, lessThanOrEqualTo(fullMtuLimit));
      expect(short, lessThan(full));
      expect(full, greaterThan(appleMtuLimit));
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

    test('limit 182: sends the short form', () {
      final PosterRequest record = realisticRelease();
      final Uint8List bytes = BleServerService.statusPayloadBytes(
        record,
        maxPayloadBytes: appleMtuLimit,
      );
      expect(bytes.length, lessThanOrEqualTo(appleMtuLimit));
      expect(decode(bytes), record.toQueueStatusShortJson());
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
      expect(cut, record.toQueueStatusShortJson());
    });
  });
}
