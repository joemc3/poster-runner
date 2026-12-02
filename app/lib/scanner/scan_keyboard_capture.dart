/// Turns hardware key events from an HID barcode scanner into scans
library;

import 'package:flutter/services.dart';

/// Largest gap allowed between scanner keystrokes. Tune on the real scanner.
const Duration kScanMaxInterKeyGap = Duration(milliseconds: 50);

/// Fewest characters a scan can have
const int kScanMinLength = 3;

/// Collects fast, Enter-ended keystrokes into scans
///
/// An HID scanner types its payload much faster than a person, then presses
/// Enter. Every gap between consecutive characters, and the gap before Enter,
/// must be at most [maxInterKeyGap]; a slower gap restarts the buffer at the
/// current character, so human typing never becomes a scan.
///
/// [handleKeyEvent] observes and never consumes events (it always returns
/// false), so a scan is recognised whatever has focus, and other widgets still
/// get every key.
class ScanKeyboardCapture {
  /// Called with the scanned text when a scan ends
  final void Function(String scan) onScan;

  /// Largest gap allowed between keystrokes of one scan
  final Duration maxInterKeyGap;

  /// Fewest characters a scan can have
  final int minLength;

  final StringBuffer _buffer = StringBuffer();
  Duration? _lastKeyAt;

  ScanKeyboardCapture({
    required this.onScan,
    this.maxInterKeyGap = kScanMaxInterKeyGap,
    this.minLength = kScanMinLength,
  });

  /// Observe one key event; always returns false (never consumes it)
  bool handleKeyEvent(KeyEvent event) {
    if (event is KeyUpEvent) {
      return false;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        _finish(event.timeStamp);
      }
      return false;
    }
    final String? character = event.character;
    if (character == null || character.isEmpty || _isControl(character)) {
      return false;
    }
    final Duration? last = _lastKeyAt;
    if (last != null && event.timeStamp - last > maxInterKeyGap) {
      _buffer.clear();
    }
    _buffer.write(character);
    _lastKeyAt = event.timeStamp;
    return false;
  }

  void _finish(Duration enterAt) {
    final Duration? last = _lastKeyAt;
    final String text = _buffer.toString();
    _buffer.clear();
    _lastKeyAt = null;
    if (last == null || enterAt - last > maxInterKeyGap || text.length < minLength) {
      return;
    }
    onScan(text);
  }

  static bool _isControl(String character) {
    return character.runes.every((int rune) => rune < 0x20 || rune == 0x7f);
  }
}
