/// Poster barcode parsing (the one place the barcode format lives)
library;

import '../providers/back_office_provider.dart';

/// What a poster barcode carries
class PosterBarcode {
  /// Normalized poster number (trimmed, upper case)
  final String posterNumber;

  /// Order number, when the barcode has one
  final String? orderId;

  /// Poster title, when the barcode has one
  final String? title;

  const PosterBarcode({required this.posterNumber, this.orderId, this.title});

  @override
  bool operator ==(Object other) =>
      other is PosterBarcode &&
      other.posterNumber == posterNumber &&
      other.orderId == orderId &&
      other.title == title;

  @override
  int get hashCode => Object.hash(posterNumber, orderId, title);

  @override
  String toString() => 'PosterBarcode($posterNumber, orderId: $orderId, title: $title)';
}

/// Tells poster barcodes from badges
///
/// Current format (owner, 2026-12-02): `OrderNumber_PosterNumber`, split at the
/// FIRST underscore. Example from an RSNA label: `006RSNA26_T5B-SPCA-9` is order
/// number `006RSNA26` and poster number `T5B-SPCA-9`. Everything after the first
/// underscore is the poster number, hyphens and further underscores included.
/// The format has no title, so [PosterBarcode.title] is null.
///
/// A scan is a poster only when all of these hold (anything else is a badge):
/// - after trimming leading and trailing whitespace and newlines, the scan has
///   no whitespace at all (so it is a single line: a vCard is never a poster);
/// - it contains an underscore, and both parts around the first one are
///   non-empty;
/// - neither part contains '/', ':' or '@' (so a URL or an email address with
///   an underscore in it is a badge, not a poster).
///
/// The format is not final. To change it, replace [_parseOrderUnderscorePoster].
class PosterBarcodeParser {
  PosterBarcodeParser._();

  /// Characters that mark a scan as a URL, email or similar badge payload
  static final RegExp _badgeMarkers = RegExp(r'[/:@]');

  static final RegExp _whitespace = RegExp(r'\s');

  /// Parse [raw]; returns the poster details, or null when the scan is a badge
  static PosterBarcode? parse(String raw) => _parseOrderUnderscorePoster(raw);

  static PosterBarcode? _parseOrderUnderscorePoster(String raw) {
    final String text = raw.trim();
    if (text.isEmpty || _whitespace.hasMatch(text)) {
      return null;
    }
    final int split = text.indexOf('_');
    if (split <= 0 || split == text.length - 1) {
      return null;
    }
    final String order = text.substring(0, split);
    final String poster = text.substring(split + 1);
    if (_badgeMarkers.hasMatch(order) || _badgeMarkers.hasMatch(poster)) {
      return null;
    }
    return PosterBarcode(
      posterNumber: BackOfficeProvider.normalizePosterNumber(poster),
      orderId: order,
    );
  }
}
