// Widget tests for scanning on the Back Office screen: providers over Hive in a
// temporary directory, no BLE. Hive file IO is real, so every step that writes
// (scans, PULL, Clear All) runs inside tester.runAsync: a Hive write started
// under the test's fake time leaves its box unable to close at teardown.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/providers/theme_provider.dart';
import 'package:app/scanner/scan_keyboard_capture.dart';
import 'package:app/scanner/scan_release_controller.dart';
import 'package:app/screens/back_office/back_office_home.dart';

import '../../helpers/hive_test_helper.dart';

void main() {
  late HiveTestEnvironment hive;
  late BackOfficeProvider backOffice;
  late ThemeProvider theme;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    backOffice = BackOfficeProvider(hive.persistenceService);
    theme = ThemeProvider();
    // Let ThemeProvider open its preferences box.
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  /// Let real Hive IO finish, then rebuild.
  ///
  /// Writes started under fake time need both: the real event loop for the
  /// file IO and a pump for their continuations. A few rounds of each let every
  /// pending write (and Hive's write lock) finish.
  Future<void> settleIo(WidgetTester tester) async {
    for (int round = 0; round < 6; round++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  /// Press the button found by [finder] with its own onPressed, run with the
  /// real event loop. Hive writes started under the test's fake time leave
  /// Hive unable to close, so every step that writes runs for real.
  Future<void> pressWithIo(WidgetTester tester, Finder finder) async {
    final ButtonStyleButton button = tester.widget<ButtonStyleButton>(finder);
    await tester.runAsync(() async {
      button.onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settleIo(tester);
  }

  /// Pump BackOfficeHome over the providers. Also registers the cleanup: Hive
  /// is closed with real async (a plain tearDown would wait on fake time).
  Future<void> pumpBackOffice(WidgetTester tester) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await settleIo(tester);
      await tester.runAsync(() async {
        backOffice.dispose();
        await hive.dispose();
      });
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<BleConnectionProvider>(create: (_) => BleConnectionProvider()),
          ChangeNotifierProvider<BackOfficeProvider>.value(value: backOffice),
        ],
        // A plain Material 3 theme: AppTheme fetches Google Fonts over the network.
        child: MaterialApp(theme: ThemeData(useMaterial3: true), home: const BackOfficeHome()),
      ),
    );
    await tester.pump();
  }

  /// Deliver [text] as scanner key events (10 ms apart from [start], then
  /// Enter) through HardwareKeyboard, where BackOfficeHome's capture listens.
  /// Returns the Enter's timestamp.
  Duration scanKeys(String text, {Duration start = const Duration(seconds: 100)}) {
    Duration at = start;
    for (final int rune in text.runes) {
      HardwareKeyboard.instance.handleKeyEvent(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: LogicalKeyboardKey.keyA,
          character: String.fromCharCode(rune),
          timeStamp: at,
        ),
      );
      HardwareKeyboard.instance.handleKeyEvent(
        KeyUpEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: LogicalKeyboardKey.keyA,
          timeStamp: at + const Duration(milliseconds: 2),
        ),
      );
      at += const Duration(milliseconds: 10);
    }
    HardwareKeyboard.instance.handleKeyEvent(
      KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: LogicalKeyboardKey.enter,
        character: '\n',
        timeStamp: at,
      ),
    );
    HardwareKeyboard.instance.handleKeyEvent(
      KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: LogicalKeyboardKey.enter,
        timeStamp: at + const Duration(milliseconds: 2),
      ),
    );
    return at;
  }

  testWidgets('PULL with no badge releases with the fixed message', (WidgetTester tester) async {
    await tester.runAsync(
      () => backOffice.addRequestToQueue(
        PosterRequest(
          uniqueId: 'id-1',
          posterNumber: 'B211',
          timestampSent: DateTime.utc(2026, 12, 2, 9),
          status: RequestStatus.sent,
          isSynced: true,
          source: RequestSource.frontDesk,
        ),
      ),
    );
    await pumpBackOffice(tester);
    expect(find.text('B211'), findsOneWidget);

    await pressWithIo(tester, find.widgetWithText(ElevatedButton, 'PULL'));

    expect(backOffice.activeQueue, isEmpty);
    final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-1');
    expect(stored?.status, RequestStatus.fulfilled);
    expect(stored?.releasedToBadge, kPullNoBadgeMessage);
    expect(find.text('B211 marked as pulled'), findsOneWidget);
  });

  testWidgets('a scanned badge shows the waiting banner', (WidgetTester tester) async {
    await pumpBackOffice(tester);
    expect(find.byKey(const Key('waiting-badge-banner')), findsNothing);

    await tester.runAsync(() async {
      scanKeys('BADGE-ADA');
      // Let the capture's Enter hold run out (real time).
      await Future<void>.delayed(kScanMaxInterKeyGap * (kScanEnterHoldSlack + 1));
    });
    await settleIo(tester);

    expect(find.byKey(const Key('waiting-badge-banner')), findsOneWidget);
    expect(find.textContaining('Badge scanned: BADGE-ADA - scan the poster'), findsOneWidget);

    // Unmounting records the waiting badge to review (a Hive write), so it runs
    // with the real event loop.
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(backOffice.reviewItems.single.kind, ReviewKind.badgeTimedOut);
  });

  testWidgets('a badge and a poster typed in one stream release the poster to that badge', (
    WidgetTester tester,
  ) async {
    // On 2026-12-02 an Eyoyo over Bluetooth sent a poster scan straight after a
    // badge, the poster's first key within the Enter hold, and both were taken
    // as one two-line badge.
    const String badge = '100001\$RSNA1226\$Ada\$Lovelace\$Example Co';
    await tester.runAsync(
      () => backOffice.addRequestToQueue(
        PosterRequest(
          uniqueId: 'id-a102',
          posterNumber: 'A102',
          timestampSent: DateTime.utc(2026, 12, 2, 15, 9),
          status: RequestStatus.sent,
          isSynced: true,
          source: RequestSource.frontDesk,
        ),
      ),
    );
    await pumpBackOffice(tester);

    await tester.runAsync(() async {
      final Duration enterAt = scanKeys(badge);
      scanKeys('006RSNA26_A102', start: enterAt + const Duration(milliseconds: 100));
      await Future<void>.delayed(kScanMaxInterKeyGap * (kScanEnterHoldSlack + 1));
    });
    await settleIo(tester);

    expect(backOffice.activeQueue, isEmpty);
    final PosterRequest? stored = hive.persistenceService.getFulfilledRequest('id-a102');
    expect(stored?.releasedToBadge, badge);
    expect(stored?.orderId, '006RSNA26');
    expect(backOffice.reviewItems, isEmpty);
  });

  testWidgets('a poster scanned without a badge shows in the review count', (
    WidgetTester tester,
  ) async {
    await pumpBackOffice(tester);
    final Finder badge = find.byKey(const Key('review-count-badge'));
    expect(find.descendant(of: badge, matching: find.text('1')), findsNothing);

    await tester.runAsync(() async {
      scanKeys('006RSNA26_T5B-SPCA-9');
      // Let the capture's Enter hold run out (real time).
      await Future<void>.delayed(kScanMaxInterKeyGap * (kScanEnterHoldSlack + 1));
    });
    await settleIo(tester);

    expect(backOffice.reviewCount, 1);
    expect(backOffice.reviewItems.single.kind, ReviewKind.posterWithoutBadge);
    expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget);
  });

  testWidgets('the review list shows items and Clear All empties it', (WidgetTester tester) async {
    await tester.runAsync(() async {
      await backOffice.addReviewItem(
        ReviewItem(
          id: 'r-1',
          kind: ReviewKind.alreadyReleased,
          scanText: '006RSNA26_T5B-SPCA-9',
          scannedAt: DateTime(2026, 12, 2, 10),
          posterNumber: 'T5B-SPCA-9',
          earlierReleaseAt: DateTime(2026, 12, 2, 9, 15),
          earlierReleaseBadge: 'BADGE-ADA',
        ),
      );
      await backOffice.addReviewItem(
        ReviewItem(
          id: 'r-2',
          kind: ReviewKind.badgeTimedOut,
          scanText: 'BADGE-GRACE',
          scannedAt: DateTime(2026, 12, 2, 10, 5),
        ),
      );
    });
    await pumpBackOffice(tester);

    await tester.tap(find.byKey(const Key('review-count-badge')));
    await tester.pumpAndSettle();

    expect(find.text('Needs Review'), findsOneWidget);
    expect(find.text('Poster already released'), findsOneWidget);
    expect(find.text('Badge timed out'), findsOneWidget);
    expect(find.text('Poster T5B-SPCA-9'), findsOneWidget);
    expect(find.text('Earlier badge: BADGE-ADA'), findsOneWidget);
    expect(find.text('Released earlier at 9:15:00 AM'), findsOneWidget);

    await pressWithIo(tester, find.widgetWithText(TextButton, 'Clear All'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all review items?'), findsOneWidget);
    await pressWithIo(tester, find.widgetWithText(TextButton, 'Clear All').last);
    await tester.pumpAndSettle();

    expect(backOffice.reviewCount, 0);
    expect(find.text('Nothing to review.'), findsOneWidget);
  });
}
