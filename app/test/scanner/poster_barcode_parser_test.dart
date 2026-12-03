import 'package:flutter_test/flutter_test.dart';

import 'package:app/scanner/poster_barcode_parser.dart';

void main() {
  group('PosterBarcodeParser', () {
    test('the RSNA example splits at the first underscore', () {
      expect(
        PosterBarcodeParser.parse('006RSNA26_T5B-SPCA-9'),
        const PosterBarcode(posterNumber: 'T5B-SPCA-9', orderId: '006RSNA26'),
      );
    });

    test('the title is null in this format', () {
      expect(PosterBarcodeParser.parse('006RSNA26_T5B-SPCA-9')?.title, isNull);
    });

    test('lower case input normalizes the poster number', () {
      final PosterBarcode? poster = PosterBarcodeParser.parse('006rsna26_t5b-spca-9');
      expect(poster?.posterNumber, 'T5B-SPCA-9');
      expect(poster?.orderId, '006rsna26');
    });

    test('hyphens and further underscores stay in the poster number', () {
      expect(PosterBarcodeParser.parse('ORD1_A-1_B_2')?.posterNumber, 'A-1_B_2');
      expect(PosterBarcodeParser.parse('ORD1_A-1_B_2')?.orderId, 'ORD1');
    });

    test('surrounding whitespace and a trailing newline are trimmed', () {
      expect(PosterBarcodeParser.parse('  006RSNA26_T5B-SPCA-9\n')?.posterNumber, 'T5B-SPCA-9');
    });

    test('a leading or trailing underscore is a badge', () {
      expect(PosterBarcodeParser.parse('_T5B-SPCA-9'), isNull);
      expect(PosterBarcodeParser.parse('006RSNA26_'), isNull);
      expect(PosterBarcodeParser.parse('_'), isNull);
    });

    test('text without an underscore is a badge', () {
      expect(PosterBarcodeParser.parse('A457'), isNull);
      expect(PosterBarcodeParser.parse('Ada Lovelace'), isNull);
      expect(PosterBarcodeParser.parse(''), isNull);
    });

    test('a URL is a badge, even with an underscore in it', () {
      expect(PosterBarcodeParser.parse('https://example.org/badge?id=123'), isNull);
      expect(PosterBarcodeParser.parse('https://example.org/my_badge/42'), isNull);
      expect(PosterBarcodeParser.parse('example.org/a_b'), isNull);
    });

    test('an email address with an underscore is a badge', () {
      expect(PosterBarcodeParser.parse('ada_lovelace@example.org'), isNull);
    });

    test('plain text with an underscore and spaces is a badge', () {
      expect(PosterBarcodeParser.parse('Ada Lovelace_Speaker'), isNull);
    });

    test('a vCard is a badge, even with underscores in it', () {
      const String vcard =
          'BEGIN:VCARD\nVERSION:3.0\nFN:Ada_Lovelace\nEMAIL:ada_l@example.org\nEND:VCARD';
      expect(PosterBarcodeParser.parse(vcard), isNull);
      expect(PosterBarcodeParser.parse('BEGIN:VCARD;FN:Ada_Lovelace;END:VCARD'), isNull);
    });
  });

  group('PosterBarcodeParser.splitAtPosterLines', () {
    const String badge = '100001\$RSNA1226\$Ada\$Lovelace\$Example Co';

    test('a one-line scan is returned whole', () {
      expect(PosterBarcodeParser.splitAtPosterLines(badge), <String>[badge]);
      expect(PosterBarcodeParser.splitAtPosterLines('006RSNA26_A102'), <String>['006RSNA26_A102']);
    });

    test('a badge joined to a poster splits into badge then poster', () {
      expect(PosterBarcodeParser.splitAtPosterLines('$badge\n006RSNA26_A102'), <String>[badge, '006RSNA26_A102']);
    });

    test('a vCard stays one scan', () {
      const String vcard = 'BEGIN:VCARD\nVERSION:3.0\nFN:Ada Lovelace\nEMAIL:ada@example.org\nEND:VCARD';
      expect(PosterBarcodeParser.splitAtPosterLines(vcard), <String>[vcard]);
    });

    test('a vCard then a poster splits after the vCard', () {
      const String vcard = 'BEGIN:VCARD\nFN:Ada Lovelace\nEND:VCARD';
      expect(PosterBarcodeParser.splitAtPosterLines('$vcard\n006RSNA26_A102'), <String>[vcard, '006RSNA26_A102']);
    });

    test('two posters, and badge poster badge, keep their order', () {
      expect(
        PosterBarcodeParser.splitAtPosterLines('006RSNA26_A101\n006RSNA26_A102'),
        <String>['006RSNA26_A101', '006RSNA26_A102'],
      );
      expect(
        PosterBarcodeParser.splitAtPosterLines('$badge\n006RSNA26_A101\nOTHER-BADGE'),
        <String>[badge, '006RSNA26_A101', 'OTHER-BADGE'],
      );
    });
  
    test('a folded vCard line with an underscore stays in the badge', () {
      const String vcard = 'BEGIN:VCARD\nNOTE:member id\n ACME_T5B\nEND:VCARD';
      expect(PosterBarcodeParser.splitAtPosterLines(vcard), <String>[vcard]);
    });

    test('blank or too-short pieces between posters are dropped', () {
      expect(PosterBarcodeParser.splitAtPosterLines('006RSNA26_A101\n\n006RSNA26_A102\n '), <String>[
        '006RSNA26_A101',
        '006RSNA26_A102',
      ]);
    });
  });
}
