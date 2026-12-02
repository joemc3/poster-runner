import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/services/full_queue_pages.dart';

import '../helpers/hive_test_helper.dart';

const String badgeText = 'BEGIN:VCARD;FN:Ada Lovelace;EMAIL:ada@example.org;END:VCARD';

/// A realistic multi-line vCard badge, as a scanner delivers it.
const String vCardBadge = 'BEGIN:VCARD\n'
    'VERSION:3.0\n'
    'N:Lovelace;Ada;;;\n'
    'FN:Ada Lovelace\n'
    'ORG:Analytical Engine Society\n'
    'TITLE:Research Fellow\n'
    'EMAIL:ada@example.org\n'
    'TEL;TYPE=CELL:+1 555 0100 2000\n'
    'END:VCARD';

PosterRequest fullRecord() {
  return PosterRequest(
    uniqueId: 'id-1',
    posterNumber: 'A457',
    timestampSent: DateTime.utc(2026, 12, 2, 9),
    timestampPulled: DateTime.utc(2026, 12, 2, 9, 30),
    status: RequestStatus.fulfilled,
    isSynced: false,
    releasedToBadge: badgeText,
    orderId: 'ORDER-77',
    posterTitle: 'Graphene at scale',
    source: RequestSource.scan,
  );
}

void main() {
  group('PosterRequest wire format', () {
    test('toJson keeps exactly its keys and carries no local-only field', () {
      final Map<String, dynamic> json = fullRecord().toJson();
      expect(json.keys.toSet(), <String>{
        'uniqueId',
        'posterNumber',
        'timestampSent',
        'timestampPulled',
        'status',
      });
      expect(json.toString(), isNot(contains(badgeText)));
      expect(json.toString(), isNot(contains('ORDER-77')));
      expect(json.toString(), isNot(contains('Graphene at scale')));
    });

    test('toRequestCharacteristicJson keeps exactly its keys', () {
      final Map<String, dynamic> json = fullRecord().toRequestCharacteristicJson();
      expect(json.keys.toSet(), <String>{'uniqueId', 'posterNumber', 'timestampSent'});
      expect(json.toString(), isNot(contains(badgeText)));
    });

    test('toQueueStatusJson keeps exactly its keys', () {
      final Map<String, dynamic> json = fullRecord().toQueueStatusJson();
      expect(json.keys.toSet(), <String>{
        'uniqueId',
        'status',
        'timestampPulled',
        'posterNumber',
        'timestampSent',
      });
      expect(json.toString(), isNot(contains(badgeText)));
    });

    test('toQueueStatusJson carries the poster number and the time sent', () {
      final Map<String, dynamic> json = fullRecord().toQueueStatusJson();
      expect(json['posterNumber'], 'A457');
      expect(json['timestampSent'], DateTime.utc(2026, 12, 2, 9).toIso8601String());
      expect(json['timestampPulled'], DateTime.utc(2026, 12, 2, 9, 30).toIso8601String());
      expect(json['status'], 'fulfilled');
    });

    test('toQueueStatusMediumJson keeps exactly four keys, no timestampSent', () {
      final Map<String, dynamic> json = fullRecord().toQueueStatusMediumJson();
      expect(json.keys.toSet(), <String>{'uniqueId', 'status', 'timestampPulled', 'posterNumber'});
      expect(json['posterNumber'], 'A457');
      expect(json['timestampPulled'], DateTime.utc(2026, 12, 2, 9, 30).toIso8601String());
      expect(json.toString(), isNot(contains(badgeText)));
    });

    test('toQueueStatusShortJson keeps exactly the three keys of before', () {
      final Map<String, dynamic> json = fullRecord().toQueueStatusShortJson();
      expect(json.keys.toSet(), <String>{'uniqueId', 'status', 'timestampPulled'});
    });

    test('no BLE payload carries badge text, order ID, title, source or isSynced', () {
      final PosterRequest record = fullRecord().copyWith(
        releasedToBadge: vCardBadge,
        orderId: '006RSNA26',
        posterTitle: 'Graphene at scale',
      );
      final Map<String, Map<String, dynamic>> payloads = <String, Map<String, dynamic>>{
        'toJson': record.toJson(),
        'toRequestCharacteristicJson': record.toRequestCharacteristicJson(),
        'toQueueStatusJson': record.toQueueStatusJson(),
        'toQueueStatusMediumJson': record.toQueueStatusMediumJson(),
        'toQueueStatusShortJson': record.toQueueStatusShortJson(),
      };
      for (final MapEntry<String, Map<String, dynamic>> entry in payloads.entries) {
        final String encoded = jsonEncode(entry.value);
        expect(encoded, isNot(contains('Lovelace')), reason: entry.key);
        expect(encoded, isNot(contains('VCARD')), reason: entry.key);
        expect(encoded, isNot(contains('ada@example.org')), reason: entry.key);
        expect(encoded, isNot(contains('006RSNA26')), reason: entry.key);
        expect(encoded, isNot(contains('Graphene at scale')), reason: entry.key);
        for (final String key in <String>[
          'releasedToBadge',
          'orderId',
          'posterTitle',
          'source',
          'isSynced',
        ]) {
          expect(entry.value.containsKey(key), isFalse, reason: '${entry.key} has $key');
          expect(encoded, isNot(contains('"$key"')), reason: '${entry.key} has $key');
        }
      }
    });

    test('no Characteristic C page or page request carries badge text, order ID, title or source',
        () {
      final List<PosterRequest> records = <PosterRequest>[
        fullRecord().copyWith(
          uniqueId: '3f2b8c1e-9d4a-4f6b-a2e7-5c0d18b9e4f3',
          releasedToBadge: vCardBadge,
          orderId: '006RSNA26',
          posterTitle: 'Graphene at scale',
        ),
        fullRecord().copyWith(
          uniqueId: '7a1c0e52-3b8d-4e9f-9c21-d04f6a8b2e17',
          status: RequestStatus.pending,
          releasedToBadge: vCardBadge,
          orderId: '006RSNA26',
          posterTitle: 'Graphene at scale',
          source: RequestSource.frontDesk,
        ),
      ];
      final Map<String, List<int>> payloads = <String, List<int>>{
        'first page': encodePage(records, '', kDefaultPageBudget),
        'page after the first record': encodePage(records, records.first.uniqueId, kMaxPageBudget),
        'whole list on one page': encodePage(records, '', kMaxPageBudget),
        'first page request': encodePageRequest(''),
        'next page request': encodePageRequest(records.first.uniqueId),
      };
      for (final MapEntry<String, List<int>> entry in payloads.entries) {
        final String encoded = utf8.decode(entry.value);
        for (final String local in <String>[
          'Lovelace',
          'VCARD',
          'ada@example.org',
          '006RSNA26',
          'Graphene at scale',
          '"scan"',
          '"frontDesk"',
          'releasedToBadge',
          'orderId',
          'posterTitle',
          'source',
          'isSynced',
        ]) {
          expect(encoded, isNot(contains(local)), reason: '${entry.key} has $local');
        }
      }
      // Each page item is exactly the five wire fields.
      final List<dynamic> items =
          (jsonDecode(utf8.decode(encodePage(records, '', kMaxPageBudget))) as Map<String, dynamic>)['items']
              as List<dynamic>;
      expect(items, hasLength(2));
      for (final dynamic item in items) {
        expect(item, hasLength(5));
      }
      expect(items.first, <Object?>[
        '3f2b8c1e-9d4a-4f6b-a2e7-5c0d18b9e4f3',
        'A457',
        DateTime.utc(2026, 12, 2, 9).toIso8601String(),
        DateTime.utc(2026, 12, 2, 9, 30).toIso8601String(),
        'fulfilled',
      ]);
    });
  });

  group('PosterRequest value semantics', () {
    test('copyWith sets the new fields and keeps them when not given', () {
      final PosterRequest base = PosterRequest(
        uniqueId: 'id-1',
        posterNumber: 'A457',
        timestampSent: DateTime.utc(2026, 12, 2, 9),
        status: RequestStatus.pending,
      );
      final PosterRequest updated = base.copyWith(
        releasedToBadge: 'BADGE-1',
        orderId: 'ORDER-1',
        posterTitle: 'Title',
        source: RequestSource.frontDesk,
      );
      expect(updated.releasedToBadge, 'BADGE-1');
      expect(updated.orderId, 'ORDER-1');
      expect(updated.posterTitle, 'Title');
      expect(updated.source, RequestSource.frontDesk);

      final PosterRequest kept = updated.copyWith(status: RequestStatus.fulfilled);
      expect(kept.releasedToBadge, 'BADGE-1');
      expect(kept.source, RequestSource.frontDesk);
    });

    test('equality and hashCode include the new fields', () {
      expect(fullRecord(), fullRecord());
      expect(fullRecord().hashCode, fullRecord().hashCode);
      expect(fullRecord().copyWith(releasedToBadge: 'OTHER'), isNot(fullRecord()));
      expect(fullRecord().copyWith(source: RequestSource.frontDesk), isNot(fullRecord()));
    });
  });

  group('Hive round trip', () {
    late HiveTestEnvironment hive;

    setUp(() async {
      hive = await HiveTestEnvironment.create();
    });

    tearDown(() async {
      await hive.dispose();
    });

    test('a PosterRequest with every new field set survives a restart', () async {
      await hive.persistenceService.saveFulfilledRequest(fullRecord());
      await hive.restart();

      expect(hive.persistenceService.getFulfilledRequest('id-1'), fullRecord());
    });

    test('a PosterRequest with the new fields null survives a restart', () async {
      final PosterRequest plain = PosterRequest(
        uniqueId: 'id-2',
        posterNumber: 'B211',
        timestampSent: DateTime.utc(2026, 12, 2, 9),
        status: RequestStatus.sent,
        isSynced: true,
      );
      await hive.persistenceService.saveQueuedRequest(plain);
      await hive.restart();

      final PosterRequest? restored = hive.persistenceService.getQueuedRequest('id-2');
      expect(restored, plain);
      expect(restored?.releasedToBadge, isNull);
      expect(restored?.orderId, isNull);
      expect(restored?.posterTitle, isNull);
      expect(restored?.source, isNull);
    });

    test('a ReviewItem survives a restart', () async {
      final ReviewItem item = ReviewItem(
        id: 'review-1',
        kind: ReviewKind.alreadyReleased,
        scanText: 'POSTER|A457|ORDER-77',
        scannedAt: DateTime.utc(2026, 12, 2, 10),
        posterNumber: 'A457',
        earlierReleaseAt: DateTime.utc(2026, 12, 2, 9, 30),
        earlierReleaseBadge: 'BADGE-1',
      );
      await hive.persistenceService.saveReviewItem(item);
      await hive.restart();

      final List<ReviewItem> restored = hive.persistenceService.getAllReviewItems();
      expect(restored, <ReviewItem>[item]);
      expect(Hive.box<ReviewItem>('needs_review').get('review-1'), item);
    });
  });

  test('every ReviewKind has a display label', () {
    for (final ReviewKind kind in ReviewKind.values) {
      expect(kind.label, isNotEmpty);
    }
  });
}
