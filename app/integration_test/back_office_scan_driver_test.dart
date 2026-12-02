// Test driver for the real macOS app: scan to release on the Back Office.
//
// Runs the actual app (real engine, real plugins, real Back Office start-up,
// including BLE advertising) against a Hive store in a temporary directory, so
// it never touches the app's own data. Scans are delivered as fast keyboard
// input: timed key events, 10 ms apart and ended by Enter, through the same
// HardwareKeyboard handler a Bluetooth HID scanner feeds. At the end it saves a
// screenshot of the Back Office screen and prints its path.
//
// Run from app/:  flutter test integration_test/back_office_scan_driver_test.dart -d macos

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'package:app/main.dart' as app;
import 'package:app/providers/back_office_provider.dart';
import 'package:app/screens/back_office/back_office_home.dart';
import 'package:app/services/persistence_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Duration clock = Duration.zero;

  /// Type [text] as a scanner would: 10 ms per key, then Enter.
  Future<void> scan(WidgetTester tester, String text) async {
    clock += const Duration(seconds: 5);
    for (final int rune in text.runes) {
      HardwareKeyboard.instance.handleKeyEvent(KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: LogicalKeyboardKey.keyA,
        character: String.fromCharCode(rune),
        timeStamp: clock,
      ));
      HardwareKeyboard.instance.handleKeyEvent(KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: LogicalKeyboardKey.keyA,
        timeStamp: clock + const Duration(milliseconds: 2),
      ));
      clock += const Duration(milliseconds: 10);
    }
    HardwareKeyboard.instance.handleKeyEvent(KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: LogicalKeyboardKey.enter,
      character: '\n',
      timeStamp: clock,
    ));
    HardwareKeyboard.instance.handleKeyEvent(KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: LogicalKeyboardKey.enter,
      timeStamp: clock + const Duration(milliseconds: 2),
    ));
    // The capture holds a scan briefly after Enter (a multi-line badge may go
    // on); wait for real so the held scan is emitted.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 10));
  }

  testWidgets('Back Office: badge then poster, review list count', (WidgetTester tester) async {
    final Directory dir = await Directory.systemTemp.createTemp('prunner_driver_');
    Hive.init(dir.path);
    app.persistenceService = PersistenceService();
    await app.persistenceService.initialize();

    final GlobalKey boundaryKey = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: boundaryKey, child: const app.PosterRunnerApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Back Office'));
    // Back Office start-up adds the BLE service, which can take several seconds on macOS.
    for (int i = 0; i < 120 && find.byType(BackOfficeHome).evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
    }
    if (find.byType(BackOfficeHome).evaluate().isEmpty) {
      // ignore: avoid_print
      print('ON SCREEN: ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList()}');
    }
    expect(find.byType(BackOfficeHome), findsOneWidget, reason: 'Back Office did not open');
    await tester.pumpAndSettle();

    // Two Front Desk requests for one poster number, and one other.
    final BackOfficeProvider backOffice = Provider.of<BackOfficeProvider>(
        tester.element(find.byType(BackOfficeHome)),
        listen: false);
    final DateTime now = DateTime.now();
    for (final List<Object> r in <List<Object>>[
      <Object>['drv-1', 'T5B-SPCA-9', 3],
      <Object>['drv-2', 'A457', 2],
      <Object>['drv-3', 'T5B-SPCA-9', 1],
    ]) {
      await backOffice.handleIncomingRequest(<String, dynamic>{
        'uniqueId': r[0],
        'posterNumber': r[1],
        'timestampSent': now.subtract(Duration(minutes: r[2] as int)).toIso8601String(),
      });
    }
    await tester.pumpAndSettle();
    expect(backOffice.activeQueue.length, 3);

    // Badge, then poster: releases both pending T5B-SPCA-9 requests.
    await scan(tester, 'BADGE-0042-JANE-DOE');
    await scan(tester, '006RSNA26_T5B-SPCA-9');
    expect(backOffice.activeQueue.map((r) => r.posterNumber), <String>['A457']);

    // Poster with no badge waiting: review list.
    await scan(tester, '006RSNA26_C12-ABC-1');
    // Badge, then the poster released a moment ago: review list, badge stays waiting.
    await scan(tester, 'BADGE-0043-JOHN-ROE');
    await scan(tester, '006RSNA26_T5B-SPCA-9');
    expect(backOffice.reviewCount, 2);

    // Human-speed typing is not a scan.
    clock += const Duration(seconds: 5);
    for (final String ch in 'X99'.split('')) {
      HardwareKeyboard.instance.handleKeyEvent(KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyX,
        logicalKey: LogicalKeyboardKey.keyX,
        character: ch,
        timeStamp: clock,
      ));
      HardwareKeyboard.instance.handleKeyEvent(KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyX,
        logicalKey: LogicalKeyboardKey.keyX,
        timeStamp: clock + const Duration(milliseconds: 5),
      ));
      clock += const Duration(milliseconds: 180);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(backOffice.reviewCount, 2);

    // Let the last SnackBar clear, then capture the screen.
    await Future<void>.delayed(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final RenderRepaintBoundary boundary =
        boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final ui.Image image = await boundary.toImage(pixelRatio: 2);
    final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
    final File shot = File('${dir.path}/back_office_review_count.png');
    await shot.writeAsBytes(png!.buffer.asUint8List());
    // ignore: avoid_print
    print('SCREENSHOT: ${shot.path}');
    // ignore: avoid_print
    print('QUEUE: ${backOffice.activeQueue.map((r) => r.posterNumber).toList()} '
        'REVIEW: ${backOffice.reviewItems.map((r) => r.kind.name).toList()} '
        'RELEASED: ${backOffice.getFulfilledRequests().map((r) => '${r.posterNumber}->${r.releasedToBadge}').toList()}');
  });
}
