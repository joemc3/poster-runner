/// A stand-in radio for the Characteristic C paged read, and realistic records
///
/// The radio connects the Front Desk loop ([readAllPages]) to a real
/// [FullQueuePageServer]: a write emulates an ATT write at a given MTU (one
/// write when the request fits in MTU minus 3 bytes; otherwise a long write,
/// parts of MTU minus 5 bytes, as a Prepare Write Request carries, each passed
/// to `handleWrite` at its offset), and a read emulates an ATT read (a read at
/// offset 0, then, while the part returned is MTU minus 1 bytes long, a Read
/// Blob at the next offset; the parts joined).
///
/// The radio does not model the Prepare Write Response (the echo of each part)
/// or the Execute Write Request that ends a long write: each part counts once
/// `handleWrite` takes it.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:app/models/poster_request.dart';
import 'package:app/services/full_queue_pages.dart';

/// Thrown by [StandInRadio] to stand for a dropped connection
class RadioDropped implements Exception {
  const RadioDropped(this.afterPages);

  final int afterPages;

  @override
  String toString() => 'RadioDropped after $afterPages pages';
}

class StandInRadio {
  StandInRadio(
    this.server, {
    required this.mtu,
    this.deviceId = 'front-desk',
    this.dropAfterPages,
    this.beforeWrite,
  });

  final FullQueuePageServer server;

  /// The ATT MTU: one read response carries [mtu] minus 1 bytes
  final int mtu;

  final String deviceId;

  /// When set, the next write after this many pages throws [RadioDropped]
  int? dropAfterPages;

  /// Runs before each page request reaches the server, with the request's cursor
  Future<void> Function(String cursor)? beforeWrite;

  /// Pages read (one per completed read)
  int pages = 0;

  /// Read Blob requests made (reads at an offset above 0)
  int readBlobs = 0;

  /// Write parts sent at an offset above 0 (the later parts of long writes)
  int laterWriteParts = 0;

  /// Size in bytes of each page read, in order
  final List<int> pageSizes = <int>[];

  int get largestPage => pageSizes.isEmpty ? 0 : pageSizes.reduce(math.max);

  Future<void> write(List<int> bytes) async {
    if (dropAfterPages != null && pages >= dropAfterPages!) {
      throw RadioDropped(pages);
    }
    if (beforeWrite != null) {
      await beforeWrite!(parsePageRequest(bytes)!);
    }
    // One Write Request carries MTU minus 3 bytes; a long write's Prepare
    // Write Request carries MTU minus 5 (it also holds the 2-byte offset).
    final int partLimit = bytes.length <= mtu - 3 ? mtu - 3 : mtu - 5;
    int offset = 0;
    do {
      final int end = math.min(offset + partLimit, bytes.length);
      if (offset > 0) laterWriteParts++;
      if (!server.handleWrite(deviceId, offset, bytes.sublist(offset, end))) {
        throw StateError('page request part at offset $offset refused');
      }
      offset = end;
    } while (offset < bytes.length);
  }

  Future<List<int>> read() async {
    final int partLimit = mtu - 1;
    final List<int> value = <int>[];
    int offset = 0;
    while (true) {
      if (offset > 0) readBlobs++;
      final Uint8List rest = server.handleRead(deviceId, offset);
      final List<int> part = rest.length > partLimit ? rest.sublist(0, partLimit) : rest;
      value.addAll(part);
      if (part.length < partLimit) break;
      offset += part.length;
    }
    pages++;
    pageSizes.add(value.length);
    return value;
  }

  /// The whole paged read, as the Front Desk runs it
  Future<List<PosterRequest>> readAll() => readAllPages(write: write, read: read);
}

/// Realistic records: UUID v4 ids, RSNA-style poster numbers, microsecond timestamps
class RecordFactory {
  RecordFactory([int seed = 20261202]) : _random = math.Random(seed);

  final math.Random _random;

  static final DateTime _base = DateTime(2026, 12, 2, 8);

  /// A UUID v4 string; [firstHex] fixes its first hex digit, to place it in uniqueId order
  String uuidV4({String? firstHex}) {
    String hex(int n) =>
        List<String>.generate(n, (_) => _random.nextInt(16).toRadixString(16)).join();
    final String variant = '89ab'[_random.nextInt(4)];
    final String first = firstHex ?? hex(1);
    return '$first${hex(7)}-${hex(4)}-4${hex(3)}-$variant${hex(3)}-${hex(12)}';
  }

  String posterNumber() {
    final String letter = 'ABCDEFGHT'[_random.nextInt(9)];
    final String track = <String>['SPCA', 'CHIR', 'NEUR', 'MSKC', 'BRST'][_random.nextInt(5)];
    return '$letter${_random.nextInt(9) + 1}B-$track-${_random.nextInt(40) + 1}';
  }

  // A time in an eight-hour day, to the microsecond.
  DateTime _at() => _base.add(Duration(
        seconds: _random.nextInt(8 * 3600),
        microseconds: _random.nextInt(1000000),
      ));

  /// A request still in the Back Office queue
  PosterRequest active({String? firstHex}) => PosterRequest(
        uniqueId: uuidV4(firstHex: firstHex),
        posterNumber: posterNumber(),
        timestampSent: _at(),
        status: RequestStatus.pending,
        isSynced: true,
        source: RequestSource.frontDesk,
      );

  /// A released request, with the local fields the Back Office keeps
  PosterRequest fulfilled({String? firstHex}) {
    final DateTime sent = _at();
    return PosterRequest(
      uniqueId: uuidV4(firstHex: firstHex),
      posterNumber: posterNumber(),
      timestampSent: sent,
      timestampPulled: sent.add(Duration(
        seconds: _random.nextInt(3600),
        microseconds: _random.nextInt(1000000) + 1,
      )),
      status: RequestStatus.fulfilled,
      isSynced: _random.nextBool(),
      releasedToBadge: 'BEGIN:VCARD\nFN:Runner ${_random.nextInt(1000)}\nEND:VCARD',
      orderId: '006RSNA26',
      posterTitle: 'Poster title ${_random.nextInt(1000)}',
      source: _random.nextBool() ? RequestSource.scan : RequestSource.frontDesk,
    );
  }
}
