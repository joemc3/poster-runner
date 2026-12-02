/// Shared Hive setup for tests.
///
/// Tests cannot use `Hive.initFlutter()` (it needs platform channels), so each
/// test opens Hive in its own temporary directory with `Hive.init` and gets a
/// fully initialized [PersistenceService] over it.
library;

import 'dart:io';

import 'package:hive/hive.dart';

import 'package:app/services/persistence_service.dart';

/// A Hive store in a temporary directory, with a [PersistenceService] over it.
class HiveTestEnvironment {
  HiveTestEnvironment._(this.directory, this.persistenceService);

  /// The temporary directory Hive writes its box files to.
  final Directory directory;

  /// The persistence service opened over [directory].
  PersistenceService persistenceService;

  /// Create a temporary directory, point Hive at it, and open every box.
  static Future<HiveTestEnvironment> create() async {
    final Directory directory = await Directory.systemTemp.createTemp('poster_runner_hive_');
    Hive.init(directory.path);
    final PersistenceService service = PersistenceService();
    await service.initialize();
    return HiveTestEnvironment._(directory, service);
  }

  /// Simulate an app restart: close Hive, then reopen it from the same directory.
  ///
  /// Replaces [persistenceService] with a new, initialized instance and returns it.
  Future<PersistenceService> restart() async {
    await Hive.close();
    Hive.init(directory.path);
    final PersistenceService service = PersistenceService();
    await service.initialize();
    persistenceService = service;
    return service;
  }

  /// Close Hive and delete the temporary directory.
  Future<void> dispose() async {
    await Hive.close();
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  }
}
