import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'ble_service.dart';
import 'ble_server_service.dart';
import 'sync_service.dart';
import 'permission_service.dart';
import '../providers/ble_connection_provider.dart';
import '../providers/front_desk_provider.dart';
import '../providers/back_office_provider.dart';
import 'persistence_service.dart';

/// BLE Initializer
///
/// Helper service to initialize BLE services based on device role.
/// This is called when the user selects their role (Front Desk or Back Office).
///
/// Front Desk Role:
/// - Creates BleService (GATT Client)
/// - Creates SyncService with FrontDeskProvider
/// - Injects into BleConnectionProvider and FrontDeskProvider
///
/// Back Office Role:
/// - Creates BleServerService (GATT Server)
/// - Creates SyncService with BackOfficeProvider
/// - Injects into BleConnectionProvider and BackOfficeProvider
///
/// Usage:
/// ```dart
/// await BleInitializer.initializeForFrontDesk(context);
/// // or
/// await BleInitializer.initializeForBackOffice(context);
/// ```
class BleInitializer {
  /// The Back Office's reaction to a client subscribing to Queue Status (B)
  ///
  /// Starts the reconnection handshake ([SyncService.handshakeForSubscriber]:
  /// one at a time, a failed one tried again while the Front Desk stays
  /// subscribed), so status updates saved unsynced while no Front Desk was
  /// subscribed go out on B in Step 2 and are then marked synced. Returns the
  /// result, for tests; the app ignores it (the handshake catches its own
  /// errors).
  @visibleForTesting
  static Future<bool> Function(String deviceId) handshakeOnStatusSubscribe(SyncService syncService) {
    return (String deviceId) {
      debugPrint('[BLE Initializer] $deviceId subscribed to Queue Status; starting the Back Office handshake');
      return syncService.handshakeForSubscriber();
    };
  }

  /// Initialize BLE services for Front Desk role
  ///
  /// Creates GATT Client services and wires up FrontDeskProvider
  static Future<void> initializeForFrontDesk(dynamic context) async {
    debugPrint('[BLE Initializer] Initializing for Front Desk');

    try {
      // Request Bluetooth permissions first (Android 12+, iOS)
      final permissionService = PermissionService();
      final permissionsGranted = await permissionService.requestBluetoothPermissions();

      if (!permissionsGranted) {
        throw Exception(
          'Bluetooth permissions not granted. '
          'Please enable Bluetooth permissions in system settings.',
        );
      }

      // Get providers
      final bleConnectionProvider =
          Provider.of<BleConnectionProvider>(context, listen: false);
      final frontDeskProvider =
          Provider.of<FrontDeskProvider>(context, listen: false);
      final persistenceService =
          Provider.of<PersistenceService>(context, listen: false);

      // Create BLE service (GATT Client)
      final bleService = BleService(role: DeviceRole.frontDesk);

      // CRITICAL: Set up connection state change callback
      // This ensures the UI updates when connection state changes
      bleService.onConnectionStateChanged = bleConnectionProvider.handleConnectionStateChange;

      // Create sync service
      final syncService = SyncService(
        bleService: bleService,
        connectionProvider: bleConnectionProvider,
        persistenceService: persistenceService,
        frontDeskProvider: frontDeskProvider,
      );

      // Set up BLE service callbacks
      bleService.onStatusUpdateReceived = syncService.handleIncomingStatusUpdate;

      // Wire up providers
      bleConnectionProvider.setSyncService(syncService);
      frontDeskProvider.setSyncService(syncService);

      // Wait for Bluetooth to be ready before scanning (critical for macOS)
      debugPrint('[BLE Initializer] Waiting for Bluetooth to be ready...');
      await bleService.waitForBluetoothReady();
      debugPrint('[BLE Initializer] Bluetooth is ready!');

      // Start scanning for Back Office
      debugPrint('[BLE Initializer] Starting BLE scan for Back Office...');
      syncService.startScan();

      debugPrint('[BLE Initializer] Front Desk initialization complete');
    } catch (e) {
      debugPrint('[BLE Initializer] Failed to initialize Front Desk: $e');
      rethrow;
    }
  }

  /// Initialize BLE services for Back Office role
  ///
  /// Creates GATT Server services and wires up BackOfficeProvider
  static Future<void> initializeForBackOffice(dynamic context) async {
    debugPrint('[BLE Initializer] Initializing for Back Office');

    try {
      // Request Bluetooth permissions first (Android 12+, iOS)
      final permissionService = PermissionService();
      final permissionsGranted = await permissionService.requestBluetoothPermissions();

      if (!permissionsGranted) {
        throw Exception(
          'Bluetooth permissions not granted. '
          'Please enable Bluetooth permissions in system settings.',
        );
      }

      // Get providers
      final bleConnectionProvider =
          Provider.of<BleConnectionProvider>(context, listen: false);
      final backOfficeProvider =
          Provider.of<BackOfficeProvider>(context, listen: false);
      final persistenceService =
          Provider.of<PersistenceService>(context, listen: false);

      // Create BLE server service (GATT Server)
      final bleServerService = BleServerService();
      await bleServerService.initialize();

      // Create sync service
      final syncService = SyncService(
        bleServerService: bleServerService,
        connectionProvider: bleConnectionProvider,
        persistenceService: persistenceService,
        backOfficeProvider: backOfficeProvider,
      );

      // Set up BLE server callbacks
      bleServerService.onRequestReceived = syncService.handleIncomingRequest;
      bleServerService.onClientConnectionChanged = (connected) {
        debugPrint('[BLE Initializer] Client connection changed: $connected');
        if (connected) {
          bleConnectionProvider.setConnectedStatus();
        }
        // Note: Don't set disconnected for server - it stays advertising
      };
      // A Front Desk subscribing to Queue Status (B) starts the Back Office
      // handshake, whose Step 2 sends the updates no one was subscribed for
      bleServerService.onStatusSubscribed = handshakeOnStatusSubscribe(syncService);
      backOfficeProvider.onQueueChanged = (queue) {
        bleServerService.fullQueueProvider = queue;
      };
      // Serve a restored queue and fulfilled log on Characteristic C at once,
      // before anything changes
      bleServerService.fullQueueProvider = backOfficeProvider.getFullQueueState();

      // Wire up providers
      bleConnectionProvider.setSyncService(syncService);
      backOfficeProvider.setSyncService(syncService);

      // Start advertising
      await bleServerService.startAdvertising();

      // CRITICAL: Update connection provider status to show we're ready
      // Back Office (server) shows as "connected" when advertising and ready to receive connections
      // This updates the BLE status icon in the UI to green
      bleConnectionProvider.setConnectedStatus();

      debugPrint('[BLE Initializer] Back Office advertising started and status updated');
      debugPrint('[BLE Initializer] Back Office initialization complete');
    } catch (e) {
      debugPrint('[BLE Initializer] Failed to initialize Back Office: $e');
      rethrow;
    }
  }
}
