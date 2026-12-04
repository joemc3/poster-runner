// A subscriber handshake that meets an error completes with false, never
// with an error: the subscription callback does not await it, so an error
// would be an unhandled asynchronous error. Hub note on order
// poster-runner-2026-12-03-01.

import 'package:flutter_test/flutter_test.dart';

import 'package:app/providers/back_office_provider.dart';
import 'package:app/providers/ble_connection_provider.dart';
import 'package:app/services/ble_server_service.dart';
import 'package:app/services/sync_service.dart';

import '../helpers/hive_test_helper.dart';

/// A server whose subscriber check throws, the first [throwsLeft] times
class ThrowingServer extends BleServerService {
  ThrowingServer() : super(queryAdvertising: () async => false);

  int throwsLeft = 1;

  @override
  bool get hasStatusSubscriber {
    if (throwsLeft > 0) {
      throwsLeft--;
      throw StateError('stand-in failure');
    }
    return false;
  }
}

void main() {
  late HiveTestEnvironment hive;
  late BackOfficeProvider backOffice;

  setUp(() async {
    hive = await HiveTestEnvironment.create();
    backOffice = BackOfficeProvider(hive.persistenceService);
  });

  tearDown(() async {
    backOffice.dispose();
    await hive.dispose();
  });

  test('an error in the subscriber handshake completes it with false, and the next one starts afresh', () async {
    final ThrowingServer server = ThrowingServer();
    final SyncService sync = SyncService(
      bleServerService: server,
      connectionProvider: BleConnectionProvider(),
      persistenceService: hive.persistenceService,
      backOfficeProvider: backOffice,
    );

    expect(await sync.handshakeForSubscriber(), isFalse);
    // The loop is not left marked as running: the next subscription runs its
    // own (it stops at once, with no subscriber).
    expect(await sync.handshakeForSubscriber(), isFalse);
    expect(server.throwsLeft, 0);
  });
}
