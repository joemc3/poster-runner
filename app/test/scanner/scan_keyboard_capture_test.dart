import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/scanner/scan_keyboard_capture.dart';

/// Key-down and key-up events for [text], one character every [gap], then Enter
/// after [enterGap] (defaults to [gap]). Starts at [start].
List<KeyEvent> typed(String text, Duration gap, {Duration? enterGap, Duration? start}) {
  final List<KeyEvent> events = <KeyEvent>[];
  Duration at = start ?? const Duration(seconds: 10);
  for (int i = 0; i < text.length; i++) {
    if (i > 0) at += gap;
    events.add(charDown(text[i], at));
    events.add(charUp(at + const Duration(milliseconds: 2)));
  }
  at += enterGap ?? gap;
  events.add(enterDown(at));
  return events;
}

KeyDownEvent charDown(String character, Duration at) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: LogicalKeyboardKey.keyA,
  character: character,
  timeStamp: at,
);

KeyUpEvent charUp(Duration at) => KeyUpEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: LogicalKeyboardKey.keyA,
  timeStamp: at,
);

KeyDownEvent enterDown(Duration at, {bool numpad = false}) => KeyDownEvent(
  physicalKey: numpad ? PhysicalKeyboardKey.numpadEnter : PhysicalKeyboardKey.enter,
  logicalKey: numpad ? LogicalKeyboardKey.numpadEnter : LogicalKeyboardKey.enter,
  character: '\n',
  timeStamp: at,
);

const Duration fast = Duration(milliseconds: 10);
/// Slower than [kScanMaxInterKeyGap]: typing that must not count as a scan
const Duration human = Duration(milliseconds: 400);

/// Run [body] in fake time, then let the Enter hold run out so a held scan is emitted
void inFakeTime(void Function(FakeAsync async) body) {
  fakeAsync((FakeAsync async) {
    body(async);
    async.elapse(kScanMaxInterKeyGap * (kScanEnterHoldSlack + 1));
  });
}

/// Key-down events for a multi-line payload: lines joined by Enter, every key
/// [gap] apart, ending with Enter. Starts at [start].
List<KeyEvent> typedLines(List<String> lines, Duration gap, {required Duration start}) {
  final List<KeyEvent> events = <KeyEvent>[];
  Duration at = start;
  for (final String line in lines) {
    for (int i = 0; i < line.length; i++) {
      events.add(charDown(line[i], at));
      at += gap;
    }
    events.add(enterDown(at));
    at += gap;
  }
  return events;
}

void main() {
  late List<String> scans;
  late ScanKeyboardCapture capture;

  setUp(() {
    scans = <String>[];
    capture = ScanKeyboardCapture(onScan: scans.add);
  });

  void feed(List<KeyEvent> events) {
    for (final KeyEvent event in events) {
      expect(capture.handleKeyEvent(event), isFalse);
    }
  }

  test('fast Enter-ended input is one scan, emitted after the Enter hold', () {
    fakeAsync((FakeAsync async) {
      feed(typed('006RSNA26_T5B-SPCA-9', fast));
      expect(scans, isEmpty);
      async.elapse(kScanMaxInterKeyGap * kScanEnterHoldSlack - const Duration(milliseconds: 1));
      expect(scans, isEmpty);
      async.elapse(const Duration(milliseconds: 2));
      expect(scans, <String>['006RSNA26_T5B-SPCA-9']);
      async.elapse(const Duration(seconds: 1));
      expect(scans, hasLength(1));
    });
  });

  test('a multi-line vCard typed fast is one scan with its newlines', () {
    inFakeTime((FakeAsync async) {
      feed(
        typedLines(
          <String>['BEGIN:VCARD', 'FN:Ada Lovelace', 'EMAIL:ada@example.org', 'END:VCARD'],
          fast,
          start: const Duration(seconds: 10),
        ),
      );
    });
    expect(scans, <String>['BEGIN:VCARD\nFN:Ada Lovelace\nEMAIL:ada@example.org\nEND:VCARD']);
  });

  test('an Eyoyo over Bluetooth, as measured on a Mac, is one scan', () {
    // Key-down timestamps (microseconds) the Back Office received for one scan
    // of 006RSNA26_A101 on 2026-12-02: gaps of 4 to 174 ms.
    const List<(String, int)> recorded = <(String, int)>[
      ('0', 27406554775), ('0', 27406657315), ('6', 27406695294), ('R', 27406802101),
      ('S', 27406928683), ('N', 27406966568), ('A', 27407073492), ('2', 27407174052),
      ('6', 27407177924), ('_', 27407283832), ('A', 27407457535), ('1', 27407494976),
      ('0', 27407599013), ('1', 27407755471),
    ];
    inFakeTime((FakeAsync async) {
      feed(<KeyEvent>[
        for (final (String character, int micros) in recorded)
          charDown(character, Duration(microseconds: micros)),
        enterDown(const Duration(microseconds: 27407791898)),
      ]);
    });
    expect(scans, <String>['006RSNA26_A101']);
  });

  test('a person typing with 80 to 250 ms gaps then Enter is taken as a scan', () {
    // The known cost of the 300 ms limit (plan decision 7: scans count whatever
    // has focus). A Back Office person typing A101 and Enter quickly, in the
    // Delivered log search field or anywhere, gives a scan, which the release
    // controller takes as a badge.
    for (final int gap in <int>[80, 120, 160, 200, 250]) {
      scans.clear();
      inFakeTime((FakeAsync async) {
        feed(typed('A101', Duration(milliseconds: gap), start: Duration(seconds: gap)));
      });
      expect(scans, <String>['A101'], reason: '$gap ms gaps');
    }
    // Uneven typing inside the same range
    scans.clear();
    const Duration t0 = Duration(seconds: 900);
    inFakeTime((FakeAsync async) {
      feed(<KeyEvent>[
        charDown('A', t0),
        charDown('1', t0 + const Duration(milliseconds: 90)),
        charDown('0', t0 + const Duration(milliseconds: 330)),
        charDown('1', t0 + const Duration(milliseconds: 450)),
        enterDown(t0 + const Duration(milliseconds: 680)),
      ]);
    });
    expect(scans, <String>['A101']);
  });

  test('two scans 5 s apart are two scans', () {
    inFakeTime((FakeAsync async) {
      feed(typed('BADGE-1', fast));
      async.elapse(const Duration(seconds: 5));
      feed(typed('006RSNA26_T5B-SPCA-9', fast, start: const Duration(seconds: 15)));
    });
    expect(scans, <String>['BADGE-1', '006RSNA26_T5B-SPCA-9']);
  });

  test('a key later than the gap after Enter emits the held scan first', () {
    fakeAsync((FakeAsync async) {
      // Event timestamps run ahead of the timer here: the late key arrives
      // before the hold timer fires, and must still end the held scan.
      feed(typed('BADGE-1', fast));
      feed(typed('BADGE-2', fast, start: const Duration(seconds: 30)));
      expect(scans, <String>['BADGE-1']);
      async.elapse(kScanMaxInterKeyGap * (kScanEnterHoldSlack + 1));
      expect(scans, <String>['BADGE-1', 'BADGE-2']);
    });
  });

  test('dispose drops a held scan', () {
    fakeAsync((FakeAsync async) {
      feed(typed('BADGE-1', fast));
      capture.dispose();
      async.elapse(const Duration(seconds: 1));
      expect(scans, isEmpty);
    });
  });

  test('numpad Enter also ends a scan', () {
    inFakeTime((FakeAsync async) {
      feed(typed('ABC123', fast)..removeLast());
      feed(<KeyEvent>[enterDown(const Duration(seconds: 10, milliseconds: 60), numpad: true)]);
    });
    expect(scans, <String>['ABC123']);
  });

  test('human typing then Enter emits nothing', () {
    inFakeTime((FakeAsync async) => feed(typed('A457', human)));
    expect(scans, isEmpty);
  });

  test('fast characters but a slow Enter emit nothing and clear the buffer', () {
    inFakeTime((FakeAsync async) => feed(typed('A457', fast, enterGap: human)));
    expect(scans, isEmpty);
    inFakeTime((FakeAsync async) => feed(typed('B9', fast, start: const Duration(seconds: 20))));
    expect(scans, isEmpty);
  });

  test('a slow start then a fast burst emits only the burst', () {
    final List<KeyEvent> slow = typed('xy', human)..removeLast();
    final Duration burstStart = (slow.last.timeStamp) + human;
    inFakeTime((FakeAsync async) {
      feed(slow);
      feed(typed('BADGE-77', fast, start: burstStart));
    });
    expect(scans, <String>['BADGE-77']);
  });

  test('too short input is not a scan', () {
    inFakeTime((FakeAsync async) => feed(typed('AB', fast)));
    expect(scans, isEmpty);
  });

  test('keys without a character do not break the timing', () {
    const Duration t0 = Duration(seconds: 5);
    inFakeTime(
      (FakeAsync async) => feed(<KeyEvent>[
        charDown('a', t0),
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.shiftLeft,
          logicalKey: LogicalKeyboardKey.shiftLeft,
          timeStamp: Duration(seconds: 5, milliseconds: 200),
        ),
        charDown('b', t0 + fast),
        charDown('c', t0 + fast * 2),
        enterDown(t0 + fast * 3),
      ]),
    );
    expect(scans, <String>['abc']);
  });

  test('handleKeyEvent always returns false', () {
    inFakeTime((FakeAsync async) {
      expect(capture.handleKeyEvent(charDown('a', Duration.zero)), isFalse);
      expect(capture.handleKeyEvent(charUp(Duration.zero)), isFalse);
      expect(capture.handleKeyEvent(enterDown(const Duration(milliseconds: 5))), isFalse);
    });
  });

  test('a slow frame after Enter does not split a multi-line badge', () {
    fakeAsync((FakeAsync async) {
      final List<KeyEvent> first = typed('BEGIN:VCARD', fast);
      feed(first);
      // 60 ms of wall clock pass (a slow frame) before the next keys are handled,
      // but their timestamps are 5 ms after the Enter.
      async.elapse(const Duration(milliseconds: 60));
      final Duration enterAt = first.last.timeStamp;
      feed(typed('FN:Ada', fast, start: enterAt + const Duration(milliseconds: 5)));
      async.elapse(kScanMaxInterKeyGap * kScanEnterHoldSlack * 2);
      expect(scans, <String>['BEGIN:VCARD\nFN:Ada']);
    });
  });
}
