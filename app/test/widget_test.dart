// Smoke test: the app launches on the role selection screen.
//
// The app reads the global `persistenceService` from main.dart, so Hive is
// opened in a temporary directory and that global is set before pumping.

import 'package:flutter_test/flutter_test.dart';

import 'package:app/main.dart';

import 'helpers/hive_test_helper.dart';

void main() {
  late HiveTestEnvironment hive;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    persistenceService = hive.persistenceService;
  });

  tearDown(() async {
    await hive.dispose();
  });

  testWidgets('App launches with role selection', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const PosterRunnerApp());

    // Verify that role selection screen is displayed
    expect(find.text('Poster Runner'), findsOneWidget);
    expect(find.text('Select Your Role'), findsOneWidget);
    expect(find.text('Front Desk'), findsOneWidget);
    expect(find.text('Back Office'), findsOneWidget);
  });
}
