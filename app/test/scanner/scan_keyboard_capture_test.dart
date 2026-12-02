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
const Duration human = Duration(milliseconds: 150);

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

  test('fast Enter-ended input is one scan', () {
    feed(typed('006RSNA26_T5B-SPCA-9', fast));
    expect(scans, <String>['006RSNA26_T5B-SPCA-9']);
  });

  test('numpad Enter also ends a scan', () {
    feed(typed('ABC123', fast)..removeLast());
    feed(<KeyEvent>[enterDown(const Duration(seconds: 10, milliseconds: 60), numpad: true)]);
    expect(scans, <String>['ABC123']);
  });

  test('human typing then Enter emits nothing', () {
    feed(typed('A457', human));
    expect(scans, isEmpty);
  });

  test('fast characters but a slow Enter emit nothing and clear the buffer', () {
    feed(typed('A457', fast, enterGap: human));
    expect(scans, isEmpty);
    feed(typed('B9', fast, start: const Duration(seconds: 20)));
    expect(scans, isEmpty);
  });

  test('a slow start then a fast burst emits only the burst', () {
    final List<KeyEvent> slow = typed('xy', human)..removeLast();
    final Duration burstStart = (slow.last.timeStamp) + human;
    feed(slow);
    feed(typed('BADGE-77', fast, start: burstStart));
    expect(scans, <String>['BADGE-77']);
  });

  test('too short input is not a scan', () {
    feed(typed('AB', fast));
    expect(scans, isEmpty);
  });

  test('keys without a character do not break the timing', () {
    const Duration t0 = Duration(seconds: 5);
    feed(<KeyEvent>[
      charDown('a', t0),
      const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.shiftLeft,
        logicalKey: LogicalKeyboardKey.shiftLeft,
        timeStamp: Duration(seconds: 5, milliseconds: 200),
      ),
      charDown('b', t0 + fast),
      charDown('c', t0 + fast * 2),
      enterDown(t0 + fast * 3),
    ]);
    expect(scans, <String>['abc']);
  });

  test('two scans in a row are two scans', () {
    feed(typed('BADGE-1', fast));
    feed(typed('006RSNA26_T5B-SPCA-9', fast, start: const Duration(seconds: 30)));
    expect(scans, <String>['BADGE-1', '006RSNA26_T5B-SPCA-9']);
  });

  test('handleKeyEvent always returns false', () {
    expect(capture.handleKeyEvent(charDown('a', Duration.zero)), isFalse);
    expect(capture.handleKeyEvent(charUp(Duration.zero)), isFalse);
    expect(capture.handleKeyEvent(enterDown(const Duration(milliseconds: 5))), isFalse);
  });
}
