/// Turns hardware key events from an HID barcode scanner into scans
library;

import 'dart:async';

import 'package:flutter/services.dart';

/// Largest gap allowed between scanner keystrokes.
///
/// 300 ms, measured on the real scanner: an Eyoyo paired over Bluetooth to a
/// Mac sent `006RSNA26_A101` with gaps of about 100 to 125 ms and up to 174 ms
/// (2026-12-02). The cost, accepted by Joe on 2026-12-02 (scan-to-release
/// plan, decision 7: scans count whatever has focus): fast typing on the
/// device's own keyboard, ended by Enter, is taken for a scan. Typed text is a
/// badge, so it replaces a waiting badge, or becomes the badge the next poster
/// is released to. A scanner prefix is the later option if that bites.
const Duration kScanMaxInterKeyGap = Duration(milliseconds: 300);

/// Fewest characters a scan can have
const int kScanMinLength = 3;

/// Collects fast, Enter-ended keystrokes into scans
///
/// An HID scanner types its payload much faster than a person, then presses
/// Enter. Every gap between consecutive characters, and the gap before Enter,
/// must be at most [maxInterKeyGap]; a slower gap restarts the buffer at the
/// current character, so human typing never becomes a scan.
///
/// A scanner also types each newline inside a payload (a vCard badge, say) as
/// Enter. So Enter does not end a scan at once: the scan is held. Whether the
/// payload goes on is judged by event timestamps only: a key stamped within
/// [maxInterKeyGap] of that Enter continues the scan, and a newline is kept in
/// its place; a key stamped later emits the held scan first. The hold timer
/// (wall clock) only emits a scan when no further key arrives at all, so it
/// runs [kScanEnterHoldSlack] times the gap: a slow frame between the Enter
/// and the next key must not split a multi-line badge. Trailing newlines are
/// not part of the scan.
///
/// [handleKeyEvent] observes and never consumes events (it always returns
/// false), so a scan is recognised whatever has focus, and other widgets still
/// get every key.
/// How many inter-key gaps the hold timer waits after Enter before emitting
const int kScanEnterHoldSlack = 3;

class ScanKeyboardCapture {
  /// Called with the scanned text when a scan ends
  final void Function(String scan) onScan;

  /// Largest gap allowed between keystrokes of one scan
  final Duration maxInterKeyGap;

  /// Fewest characters a scan can have
  final int minLength;

  final StringBuffer _buffer = StringBuffer();
  Duration? _lastKeyAt;

  /// When the Enter that holds the current scan was pressed, or null
  Duration? _heldEnterAt;
  Timer? _holdTimer;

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
    final bool isEnter = key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;
    if (isEnter) {
      if (event is KeyDownEvent) {
        _enter(event.timeStamp);
      }
      return false;
    }
    final String? character = event.character;
    if (character == null || character.isEmpty || _isControl(character)) {
      return false;
    }
    _continueOrEmitHeld(event.timeStamp);
    final Duration? last = _lastKeyAt;
    if (last != null && event.timeStamp - last > maxInterKeyGap) {
      _buffer.clear();
    }
    _buffer.write(character);
    _lastKeyAt = event.timeStamp;
    return false;
  }

  /// Stop the hold timer and drop any held scan (nothing is emitted)
  void dispose() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _reset();
  }

  void _enter(Duration enterAt) {
    _continueOrEmitHeld(enterAt);
    final Duration? last = _lastKeyAt;
    if (last == null || enterAt - last > maxInterKeyGap) {
      _reset();
      return;
    }
    // Hold the scan: more lines may follow
    _heldEnterAt = enterAt;
    _lastKeyAt = enterAt;
    _holdTimer?.cancel();
    _holdTimer = Timer(maxInterKeyGap * kScanEnterHoldSlack, _emitHeld);
  }

  /// With a scan held, a key at [at] either continues it (within the gap of
  /// the Enter, which becomes a newline) or ends it (the held scan is emitted
  /// and the key starts new input)
  void _continueOrEmitHeld(Duration at) {
    final Duration? enterAt = _heldEnterAt;
    if (enterAt == null) {
      return;
    }
    if (at - enterAt <= maxInterKeyGap) {
      _holdTimer?.cancel();
      _holdTimer = null;
      _heldEnterAt = null;
      _buffer.write('\n');
      return;
    }
    _emitHeld();
  }

  void _emitHeld() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_heldEnterAt == null) {
      return;
    }
    final String text = _buffer.toString().replaceFirst(RegExp(r'\n+$'), '');
    _reset();
    if (text.length < minLength) {
      return;
    }
    onScan(text);
  }

  void _reset() {
    _buffer.clear();
    _lastKeyAt = null;
    _heldEnterAt = null;
  }

  static bool _isControl(String character) {
    return character.runes.every((int rune) => rune < 0x20 || rune == 0x7f);
  }
}
