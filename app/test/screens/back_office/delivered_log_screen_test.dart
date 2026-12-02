// Widget tests for the Back Office Delivered log: rows, search by badge text,
// and Clear All taking the review list with it. Providers over Hive in a
// temporary directory, no BLE. As in back_office_scanning_test.dart, every step
// that writes to Hive runs inside tester.runAsync.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:app/models/poster_request.dart';
import 'package:app/models/review_item.dart';
import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/providers/theme_provider.dart';
import 'package:app/scanner/scan_release_controller.dart';
import 'package:app/screens/back_office/back_office_home.dart';
import 'package:app/screens/back_office/fulfilled_log_screen.dart';

import '../../helpers/hive_test_helper.dart';

const String adaBadge =
    'BEGIN:VCARD\r\n'
    'VERSION:3.0\r\n'
    'FN:Ada Lovelace\r\n'
    'ORG:Analytical Engine Society\r\n'
    'EMAIL:ada@example.org\r\n'
    'END:VCARD';

PosterRequest released(
  String uniqueId,
  String posterNumber, {
  String? badge,
  String? orderId,
  String? title,
}) {
  return PosterRequest(
    uniqueId: uniqueId,
    posterNumber: posterNumber,
    status: RequestStatus.fulfilled,
    timestampSent: DateTime(2026, 12, 2, 9),
    timestampPulled: DateTime(2026, 12, 2, 9, 30),
    isSynced: true,
    releasedToBadge: badge,
    orderId: orderId,
    posterTitle: title,
    source: RequestSource.scan,
  );
}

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
  Future<void> settleIo(WidgetTester tester) async {
    for (int round = 0; round < 6; round++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  /// Press the button found by [finder] with its own onPressed, with the real
  /// event loop, so the Hive writes it starts can finish.
  Future<void> pressWithIo(WidgetTester tester, Finder finder) async {
    final ButtonStyleButton button = tester.widget<ButtonStyleButton>(finder);
    await tester.runAsync(() async {
      button.onPressed!();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settleIo(tester);
  }

  /// Seed records and review items, pump BackOfficeHome, open the Delivered tab.
  Future<void> pumpDeliveredLog(
    WidgetTester tester, {
    List<PosterRequest> records = const <PosterRequest>[],
    List<ReviewItem> reviewItems = const <ReviewItem>[],
  }) async {
    await tester.runAsync(() async {
      for (final PosterRequest r in records) {
        await hive.persistenceService.saveFulfilledRequest(r);
      }
      for (final ReviewItem item in reviewItems) {
        await backOffice.addReviewItem(item);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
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
    await tester.tap(find.text('Delivered'));
    await tester.pumpAndSettle();
  }

  Finder inLog(Finder finder) =>
      find.descendant(of: find.byType(FulfilledLogScreen), matching: finder);

  testWidgets('rows show the recipient on one line and the PULL message', (
    WidgetTester tester,
  ) async {
    await pumpDeliveredLog(
      tester,
      records: <PosterRequest>[
        released('id-1', 'T5B-SPCA-9', badge: adaBadge, orderId: '006RSNA26', title: 'Graphene'),
        released('id-2', 'B211', badge: kPullNoBadgeMessage),
      ],
    );

    expect(tester.takeException(), isNull);
    final Text recipient = tester.widget<Text>(
      find.byKey(const ValueKey<String>('delivered-recipient-id-1')),
    );
    expect(recipient.maxLines, 1);
    expect(recipient.data, isNot(contains('\n')));
    expect(recipient.data, contains('FN:Ada Lovelace'));
    expect(inLog(find.text('Order 006RSNA26 - Graphene')), findsOneWidget);
    expect(inLog(find.text(kPullNoBadgeMessage)), findsOneWidget);
  });

  testWidgets('search filters by badge text', (WidgetTester tester) async {
    await pumpDeliveredLog(
      tester,
      records: <PosterRequest>[
        released('id-1', 'T5B-SPCA-9', badge: adaBadge),
        released('id-2', 'B211', badge: 'BADGE-GRACE-HOPPER'),
        released('id-3', 'A457'),
      ],
    );
    expect(inLog(find.text('T5B-SPCA-9')), findsOneWidget);
    expect(inLog(find.text('B211')), findsOneWidget);
    expect(inLog(find.text('A457')), findsOneWidget);

    await tester.enterText(inLog(find.byType(TextField)), 'lovelace');
    await tester.pump();

    expect(inLog(find.text('T5B-SPCA-9')), findsOneWidget);
    expect(inLog(find.text('B211')), findsNothing);
    expect(inLog(find.text('A457')), findsNothing);

    await tester.enterText(inLog(find.byType(TextField)), 'grace');
    await tester.pump();

    expect(inLog(find.text('T5B-SPCA-9')), findsNothing);
    expect(inLog(find.text('B211')), findsOneWidget);
  });

  testWidgets('Clear All names both lists, then empties the log and the review count', (
    WidgetTester tester,
  ) async {
    await pumpDeliveredLog(
      tester,
      records: <PosterRequest>[
        released('id-1', 'T5B-SPCA-9', badge: adaBadge),
        released('id-2', 'B211', badge: kPullNoBadgeMessage),
      ],
      reviewItems: <ReviewItem>[
        ReviewItem(
          id: 'r-1',
          kind: ReviewKind.alreadyReleased,
          scanText: '006RSNA26_T5B-SPCA-9',
          scannedAt: DateTime(2026, 12, 2, 10),
          posterNumber: 'T5B-SPCA-9',
        ),
        ReviewItem(
          id: 'r-2',
          kind: ReviewKind.badgeTimedOut,
          scanText: 'BADGE-GRACE',
          scannedAt: DateTime(2026, 12, 2, 10, 5),
        ),
      ],
    );
    final Finder reviewBadge = find.byKey(const Key('review-count-badge'));
    expect(find.descendant(of: reviewBadge, matching: find.text('2')), findsOneWidget);

    await tester.tap(inLog(find.byIcon(Icons.settings)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();

    expect(find.text('Clear delivered log and review list?'), findsOneWidget);
    expect(
      find.textContaining(
        'This will permanently delete all 2 delivered record(s) and the 2 item(s) on the '
        'review list.',
      ),
      findsOneWidget,
    );

    await pressWithIo(tester, find.widgetWithText(TextButton, 'Clear All'));
    await tester.pumpAndSettle();

    expect(backOffice.getFulfilledCount(), 0);
    expect(backOffice.reviewCount, 0);
    expect(find.descendant(of: reviewBadge, matching: find.text('2')), findsNothing);
    expect(find.descendant(of: reviewBadge, matching: find.text('0')), findsNothing);
    expect(inLog(find.text('T5B-SPCA-9')), findsNothing);
    expect(find.text('Delivered log and review list cleared'), findsOneWidget);
  });

  testWidgets('Clear All is offered when only the review list has items', (
    WidgetTester tester,
  ) async {
    await pumpDeliveredLog(
      tester,
      reviewItems: <ReviewItem>[
        ReviewItem(
          id: 'r-1',
          kind: ReviewKind.posterWithoutBadge,
          scanText: '006RSNA26_T5B-SPCA-9',
          scannedAt: DateTime(2026, 12, 2, 10),
        ),
      ],
    );

    await tester.tap(inLog(find.byIcon(Icons.settings)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear All'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'This will permanently delete the 1 item(s) on the review list. '
        'The delivered log is already empty.',
      ),
      findsOneWidget,
    );
    await pressWithIo(tester, find.widgetWithText(TextButton, 'Clear All'));
    await tester.pumpAndSettle();
    expect(backOffice.reviewCount, 0);
  });
}
