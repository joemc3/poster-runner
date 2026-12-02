// Delivered log search match and the Clear All confirmation text.

import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/scanner/scan_release_controller.dart' show kPullNoBadgeMessage;
import 'package:app/screens/back_office/fulfilled_log_screen.dart';

PosterRequest record({
  String posterNumber = 'T5B-SPCA-9',
  String? badge,
  String? orderId,
  String? title,
}) {
  return PosterRequest(
    uniqueId: 'id-1',
    posterNumber: posterNumber,
    status: RequestStatus.fulfilled,
    timestampSent: DateTime(2026, 12, 2, 9),
    timestampPulled: DateTime(2026, 12, 2, 9, 30),
    isSynced: true,
    releasedToBadge: badge,
    orderId: orderId,
    posterTitle: title,
  );
}

void main() {
  group('fulfilledRecordMatches', () {
    final PosterRequest full = record(
      badge: 'BEGIN:VCARD\r\nFN:Ada Lovelace\r\nORG:Analytical Engine Society\r\nEND:VCARD',
      orderId: '006RSNA26',
      title: 'Graphene at Scale',
    );

    test('poster number, as before', () {
      expect(fulfilledRecordMatches(full, 'T5B'), isTrue);
      expect(fulfilledRecordMatches(full, 't5b-spca'), isTrue);
      expect(fulfilledRecordMatches(record(posterNumber: 'A457'), 'a45'), isTrue);
    });

    test('badge text, case-insensitive', () {
      expect(fulfilledRecordMatches(full, 'lovelace'), isTrue);
      expect(fulfilledRecordMatches(full, 'ANALYTICAL ENGINE'), isTrue);
    });

    test('badge text matches across a line break as one space', () {
      expect(fulfilledRecordMatches(full, 'lovelace org:'), isTrue);
    });

    test('title, case-insensitive', () {
      expect(fulfilledRecordMatches(full, 'graphene AT'), isTrue);
    });

    test('order ID, case-insensitive', () {
      expect(fulfilledRecordMatches(full, 'rsna26'), isTrue);
    });

    test('a query matching nothing', () {
      expect(fulfilledRecordMatches(full, 'grace hopper'), isFalse);
    });

    test('null fields do not match', () {
      final PosterRequest bare = record(posterNumber: 'A457');
      expect(fulfilledRecordMatches(bare, 'null'), isFalse);
      expect(fulfilledRecordMatches(bare, 'lovelace'), isFalse);
      expect(fulfilledRecordMatches(bare, 'A457'), isTrue);
    });

    test('the fixed PULL text is not a recipient and does not match', () {
      final PosterRequest pulled = record(posterNumber: 'A457', badge: kPullNoBadgeMessage);
      expect(fulfilledRecordMatches(pulled, 'B'), isFalse);
      expect(fulfilledRecordMatches(pulled, 'pull'), isFalse);
      expect(fulfilledRecordMatches(pulled, 'no badge'), isFalse);
      expect(fulfilledRecordMatches(pulled, 'A457'), isTrue);

      final PosterRequest badged = record(posterNumber: 'A457', badge: 'BADGE-BABBAGE');
      expect(fulfilledRecordMatches(badged, 'B'), isTrue);
      expect(fulfilledRecordMatches(badged, 'babbage'), isTrue);
    });

    test('an empty or blank query matches everything; the query is trimmed', () {
      expect(fulfilledRecordMatches(full, ''), isTrue);
      expect(fulfilledRecordMatches(full, '   '), isTrue);
      expect(fulfilledRecordMatches(full, '  lovelace '), isTrue);
    });
  });

  group('clearAllConfirmationMessage', () {
    test('names both the delivered records and the review list, with counts', () {
      final String message = clearAllConfirmationMessage(5, 2);
      expect(
        message,
        startsWith(
          'This will permanently delete all 5 delivered record(s) and the 2 item(s) on the '
          'review list.',
        ),
      );
      expect(message, contains('cannot be undone'));
    });

    test('an empty side is named as already empty', () {
      expect(
        clearAllConfirmationMessage(0, 2),
        startsWith(
          'This will permanently delete the 2 item(s) on the review list. '
          'The delivered log is already empty.',
        ),
      );
      expect(
        clearAllConfirmationMessage(3, 0),
        startsWith(
          'This will permanently delete all 3 delivered record(s). '
          'The review list is already empty.',
        ),
      );
    });
  });
}
