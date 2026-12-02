/// The Characteristic C paged read: page requests, pages, and both ends of it
///
/// The full queue is too long for one attribute value (at most 512 bytes), so
/// the Front Desk reads it in pages. It writes a page request
/// `{"after": "<uniqueId>"}` to C (an empty string for the first page), then
/// reads C and gets `{"items": [...], "more": true|false}`: the next records
/// after that uniqueId, in uniqueId order. It repeats until a page says
/// `"more": false`.
///
/// This file holds no plugin code, so both ends can be tested with a stand-in
/// radio. See docs/specs/BLE GATT Architecture Design.md, "C. Full Queue Sync
/// Characteristic", "Paging".
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/poster_request.dart';

/// Page budget when the device has reported no limit: an Apple central at an
/// MTU of 185 (185 minus 3).
const int kDefaultPageBudget = 182;

/// Largest page budget: the 512-byte attribute maximum less the 3 bytes a
/// status update limit takes off a 512-byte MTU.
const int kMaxPageBudget = 509;

/// The page budget for a device that reported [reportedLimit]
///
/// The status update limit the device reported (see
/// BleServerService.payloadLimitFromReported), or [kDefaultPageBudget] when
/// it reported none, and never more than [kMaxPageBudget].
int pageBudget(int? reportedLimit) => math.min(reportedLimit ?? kDefaultPageBudget, kMaxPageBudget);

/// Encode a page request: the records after [after] (an empty string for the first page)
Uint8List encodePageRequest(String after) =>
    Uint8List.fromList(utf8.encode(jsonEncode(<String, dynamic>{'after': after})));

/// The cursor in a page request, or null when [bytes] is not a valid request
String? parsePageRequest(List<int> bytes) {
  try {
    final Object? decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) return null;
    final Object? after = decoded['after'];
    return after is String ? after : null;
  } on FormatException {
    return null;
  }
}

/// The records a paged read serves, in page order
///
/// One record per uniqueId: where the same uniqueId is both active and
/// fulfilled, the fulfilled record is kept. Sorted by uniqueId, as a plain
/// string comparison.
List<PosterRequest> pageOrder(Iterable<PosterRequest> records) {
  final Map<String, PosterRequest> byId = <String, PosterRequest>{};
  for (final PosterRequest record in records) {
    final PosterRequest? kept = byId[record.uniqueId];
    if (kept == null ||
        (kept.status != RequestStatus.fulfilled && record.status == RequestStatus.fulfilled)) {
      byId[record.uniqueId] = record;
    }
  }
  final List<PosterRequest> ordered = byId.values.toList()
    ..sort((PosterRequest a, PosterRequest b) => a.uniqueId.compareTo(b.uniqueId));
  return ordered;
}

/// One record as a page item: `[uniqueId, posterNumber, timestampSent, timestampPulled or null, status]`
///
/// Local fields (badge text, order ID, title, source, sync flag) are never in it.
List<Object?> pageItem(PosterRequest record) => <Object?>[
      record.uniqueId,
      record.posterNumber,
      record.timestampSent.toIso8601String(),
      record.timestampPulled?.toIso8601String(),
      record.status.name,
    ];

/// Most bytes a page request may join to: the 512-byte attribute maximum
///
/// A real page request is under 50 bytes; parts past this are refused.
const int kMaxPageRequestBytes = 512;

// `{"items":[` and `],"more":` around the items, then `true}` or `false}`.
const int _pageOverhead = 10 + 9;

/// Encode the page after [cursor] from [records], within [budget] bytes
///
/// [records] is the whole list as the Back Office holds it; it is put in page
/// order first ([pageOrder]). The page takes records whose uniqueId is greater
/// than [cursor] while the encoded page stays within [budget], always at least
/// one when any is left; `more` is false when no record is left after the last
/// item.
Uint8List encodePage(Iterable<PosterRequest> records, String cursor, int budget) {
  final List<PosterRequest> after =
      pageOrder(records).where((PosterRequest r) => r.uniqueId.compareTo(cursor) > 0).toList();

  final List<List<Object?>> items = <List<Object?>>[];
  int itemBytes = 0; // the items with the commas between them
  for (int i = 0; i < after.length; i++) {
    final List<Object?> item = pageItem(after[i]);
    final int length = utf8.encode(jsonEncode(item)).length;
    final int withItem = itemBytes + (items.isEmpty ? 0 : 1) + length;
    final bool moreAfter = i < after.length - 1;
    final int pageBytes = _pageOverhead + withItem + (moreAfter ? 5 : 6);
    if (items.isNotEmpty && pageBytes > budget) break;
    items.add(item);
    itemBytes = withItem;
  }

  final bool more = items.length < after.length;
  return Uint8List.fromList(
    utf8.encode(jsonEncode(<String, dynamic>{'items': items, 'more': more})),
  );
}

/// A page as the Front Desk decodes it
class FullQueuePage {
  const FullQueuePage(this.items, {required this.more});

  /// The records on the page, synced, with no local fields
  final List<PosterRequest> items;

  /// Whether records are left after the last item
  final bool more;
}

/// Decode a page; throws [FormatException] when [bytes] is not a valid page
FullQueuePage parsePage(List<int> bytes) {
  final Object? decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Characteristic C page is not a JSON object');
  }
  final Object? rawItems = decoded['items'];
  final Object? more = decoded['more'];
  if (rawItems is! List<dynamic> || more is! bool) {
    throw const FormatException('Characteristic C page has no items list or more flag');
  }
  return FullQueuePage(rawItems.map(_parseItem).toList(), more: more);
}

PosterRequest _parseItem(Object? raw) {
  if (raw is! List<dynamic> || raw.length != 5) {
    throw FormatException('Characteristic C page item is not a 5-element array', raw);
  }
  final Object? uniqueId = raw[0];
  final Object? posterNumber = raw[1];
  final Object? sent = raw[2];
  final Object? pulled = raw[3];
  final Object? status = raw[4];
  if (uniqueId is! String ||
      posterNumber is! String ||
      sent is! String ||
      (pulled != null && pulled is! String) ||
      status is! String) {
    throw FormatException('Characteristic C page item has a field of the wrong type', raw);
  }
  final RequestStatus parsedStatus = RequestStatus.values.firstWhere(
    (RequestStatus s) => s.name == status,
    orElse: () => throw FormatException('Characteristic C page item has unknown status', status),
  );
  return PosterRequest(
    uniqueId: uniqueId,
    posterNumber: posterNumber,
    timestampSent: DateTime.parse(sent),
    timestampPulled: pulled == null ? null : DateTime.parse(pulled as String),
    status: parsedStatus,
    isSynced: true,
  );
}

/// Per-device snapshots of a long Characteristic C value
///
/// A client reads a value longer than its MTU allows as a series of reads at
/// growing offsets. If the queue changed between two of those reads and each
/// were encoded afresh, the client would join parts of two different values.
/// So a read at offset 0 encodes the value and keeps those bytes for that
/// device, and its later reads (offset above 0) are served from them.
class LongReadSnapshots {
  final Map<String, Uint8List> _byDevice = <String, Uint8List>{};

  /// The bytes a read by [deviceId] at [offset] is served from
  ///
  /// At offset 0, [encode] is called and its bytes become the device's
  /// snapshot. At a later offset, the device's snapshot is returned; if it has
  /// none (the offset-0 read was missed), [encode] is called and not kept.
  Uint8List bytesFor(String deviceId, int offset, Uint8List Function() encode) {
    if (offset == 0) {
      final Uint8List bytes = encode();
      _byDevice[deviceId] = bytes;
      return bytes;
    }
    return _byDevice[deviceId] ?? encode();
  }

  /// Whether [deviceId] has a snapshot
  bool hasSnapshot(String deviceId) => _byDevice.containsKey(deviceId);

  /// Forget the snapshot of [deviceId] (it disconnected)
  void drop(String deviceId) => _byDevice.remove(deviceId);

  /// Forget every snapshot
  void clear() => _byDevice.clear();
}

/// The part of a value a read at [offset] returns
///
/// [data] from [offset] on (a copy, not a view, for the platform channel). An
/// offset equal to the length, beyond the end, or negative gives an empty value.
Uint8List bytesFromOffset(Uint8List data, int offset) {
  if (offset < 0 || offset > data.length) return Uint8List(0);
  return data.sublist(offset);
}

/// The Back Office end of the paged read
///
/// Joins the parts of each device's page request (a long write) and keeps
/// its last whole request (its cursor), and serves the page after it. A read
/// at offset 0 encodes the page and snapshots it for the device; its reads at
/// a later offset (a page longer than one read response) are served from that
/// snapshot.
class FullQueuePageServer {
  FullQueuePageServer({required this.records, required this.budgetFor});

  /// The whole list the Back Office serves (active and fulfilled)
  final List<PosterRequest> Function() records;

  /// The page budget for a device, in bytes (see [pageBudget])
  final int Function(String deviceId) budgetFor;

  final Map<String, String> _cursors = <String, String>{};
  final Map<String, List<int>> _writeParts = <String, List<int>>{};
  final LongReadSnapshots _snapshots = LongReadSnapshots();

  /// The cursor stored for [deviceId], or null when it has written none
  String? cursorOf(String deviceId) => _cursors[deviceId];

  /// Handle one part of a page request written by [deviceId] at [offset]
  ///
  /// A request longer than one write (at an MTU of 23, one with a uniqueId)
  /// arrives as a long write: parts at growing offsets. A part at offset 0
  /// starts a new request; a part at the length joined so far is appended;
  /// any other part is refused (returns false) and the request so far is
  /// dropped. Also refused, with the request so far dropped: a part that
  /// takes the joined bytes past [kMaxPageRequestBytes], and a write at
  /// offset 0 that does not parse but ends in `}` (a whole request, but a
  /// malformed one; a first part of a long request cannot end in `}`).
  ///
  /// While the joined bytes parse as a page request, the cursor is theirs;
  /// whenever they do not (from the first part of a long request until the
  /// last, after a part appended to a request that had parsed, and after a
  /// refused part), the device has no cursor, so a read serves the first
  /// page: a request that never arrives whole can then only give a page the
  /// Front Desk rejects (its uniqueIds are not above the Front Desk's own
  /// cursor), never one after an older, further cursor that would skip
  /// records. Returns true for every part taken, whole request or not, so
  /// the platform answers each part with success.
  bool handleWrite(String deviceId, int offset, List<int> bytes) {
    final List<int>? joined = _writeParts[deviceId];
    final List<int> parts;
    if (offset == 0) {
      parts = List<int>.of(bytes);
    } else if (joined != null && offset == joined.length) {
      parts = joined..addAll(bytes);
    } else {
      return _refuse(deviceId);
    }
    if (parts.length > kMaxPageRequestBytes) return _refuse(deviceId);

    final String? after = parsePageRequest(parts);
    if (after == null && offset == 0 && parts.isNotEmpty && parts.last == _closingBrace) {
      return _refuse(deviceId);
    }
    _writeParts[deviceId] = parts;
    if (after != null) {
      _cursors[deviceId] = after;
    } else {
      _cursors.remove(deviceId);
    }
    return true;
  }

  static const int _closingBrace = 0x7d; // `}`

  // Refuse a part: drop the request so far and the cursor.
  bool _refuse(String deviceId) {
    _writeParts.remove(deviceId);
    _cursors.remove(deviceId);
    return false;
  }

  /// The whole page a read of C by [deviceId] at [offset] is served from
  ///
  /// The page after the device's cursor (the first page when it has none):
  /// encoded and snapshotted at offset 0, the snapshot at a later offset.
  Uint8List pageFor(String deviceId, int offset) => _snapshots.bytesFor(
        deviceId,
        offset,
        () => encodePage(records(), _cursors[deviceId] ?? '', budgetFor(deviceId)),
      );

  /// The bytes a read of C by [deviceId] at [offset] returns: [pageFor] from [offset] on
  Uint8List handleRead(String deviceId, int offset) =>
      bytesFromOffset(pageFor(deviceId, offset), offset);

  /// Forget the cursor, the page request parts and the snapshot of [deviceId] (it disconnected)
  void drop(String deviceId) {
    _cursors.remove(deviceId);
    _writeParts.remove(deviceId);
    _snapshots.drop(deviceId);
  }

  /// Forget every cursor, page request part and snapshot
  void clear() {
    _cursors.clear();
    _writeParts.clear();
    _snapshots.clear();
  }
}

/// Thrown when a paged read cannot make progress
class FullQueueReadException implements Exception {
  const FullQueueReadException(this.message);

  final String message;

  @override
  String toString() => 'FullQueueReadException: $message';
}

/// The Front Desk end of the paged read: read every page and return all records
///
/// Writes the page request with [write], reads the page with [read], and
/// advances the cursor to the last uniqueId received, until a page says
/// `"more": false`. Throws [FullQueueReadException] on a page with no items
/// and `"more": true`, or with a uniqueId not greater than the one before it
/// (the cursor, or the previous item), so it cannot loop forever or take a
/// record twice. Any error from [write], [read] or decoding is passed on.
Future<List<PosterRequest>> readAllPages({
  required Future<void> Function(List<int> bytes) write,
  required Future<List<int>> Function() read,
}) async {
  final List<PosterRequest> all = <PosterRequest>[];
  String cursor = '';
  while (true) {
    await write(encodePageRequest(cursor));
    final FullQueuePage page = parsePage(await read());
    if (page.items.isEmpty) {
      if (page.more) {
        throw FullQueueReadException('page after "$cursor" has no items but says more');
      }
      return all;
    }
    for (final PosterRequest item in page.items) {
      if (item.uniqueId.compareTo(cursor) <= 0) {
        throw FullQueueReadException(
          'page after "$cursor" has ${item.uniqueId}, not greater than the one before it',
        );
      }
      all.add(item);
      cursor = item.uniqueId;
    }
    if (!page.more) return all;
  }
}
