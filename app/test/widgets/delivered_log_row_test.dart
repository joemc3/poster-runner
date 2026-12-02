// Delivered log row: the one-line badge text, the order and title line, and
// the row itself with a vCard-sized badge at phone and desktop widths.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/scanner/scan_release_controller.dart';
import 'package:app/widgets/delivered_log_row.dart';

/// A multi-line vCard badge of more than 300 characters.
const String vCardBadge =
    'BEGIN:VCARD\r\n'
    'VERSION:3.0\r\n'
    'N:Lovelace;Ada;Augusta;Countess of;\r\n'
    'FN:Ada Augusta King, Countess of Lovelace\r\n'
    'ORG:Analytical Engine Society;Department of Mechanical Computation\r\n'
    'TITLE:Principal Investigator, Poster Session T5B\r\n'
    'EMAIL;TYPE=INTERNET,WORK:ada.lovelace@analytical-engine.example.org\r\n'
    'TEL;TYPE=WORK,VOICE:+44 20 7946 0958\r\n'
    'TEL;TYPE=CELL:+44 7700 900123\r\n'
    'ADR;TYPE=WORK:;;12 St James Square;London;;SW1Y 4JH;United Kingdom\r\n'
    'END:VCARD';

const String longTitle =
    'Graphene at scale: a longitudinal study of carbon lattice defects '
    'across forty production batches';

PosterRequest record({
  String uniqueId = 'id-1',
  String posterNumber = 'T5B-SPCA-9',
  String? badge,
  String? orderId,
  String? title,
}) {
  return PosterRequest(
    uniqueId: uniqueId,
    posterNumber: posterNumber,
    status: RequestStatus.fulfilled,
    timestampSent: DateTime(2026, 12, 2, 9),
    timestampPulled: DateTime(2026, 12, 2, 9, 30),
    isSynced: true,
    releasedToBadge: badge,
    orderId: orderId,
    posterTitle: title,
    source: RequestSource.scan,
  );
}

void main() {
  group('toOneLine', () {
    test('collapses line breaks and runs of whitespace to single spaces', () {
      expect(
        toOneLine('BEGIN:VCARD\r\nFN:Ada\n\nEMAIL:a@b.org\tEND'),
        'BEGIN:VCARD FN:Ada EMAIL:a@b.org END',
      );
      expect(toOneLine('A   B'), 'A B');
    });

    test('trims the ends', () {
      expect(toOneLine('  \n BADGE-1 \r\n'), 'BADGE-1');
    });

    test('leaves a one-line badge as it is', () {
      expect(toOneLine('BADGE-ADA'), 'BADGE-ADA');
      expect(toOneLine(kPullNoBadgeMessage), kPullNoBadgeMessage);
    });

    test('a vCard becomes one line with no line breaks', () {
      final String line = toOneLine(vCardBadge);
      expect(vCardBadge.length, greaterThan(300));
      expect(line, isNot(contains('\n')));
      expect(line, isNot(contains('\r')));
      expect(line, startsWith('BEGIN:VCARD VERSION:3.0 N:Lovelace'));
      expect(line, endsWith('END:VCARD'));
    });

    test('whitespace only becomes empty', () {
      expect(toOneLine(' \r\n\t '), '');
    });
  });

  group('orderAndTitleLine', () {
    test('order and title', () {
      expect(
        orderAndTitleLine(record(orderId: '006RSNA26', title: 'Graphene')),
        'Order 006RSNA26 - Graphene',
      );
    });

    test('order only, title only, neither', () {
      expect(orderAndTitleLine(record(orderId: '006RSNA26')), 'Order 006RSNA26');
      expect(orderAndTitleLine(record(title: 'Graphene')), 'Graphene');
      expect(orderAndTitleLine(record()), isNull);
    });
  });

  group('DeliveredLogRow', () {
    Future<void> pumpRows(WidgetTester tester, Size size, List<PosterRequest> records) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: ListView(
              children: <Widget>[
                for (final PosterRequest r in records) DeliveredLogRow(request: r),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    for (final Size size in const <Size>[Size(390, 844), Size(1440, 900)]) {
      testWidgets('a vCard badge shows on one line with the title, no overflow, '
          '${size.width.toInt()}x${size.height.toInt()}', (WidgetTester tester) async {
        await pumpRows(tester, size, <PosterRequest>[
          record(badge: vCardBadge, orderId: '006RSNA26', title: longTitle),
          record(uniqueId: 'id-2', badge: 'BADGE-1', orderId: '006RSNA26', title: longTitle),
        ]);

        expect(tester.takeException(), isNull);

        final Text recipient = tester.widget<Text>(
          find.byKey(const ValueKey<String>('delivered-recipient-id-1')),
        );
        expect(recipient.maxLines, 1);
        expect(recipient.overflow, TextOverflow.ellipsis);
        expect(recipient.data, isNot(contains('\n')));
        expect(recipient.data, toOneLine(vCardBadge));

        final Text details = tester.widget<Text>(
          find.byKey(const ValueKey<String>('delivered-details-id-1')),
        );
        expect(details.maxLines, 1);
        expect(details.data, contains(longTitle));
        expect(details.data, contains('006RSNA26'));

        // The recipient line is one line high, so the row stays short.
        final double lineHeight = tester
            .getSize(find.byKey(const ValueKey<String>('delivered-recipient-id-1')))
            .height;
        expect(lineHeight, lessThan(30));
        // The vCard row is exactly as tall as the same row with a short badge.
        final List<double> rowHeights = tester
            .widgetList<DeliveredLogRow>(find.byType(DeliveredLogRow))
            .map((DeliveredLogRow row) => tester.getSize(find.byWidget(row)).height)
            .toList();
        expect(rowHeights, hasLength(2));
        expect(rowHeights[0], rowHeights[1]);
      });
    }

    testWidgets('a PULL row shows the fixed message', (WidgetTester tester) async {
      await pumpRows(tester, const Size(390, 844), <PosterRequest>[
        record(posterNumber: 'B211', badge: kPullNoBadgeMessage),
      ]);

      expect(tester.takeException(), isNull);
      expect(find.text(kPullNoBadgeMessage), findsOneWidget);
      // No order or title known: no details line.
      expect(find.byKey(const ValueKey<String>('delivered-details-id-1')), findsNothing);
    });

    testWidgets('a record with no badge text has no recipient line', (WidgetTester tester) async {
      await pumpRows(tester, const Size(390, 844), <PosterRequest>[record(posterNumber: 'A457')]);

      expect(tester.takeException(), isNull);
      expect(find.text('A457'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('delivered-recipient-id-1')), findsNothing);
    });
  });
}
