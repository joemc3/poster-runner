import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/services/full_queue_pages.dart';

import '../helpers/full_queue_radio.dart';

/// The records as the Front Desk should receive them: page order, fields on
/// the wire only, synced.
void expectSameRecords(List<PosterRequest> received, List<PosterRequest> serverList) {
  final List<PosterRequest> expected = pageOrder(serverList);
  expect(received.map((PosterRequest r) => r.uniqueId).toList(),
      expected.map((PosterRequest r) => r.uniqueId).toList());
  for (int i = 0; i < expected.length; i++) {
    final PosterRequest got = received[i];
    final PosterRequest want = expected[i];
    final String id = want.uniqueId;
    expect(got.uniqueId, want.uniqueId, reason: id);
    expect(got.posterNumber, want.posterNumber, reason: id);
    expect(got.timestampSent, want.timestampSent, reason: id);
    expect(got.timestampPulled, want.timestampPulled, reason: id);
    expect(got.status, want.status, reason: id);
    expect(got.isSynced, isTrue, reason: id);
    expect(got.releasedToBadge, isNull, reason: id);
    expect(got.orderId, isNull, reason: id);
    expect(got.posterTitle, isNull, reason: id);
    expect(got.source, isNull, reason: id);
  }
}

FullQueuePageServer serverOver(List<PosterRequest> list, {required int mtu}) => FullQueuePageServer(
      records: () => list,
      // The limit a device reports: the ATT MTU minus 3 (Android), or
      // maximumUpdateValueLength (Apple), the same number.
      budgetFor: (_) => pageBudget(mtu - 3),
    );

void main() {
  group('page budget', () {
    test('the reported limit, 182 when none, never more than 509', () {
      expect(pageBudget(null), 182);
      expect(pageBudget(182), 182);
      expect(pageBudget(244), 244);
      expect(pageBudget(509), 509);
      expect(pageBudget(514), 509);
    });
  });

  group('page request', () {
    test('encodes and parses the cursor', () {
      expect(utf8.decode(encodePageRequest('')), '{"after":""}');
      const String id = '3f2b8c1e-9d4a-4f6b-a2e7-5c0d18b9e4f3';
      expect(parsePageRequest(encodePageRequest(id)), id);
      expect(encodePageRequest(id).length, lessThan(50));
    });

    test('a malformed request parses to null', () {
      for (final String bad in <String>['', 'not json', '[]', '{"after": 3}', '{"before": ""}']) {
        expect(parsePageRequest(utf8.encode(bad)), isNull, reason: bad);
      }
      expect(parsePageRequest(<int>[0xff, 0xfe]), isNull);
    });
  });

  group('FullQueuePageServer', () {
    final RecordFactory make = RecordFactory(7);
    final List<PosterRequest> list = <PosterRequest>[
      for (int i = 0; i < 6; i++) make.fulfilled(),
      for (int i = 0; i < 4; i++) make.active(),
    ];

    test('a read with no page request gets the first page', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      final FullQueuePage page = parsePage(server.handleRead('dev', 0));
      expect(page.items.first.uniqueId, pageOrder(list).first.uniqueId);
      expect(page.more, isTrue);
    });

    // A write that does not parse and does not end in `}` is taken as the
    // first part of a long write (see "long page requests"), so it is not
    // refused; the cursor is cleared.
    test('a page request that does not parse clears the cursor, so a read cannot skip', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      expect(server.handleWrite('dev', 0, encodePageRequest(pageOrder(list)[3].uniqueId)), isTrue);
      expect(server.handleWrite('dev', 0, utf8.encode('{"after":')), isTrue);
      expect(server.cursorOf('dev'), isNull);
      // The first page, not the page after the older cursor.
      expect(parsePage(server.handleRead('dev', 0)).items.first.uniqueId, pageOrder(list).first.uniqueId);
    });

    test('each device has its own cursor; drop forgets it', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      final List<PosterRequest> ordered = pageOrder(list);
      server.handleWrite('dev-1', 0, encodePageRequest(ordered[2].uniqueId));
      server.handleWrite('dev-2', 0, encodePageRequest(ordered[5].uniqueId));
      expect(parsePage(server.handleRead('dev-1', 0)).items.first.uniqueId, ordered[3].uniqueId);
      expect(parsePage(server.handleRead('dev-2', 0)).items.first.uniqueId, ordered[6].uniqueId);

      server.drop('dev-1');
      expect(server.cursorOf('dev-1'), isNull);
      expect(parsePage(server.handleRead('dev-1', 0)).items.first.uniqueId, ordered[0].uniqueId);
      expect(server.cursorOf('dev-2'), ordered[5].uniqueId);
    });

    test('the parts of one long page come from one snapshot', () {
      final List<PosterRequest> changing = List<PosterRequest>.of(list);
      final FullQueuePageServer server = FullQueuePageServer(
        records: () => changing,
        budgetFor: (_) => 509,
      );
      final Uint8List whole = server.handleRead('dev', 0);
      changing.clear(); // the list changes between Read and Read Blob
      final Uint8List rest = server.handleRead('dev', 22);
      expect(<int>[...whole.sublist(0, 22), ...rest], whole);
    });

    test('a fulfilled record wins over an active copy of the same uniqueId', () {
      final PosterRequest released = make.fulfilled();
      final PosterRequest staleActive = released.copyWith(
        status: RequestStatus.pending,
        timestampPulled: null,
      );
      final List<PosterRequest> withDuplicate = <PosterRequest>[
        staleActive,
        ...list,
        released,
      ];
      expect(pageOrder(withDuplicate), hasLength(list.length + 1));
      final PosterRequest kept =
          pageOrder(withDuplicate).firstWhere((PosterRequest r) => r.uniqueId == released.uniqueId);
      expect(kept.status, RequestStatus.fulfilled);
      expect(pageOrder(<PosterRequest>[released, staleActive]).single.status, RequestStatus.fulfilled);
    });
  });

  // Review round 1, finding 1: at an MTU of 23 a page request with a uniqueId
  // (48 bytes) is longer than one write (20 bytes) and arrives in parts.
  group('long page requests', () {
    final RecordFactory make = RecordFactory(11);
    final List<PosterRequest> list = <PosterRequest>[
      for (int i = 0; i < 6; i++) make.fulfilled(),
      for (int i = 0; i < 3; i++) make.active(),
    ];

    test('at MTU 23 a list of several records reads whole, requests sent in parts', () async {
      final StandInRadio radio = StandInRadio(serverOver(list, mtu: 23), mtu: 23);

      final List<PosterRequest> received = await radio.readAll();

      expectSameRecords(received, list);
      expect(radio.pages, greaterThan(1));
      expect(radio.laterWriteParts, greaterThan(0));
    });

    test('the parts join into one request; the cursor is set once it parses', () {
      final FullQueuePageServer server = serverOver(list, mtu: 23);
      final String id = pageOrder(list)[2].uniqueId;
      final List<int> request = encodePageRequest(id);

      expect(server.handleWrite('dev', 0, request.sublist(0, 20)), isTrue);
      expect(server.cursorOf('dev'), isNull);
      expect(server.handleWrite('dev', 20, request.sublist(20, 40)), isTrue);
      expect(server.cursorOf('dev'), isNull);
      expect(server.handleWrite('dev', 40, request.sublist(40)), isTrue);
      expect(server.cursorOf('dev'), id);
      expect(parsePage(server.handleRead('dev', 0)).items.first.uniqueId, pageOrder(list)[3].uniqueId);
    });

    test('a part at a wrong offset is refused and clears the cursor', () {
      final FullQueuePageServer server = serverOver(list, mtu: 23);
      final String first = pageOrder(list).first.uniqueId;
      expect(server.handleWrite('dev', 0, encodePageRequest(first)), isTrue);

      final List<int> request = encodePageRequest(pageOrder(list)[4].uniqueId);
      expect(server.handleWrite('dev', 0, request.sublist(0, 20)), isTrue);
      // A gap: the next part should be at offset 20.
      expect(server.handleWrite('dev', 25, request.sublist(25, 40)), isFalse);
      expect(server.cursorOf('dev'), isNull);
      // The request so far was dropped: the part that would have followed is refused too.
      expect(server.handleWrite('dev', 20, request.sublist(20, 40)), isFalse);
      expect(server.cursorOf('dev'), isNull);
      // With no request started, a part above offset 0 is refused.
      expect(server.handleWrite('other', 20, request.sublist(20, 40)), isFalse);
      expect(server.cursorOf('other'), isNull);
    });

    test('a new offset-0 write starts the request again', () {
      final FullQueuePageServer server = serverOver(list, mtu: 23);
      final String abandonedId = pageOrder(list)[1].uniqueId;
      final String id = pageOrder(list)[5].uniqueId;
      final List<int> abandoned = encodePageRequest(abandonedId);
      final List<int> request = encodePageRequest(id);

      expect(server.handleWrite('dev', 0, abandoned.sublist(0, 20)), isTrue);
      expect(server.handleWrite('dev', 20, abandoned.sublist(20, 40)), isTrue);
      // A new request before the first is whole: the parts so far are thrown away.
      expect(server.handleWrite('dev', 0, request.sublist(0, 20)), isTrue);
      expect(server.handleWrite('dev', 20, request.sublist(20, 40)), isTrue);
      expect(server.handleWrite('dev', 40, request.sublist(40)), isTrue);
      expect(server.cursorOf('dev'), id);
    });

    test('drop forgets the parts of a request with the cursor', () {
      final FullQueuePageServer server = serverOver(list, mtu: 23);
      final String id = pageOrder(list)[3].uniqueId;
      final List<int> request = encodePageRequest(id);
      expect(server.handleWrite('dev', 0, encodePageRequest(pageOrder(list).first.uniqueId)), isTrue);
      expect(server.handleWrite('dev', 0, request.sublist(0, 20)), isTrue);

      server.drop('dev');

      expect(server.cursorOf('dev'), isNull);
      // The parts were dropped, so the rest of the request has nothing to join.
      expect(server.handleWrite('dev', 20, request.sublist(20, 40)), isFalse);
      expect(server.cursorOf('dev'), isNull);
    });
  });

  // Review round 2, findings 3 and 4: a whole malformed request is refused,
  // a request may not grow past 512 bytes, and a request that stops parsing
  // has no cursor.
  group('page requests refused or cleared', () {
    final RecordFactory make = RecordFactory(13);
    final List<PosterRequest> list = <PosterRequest>[
      for (int i = 0; i < 6; i++) make.fulfilled(),
      for (int i = 0; i < 3; i++) make.active(),
    ];

    test('a whole malformed request (ends in }) at offset 0 is refused; the cursor stays cleared', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      for (final String bad in <String>['{"after": 3}', '{"before": ""}', '{}', 'nonsense}']) {
        expect(server.handleWrite('dev', 0, encodePageRequest(pageOrder(list)[2].uniqueId)), isTrue);
        expect(server.handleWrite('dev', 0, utf8.encode(bad)), isFalse, reason: bad);
        expect(server.cursorOf('dev'), isNull, reason: bad);
        // Refused, so nothing is kept to append to.
        expect(server.handleWrite('dev', bad.length, utf8.encode('x')), isFalse, reason: bad);
      }
      expect(parsePage(server.handleRead('dev', 0)).items.first.uniqueId, pageOrder(list).first.uniqueId);
    });

    test('a part that takes the request past 512 bytes is refused and the request dropped', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      expect(kMaxPageRequestBytes, 512);

      // One write over the cap.
      expect(server.handleWrite('dev', 0, List<int>.filled(513, 0x20)), isFalse);
      expect(server.cursorOf('dev'), isNull);

      // Parts up to exactly 512 bytes are taken; the next byte is refused.
      final List<int> start = utf8.encode('{"after":"');
      expect(server.handleWrite('dev', 0, start), isTrue);
      expect(server.handleWrite('dev', start.length, List<int>.filled(512 - start.length, 0x61)), isTrue);
      expect(server.handleWrite('dev', 512, <int>[0x61]), isFalse);
      expect(server.cursorOf('dev'), isNull);
      // Dropped: the part that would have followed has nothing to join.
      expect(server.handleWrite('dev', 512, <int>[0x61]), isFalse);

      // A whole request of exactly 512 bytes is taken.
      final String id = 'a' * (512 - encodePageRequest('').length);
      final Uint8List atCap = encodePageRequest(id);
      expect(atCap.length, 512);
      expect(server.handleWrite('dev', 0, atCap), isTrue);
      expect(server.cursorOf('dev'), id);
    });

    test('a part appended after a request parsed, that breaks it, clears the cursor', () {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      final Uint8List request = encodePageRequest(pageOrder(list)[3].uniqueId);
      expect(server.handleWrite('dev', 0, request), isTrue);
      expect(server.cursorOf('dev'), pageOrder(list)[3].uniqueId);

      expect(server.handleWrite('dev', request.length, utf8.encode('x')), isTrue);
      expect(server.cursorOf('dev'), isNull);
      // The first page, not the page after the older cursor.
      expect(parsePage(server.handleRead('dev', 0)).items.first.uniqueId, pageOrder(list).first.uniqueId);
    });
  });

  // Review round 2, finding 5: the read path at every kind of offset, through
  // bytesFromOffset and FullQueuePageServer.handleRead.
  group('reads at an offset', () {
    final Uint8List data = Uint8List.fromList(List<int>.generate(300, (int i) => i % 256));

    test('bytesFromOffset: offset 0 is the whole value, a mid offset the rest', () {
      expect(bytesFromOffset(data, 0), data);
      final Uint8List rest = bytesFromOffset(data, 179);
      expect(rest, data.sublist(179));
      expect(rest.length, 121);
    });

    test('bytesFromOffset: at the end, past it, or negative is empty', () {
      for (final int offset in <int>[data.length, data.length + 1, data.length + 500, -1]) {
        expect(bytesFromOffset(data, offset), isEmpty, reason: 'offset $offset');
      }
    });

    test('bytesFromOffset returns a copy, not a view', () {
      final Uint8List source = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final Uint8List rest = bytesFromOffset(source, 1);
      source[2] = 99;
      expect(rest, <int>[2, 3, 4]);
    });

    test('bytesFromOffset: the parts read in order rebuild the value', () {
      final List<int> rebuilt = <int>[];
      int offset = 0;
      while (true) {
        final Uint8List rest = bytesFromOffset(data, offset);
        if (rest.isEmpty) break;
        // A client takes at most MTU minus 1 bytes per read; 184 at an MTU of 185.
        final List<int> part = rest.take(184).toList();
        rebuilt.addAll(part);
        offset += part.length;
        if (part.length < 184) break;
      }
      expect(rebuilt, data);
    });

    test('handleRead: offset 0, a mid offset, the end, past the end and negative', () {
      final RecordFactory make = RecordFactory(17);
      final List<PosterRequest> list = <PosterRequest>[for (int i = 0; i < 8; i++) make.fulfilled()];
      final FullQueuePageServer server = FullQueuePageServer(records: () => list, budgetFor: (_) => 509);

      final Uint8List page = server.handleRead('dev', 0);
      expect(page, encodePage(list, '', 509));
      expect(page.length, greaterThan(100));
      expect(server.handleRead('dev', 100), page.sublist(100));
      expect(server.handleRead('dev', page.length), isEmpty);
      expect(server.handleRead('dev', page.length + 1), isEmpty);
      expect(server.handleRead('dev', -1), isEmpty);
    });
  });

  // Work order criterion 2: 500 fulfilled and 50 active records read whole at
  // MTU 185 and 512, field by field, every page within its budget.
  group('C2: a long list reads whole', () {
    final RecordFactory make = RecordFactory();
    final List<PosterRequest> list = <PosterRequest>[
      for (int i = 0; i < 500; i++) make.fulfilled(),
      for (int i = 0; i < 50; i++) make.active(),
    ];

    for (final int mtu in <int>[185, 512]) {
      test('550 records at MTU $mtu', () async {
        final StandInRadio radio = StandInRadio(serverOver(list, mtu: mtu), mtu: mtu);

        final List<PosterRequest> received = await radio.readAll();

        expect(received, hasLength(550));
        expectSameRecords(received, list);
        final int budget = pageBudget(mtu - 3);
        for (final int size in radio.pageSizes) {
          expect(size, lessThanOrEqualTo(budget));
          expect(size, lessThan(mtu - 1)); // one read response, no Read Blob
        }
        expect(radio.readBlobs, 0);
        debugPrint('C2 MTU $mtu: ${received.length} records in ${radio.pages} pages, '
            'largest page ${radio.largestPage} bytes (budget $budget)');
      });
    }

    test('550 records at MTU 23 with no reported limit: pages read with Read Blob', () async {
      final FullQueuePageServer server = FullQueuePageServer(
        records: () => list,
        budgetFor: (_) => pageBudget(null),
      );
      final StandInRadio radio = StandInRadio(server, mtu: 23);

      final List<PosterRequest> received = await radio.readAll();

      expectSameRecords(received, list);
      expect(radio.readBlobs, greaterThan(0));
      for (final int size in radio.pageSizes) {
        expect(size, lessThanOrEqualTo(182));
      }
    });

    test('duplicates in the server list come out once, fulfilled', () async {
      final List<PosterRequest> withDuplicates = <PosterRequest>[
        ...list,
        for (final PosterRequest r in list.take(5))
          r.copyWith(status: RequestStatus.pending, timestampPulled: null),
      ];
      final StandInRadio radio = StandInRadio(serverOver(withDuplicates, mtu: 185), mtu: 185);

      final List<PosterRequest> received = await radio.readAll();

      expect(received, hasLength(550));
      expectSameRecords(received, withDuplicates);
    });
  });

  // Work order criterion 4, at the protocol level: a drop mid-read fails the
  // read; a second read from the start gives the whole list once.
  group('C4: a drop mid-read', () {
    final RecordFactory make = RecordFactory(4);
    final List<PosterRequest> list = <PosterRequest>[
      for (int i = 0; i < 30; i++) make.fulfilled(),
      for (int i = 0; i < 5; i++) make.active(),
    ];

    test('the read throws, and a second read gives the whole list once', () async {
      final FullQueuePageServer server = serverOver(list, mtu: 185);
      final StandInRadio radio = StandInRadio(server, mtu: 185, dropAfterPages: 7);

      await expectLater(radio.readAll(), throwsA(isA<RadioDropped>()));
      expect(radio.pages, 7);
      // The server still holds the stale cursor; the next read's first request overwrites it.
      expect(server.cursorOf('front-desk'), isNotEmpty);

      radio.dropAfterPages = null;
      final List<PosterRequest> again = await radio.readAll();
      expectSameRecords(again, list);
      expect(again.map((PosterRequest r) => r.uniqueId).toSet(), hasLength(again.length));
    });
  });

  // Work order criterion 5: short lists read whole; the loop cannot run away.
  group('C5: short lists and the loop guards', () {
    final RecordFactory make = RecordFactory(5);

    for (final int count in <int>[0, 1, 2]) {
      test('$count records read whole', () async {
        final List<PosterRequest> list = <PosterRequest>[
          for (int i = 0; i < count; i++) i.isEven ? make.fulfilled() : make.active(),
        ];
        for (final int mtu in <int>[185, 512]) {
          final StandInRadio radio = StandInRadio(serverOver(list, mtu: mtu), mtu: mtu);
          final List<PosterRequest> received = await radio.readAll();
          expectSameRecords(received, list);
          expect(radio.pages, greaterThanOrEqualTo(1));
        }
      });
    }

    test('an empty list is one page: no items, more false', () {
      expect(utf8.decode(encodePage(<PosterRequest>[], '', 182)), '{"items":[],"more":false}');
    });

    test('a record larger than the budget still goes, alone on its page', () {
      final PosterRequest big = make.fulfilled().copyWith(posterNumber: 'X' * 300);
      final List<PosterRequest> list = <PosterRequest>[big, make.fulfilled()];
      final FullQueuePage page = parsePage(encodePage(list, '', 182));
      expect(page.items, hasLength(1));
      expect(page.more, isTrue);
    });

    Future<List<PosterRequest>> readFrom(List<String> pages) {
      int next = 0;
      return readAllPages(
        write: (_) async {},
        read: () async => utf8.encode(pages[next++]),
      );
    }

    test('a page with no items that says more is an error', () async {
      await expectLater(
        readFrom(<String>['{"items":[],"more":true}']),
        throwsA(isA<FullQueueReadException>()),
      );
    });

    test('a page whose last uniqueId is not past the cursor is an error', () async {
      const String item = '["b","A1","2026-12-02T09:00:00.000","2026-12-02T09:30:00.000","fulfilled"]';
      // The same page twice: the second does not move past the cursor.
      await expectLater(
        readFrom(<String>['{"items":[$item],"more":true}', '{"items":[$item],"more":true}']),
        throwsA(isA<FullQueueReadException>()),
      );
    });

    test('a malformed page is an error', () async {
      for (final String bad in <String>[
        '[]',
        '{"items":[],"more":"no"}',
        '{"items":[["a","A1"]],"more":false}',
        '{"items":[["a","A1","2026-12-02T09:00:00.000",null,"lost"]],"more":false}',
      ]) {
        await expectLater(readFrom(<String>[bad]), throwsA(isA<FormatException>()), reason: bad);
      }
    });
  });
}
