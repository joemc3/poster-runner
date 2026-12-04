import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:ble_peripheral/ble_peripheral.dart';
import '../models/poster_request.dart';
import 'full_queue_pages.dart';

/// Thrown by [BleServerService.sendStatusUpdate] when no Front Desk is
/// subscribed to Queue Status (B)
///
/// Nothing was sent: the update stays unsynced and goes out in Step 2 of the
/// handshake that the next subscription to B starts.
class NoStatusSubscriberException implements Exception {
  const NoStatusSubscriberException(this.uniqueId);

  /// The request whose status update was not sent
  final String uniqueId;

  @override
  String toString() =>
      'NoStatusSubscriberException: no Front Desk is subscribed to Queue Status (B); '
      'status update for $uniqueId not sent';
}

/// Sends a value on a characteristic to its subscribers (the plugin's
/// `BlePeripheral.updateCharacteristic` in the app)
typedef UpdateCharacteristic = Future<void> Function(String characteristicId, Uint8List value);

/// BLE Server Service (Back Office GATT Server)
///
/// Handles Bluetooth Low Energy GATT server functionality for Back Office device.
/// Uses the ble_peripheral package to advertise and serve BLE characteristics.
///
/// Architecture:
/// - Back Office: GATT Server (advertises, accepts connections, serves data)
/// - Provides 3 characteristics: Request (A), Queue Status (B), Full Queue Sync (C)
///
/// See: docs/specs/BLE GATT Architecture Design.md
class BleServerService {
  /// [queryAdvertising] asks the platform whether it is advertising; the
  /// plugin's `BlePeripheral.isAdvertising` unless a test stands in for it.
  /// [updateCharacteristic] sends a Queue Status (B) value; the plugin's
  /// `BlePeripheral.updateCharacteristic` unless a test stands in for it.
  BleServerService({
    Future<bool?> Function()? queryAdvertising,
    UpdateCharacteristic? updateCharacteristic,
  })  : _queryAdvertising = queryAdvertising ?? BlePeripheral.isAdvertising,
        _updateCharacteristic = updateCharacteristic ?? _pluginUpdateCharacteristic;

  final Future<bool?> Function() _queryAdvertising;
  final UpdateCharacteristic _updateCharacteristic;

  static Future<void> _pluginUpdateCharacteristic(String characteristicId, Uint8List value) =>
      BlePeripheral.updateCharacteristic(characteristicId: characteristicId, value: value);

  // Service and characteristic UUIDs (same as in ble_service.dart)
  static const String serviceUuid = '0000A000-0000-1000-8000-00805F9B34FB';
  static const String requestCharacteristicUuid = '0000A001-0000-1000-8000-00805F9B34FB';
  static const String queueStatusCharacteristicUuid = '0000A002-0000-1000-8000-00805F9B34FB';
  static const String fullQueueSyncCharacteristicUuid = '0000A003-0000-1000-8000-00805F9B34FB';

  // Callbacks for data handling
  Function(PosterRequest)? onRequestReceived;
  Function(bool connected)? onClientConnectionChanged;

  /// Called with the device id each time a client subscribes to Queue Status
  /// (B); the app starts the Back Office handshake from it, so updates made
  /// while no one was subscribed go out (BleInitializer).
  void Function(String deviceId)? onStatusSubscribed;

  // Connection state
  bool _isAdvertising = false;
  bool _isClientConnected = false;

  // Devices subscribed to Queue Status (B). A status update is handed to the
  // platform only when one is: with no subscriber the plugin's update is a
  // silent success on both platforms, and on Apple the client flag above,
  // once set by a write, is never cleared (no connection callback there).
  // Even with a subscriber, delivery is not confirmed: ble_peripheral 2.4.0
  // has no flow control (SyncService paces Step 2; the Front Desk's Step 3
  // read covers a loss). The subscription callback is reliable on both:
  // Apple reports an unsubscribe (also on disconnect), Android an
  // unsubscribe for each subscribed characteristic on disconnect. The set
  // starts empty, so after a hot restart (debug only) a Front Desk still
  // subscribed from before is not known until it reconnects.
  final Set<String> _statusSubscribers = <String>{};

  /// Whether any client is subscribed to Queue Status (B)
  bool get hasStatusSubscriber => _statusSubscribers.isNotEmpty;

  // Devices already logged as writing without a subscription to B (once each)
  final Set<String> _loggedUnsubscribedWriters = <String>{};

  // Buffer for reassembling fragmented write requests
  final Map<String, List<int>> _writeBuffers = {};
  final Map<String, Timer> _writeTimers = {};

  // Full queue data provider (served in pages when Front Desk reads Characteristic C)
  set fullQueueProvider(List<PosterRequest> queue) {
    _cachedQueue = queue;
  }

  List<PosterRequest> _cachedQueue = [];

  // Characteristic C paged read: each device's page request (the parts of a
  // long write, joined, and its cursor) and the page it last read at offset 0. The page budget per device comes from its
  // reported payload limit (see pageBudget).
  late final FullQueuePageServer _fullQueuePages = FullQueuePageServer(
    records: () => _cachedQueue,
    budgetFor: (String deviceId) => pageBudget(_payloadLimits[deviceId]),
  );

  // Largest Characteristic B payload each client can take, in bytes, by device.
  // Filled from the plugin's MTU reports; a device's entry is removed when it
  // disconnects or unsubscribes from Characteristic B (an Apple Back Office
  // gets no connection callback, so the unsubscribe is the reliable signal
  // there). A notification goes to every subscribed client, so the smallest
  // entry applies.
  final Map<String, int> _payloadLimits = <String, int>{};

  /// Bytes of ATT overhead in a notification or indication (opcode and handle).
  ///
  /// Taken off only where the plugin reports the ATT MTU (Android). On Apple
  /// the plugin reports `maximumUpdateValueLength`, already a payload size.
  static const int attOverheadBytes = 3;

  /// Largest Characteristic B payload every known client can take, if known
  ///
  /// The smallest of the per-device limits; null when no device has reported.
  int? get maxPayloadBytes => smallestLimit(_payloadLimits.values);

  /// The smallest of [limits], or null when there are none
  static int? smallestLimit(Iterable<int> limits) {
    int? smallest;
    for (final int limit in limits) {
      if (smallest == null || limit < smallest) smallest = limit;
    }
    return smallest;
  }

  /// Whether two characteristic or service UUIDs name the same attribute
  ///
  /// Case is ignored, and a 16-bit (4 hex digits) or 32-bit (8 hex digits)
  /// short form is expanded to the Bluetooth base UUID
  /// (`0000XXXX-0000-1000-8000-00805F9B34FB`) first, because CoreBluetooth may
  /// report a characteristic in its short form ('A002').
  static bool sameUuid(String a, String b) => _fullUuid(a) == _fullUuid(b);

  static String _fullUuid(String uuid) {
    final String upper = uuid.trim().toUpperCase();
    if (upper.length == 4) return '0000$upper-0000-1000-8000-00805F9B34FB';
    if (upper.length == 8) return '$upper-0000-1000-8000-00805F9B34FB';
    return upper;
  }

  /// The payload limit for a value the plugin reported in its MTU callback
  ///
  /// [reportsAttMtu] is true where the reported value is the ATT MTU (Android):
  /// the payload is [reported] minus [attOverheadBytes]. Otherwise (Apple, where
  /// it is `maximumUpdateValueLength`) [reported] is the payload limit as is.
  static int payloadLimitFromReported(int reported, {required bool reportsAttMtu}) {
    return reportsAttMtu ? reported - attOverheadBytes : reported;
  }

  /// Encode a Queue Status (B) update in the largest form that fits
  ///
  /// Returns the UTF-8 bytes of [PosterRequest.toQueueStatusJson] when
  /// [maxPayloadBytes] is null or the full payload fits. Otherwise the middle
  /// form ([PosterRequest.toQueueStatusMediumJson], no `timestampSent`) when it
  /// fits, which still lets the Front Desk record a release it never sent.
  /// Otherwise the short form ([PosterRequest.toQueueStatusShortJson]), which
  /// the Front Desk handles as before; a release it never sent then reaches it
  /// through the Characteristic C read on the next reconnect.
  static Uint8List statusPayloadBytes(PosterRequest request, {int? maxPayloadBytes}) {
    final Uint8List full = _encode(request.toQueueStatusJson());
    if (maxPayloadBytes == null || full.length <= maxPayloadBytes) {
      return full;
    }
    final Uint8List medium = _encode(request.toQueueStatusMediumJson());
    if (medium.length <= maxPayloadBytes) {
      debugPrint(
        '[BLE Server] Status update for ${request.uniqueId} is ${full.length} bytes, over the '
        'client limit of $maxPayloadBytes; sending the middle form without timestampSent '
        '(${medium.length} bytes)',
      );
      return medium;
    }
    final Uint8List short = _encode(request.toQueueStatusShortJson());
    debugPrint(
      '[BLE Server] Status update for ${request.uniqueId} is ${full.length} bytes and the middle '
      'form ${medium.length} bytes, both over the client limit of $maxPayloadBytes; sending the '
      'short form (${short.length} bytes)',
    );
    return short;
  }

  static Uint8List _encode(Map<String, dynamic> json) =>
      Uint8List.fromList(utf8.encode(jsonEncode(json)));

  /// Is currently advertising
  bool get isAdvertising => _isAdvertising;

  /// Is client currently connected
  bool get isClientConnected => _isClientConnected;

  /// Initialize the BLE peripheral
  Future<void> initialize() async {
    debugPrint('[BLE Server] Initializing');

    try {
      await BlePeripheral.initialize();

      // Set up callbacks
      BlePeripheral.setAdvertisingStatusUpdateCallback(_handleAdvertisingStatusUpdate);
      BlePeripheral.setConnectionStateChangeCallback(handleConnectionStateChange);
      BlePeripheral.setReadRequestCallback(_handleReadRequest);
      BlePeripheral.setWriteRequestCallback(_handleWriteRequest);
      BlePeripheral.setMtuChangeCallback(handleMtuChange);
      BlePeripheral.setCharacteristicSubscriptionChangeCallback(handleSubscriptionChange);
      // The plugin keeps one Bluetooth state callback; nothing else in the app sets it.
      BlePeripheral.setBleStateChangeCallback(handleBleStateChange);

      debugPrint('[BLE Server] Initialization complete');
    } catch (e) {
      debugPrint('[BLE Server] Initialization failed: $e');
      rethrow;
    }
  }

  /// Start advertising as Back Office GATT Server
  Future<void> startAdvertising() async {
    debugPrint('[BLE Server] Starting advertising');

    try {
      // Clear any existing services
      debugPrint('[BLE Server] Clearing existing services...');
      await BlePeripheral.clearServices();

      // Add delay to allow cleanup to complete (especially on macOS)
      await Future.delayed(const Duration(seconds: 1));

      // Add Poster Runner Service with 3 characteristics
      debugPrint('[BLE Server] Creating GATT service...');
      final service = BleService(
        uuid: serviceUuid,
        primary: true,
        characteristics: [
          // Characteristic A: Request (Front Desk writes new requests)
                    BleCharacteristic(
                      uuid: requestCharacteristicUuid,
                      properties: [
                        CharacteristicProperties.write.index,
                        CharacteristicProperties.writeWithoutResponse.index,
                      ],
                      permissions: [
                        AttributePermissions.writeable.index,
                      ],
                    ),
          
                    // Characteristic B: Queue Status (Back Office notifies status updates)
                    // Note: CCCD descriptor is automatically added by ble_peripheral when notify property is set
                    BleCharacteristic(
                      uuid: queueStatusCharacteristicUuid,
                      properties: [
                        CharacteristicProperties.notify.index,
                        CharacteristicProperties.read.index, // Allow reading current value
                      ],
                      permissions: [
                        AttributePermissions.readable.index,
                      ],
                    ),
          
                    // Characteristic C: Full Queue Sync (Front Desk writes a page
                    // request, then reads that page of the full state)
                    BleCharacteristic(
                      uuid: fullQueueSyncCharacteristicUuid,
                      properties: [
                        CharacteristicProperties.read.index,
                        CharacteristicProperties.write.index, // Write With Response
                      ],
                      permissions: [
                        AttributePermissions.readable.index,
                        AttributePermissions.writeable.index,
                      ],
                    ),        ],
      );

      // Add service with extended timeout for macOS
      debugPrint('[BLE Server] Adding service to BLE stack (this may take 10-15 seconds on macOS)...');
      debugPrint('[BLE Server] Service configuration:');
      debugPrint('  - Characteristic A (Request): $requestCharacteristicUuid');
      debugPrint('  - Characteristic B (Queue Status): $queueStatusCharacteristicUuid with CCCD');
      debugPrint('  - Characteristic C (Full Queue): $fullQueueSyncCharacteristicUuid');

      await BlePeripheral.addService(service).timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          throw TimeoutException(
            'Service addition timed out after 20 seconds. '
            'macOS has known limitations with BLE peripheral mode. '
            'Please try testing on iOS or Android devices for full functionality. '
            'See README.md troubleshooting section for details.',
          );
        },
      );
      debugPrint('[BLE Server] Service added successfully');

      // Start advertising with device name
      // Note: Keep name short to fit in BLE advertising packet (31 byte limit)
      debugPrint('[BLE Server] Starting BLE advertising...');
      await BlePeripheral.startAdvertising(
        services: [serviceUuid],
        localName: 'PosterRunner-BO', // Shortened to fit BLE 31-byte limit
      );
      debugPrint('[BLE Server] Advertising started successfully');
    } catch (e) {
      debugPrint('[BLE Server] Failed to start advertising: $e');
      if (e is TimeoutException) {
        debugPrint('[BLE Server] TIMEOUT DETAILS: ${e.message}');
      }
      rethrow;
    }
  }

  /// Stop advertising
  ///
  /// Forgets the subscribers to B first: updates stay unsynced until a Front
  /// Desk subscribes again.
  Future<void> stopAdvertising() async {
    debugPrint('[BLE Server] Stopping advertising');
    _statusSubscribers.clear();

    try {
      await BlePeripheral.stopAdvertising();
      _advertisingReports++;
      _isAdvertising = false;
      debugPrint('[BLE Server] Advertising stopped');
    } catch (e) {
      debugPrint('[BLE Server] Failed to stop advertising: $e');
    }
  }

  /// Send status update to the subscribed Front Desk client
  ///
  /// Uses Queue Status Characteristic (B) with Indicate property. Throws a
  /// [StateError] when not advertising, and a [NoStatusSubscriberException]
  /// when no client is subscribed to B (nothing is sent; the caller leaves
  /// the update unsynced for the next handshake).
  Future<void> sendStatusUpdate(PosterRequest request) async {
    if (!_isAdvertising) {
      throw StateError('Not advertising - cannot send status update');
    }

    if (!hasStatusSubscriber) {
      debugPrint('[BLE Server] No client subscribed to Queue Status - status update not sent');
      throw NoStatusSubscriberException(request.uniqueId);
    }

    debugPrint('[BLE Server] Sending status update for ${request.uniqueId}');

    try {
      // Full Queue Status payload, or the short form when it does not fit
      final Uint8List data = statusPayloadBytes(request, maxPayloadBytes: maxPayloadBytes);

      // Send notification to the subscribed client
      await _updateCharacteristic(queueStatusCharacteristicUuid, data);
      debugPrint('[BLE Server] Status update sent successfully');
    } catch (e) {
      debugPrint('[BLE Server] Failed to send status update: $e');
      rethrow;
    }
  }

  // ============================================================================
  // CALLBACK HANDLERS
  // ============================================================================

  /// Handle advertising status changes
  void _handleAdvertisingStatusUpdate(bool advertising, String? error) {
    unawaited(handleAdvertisingStatusUpdate(advertising, error));
  }

  /// Record an advertising status report from the plugin
  ///
  /// A failed start can mean the platform is advertising already: after a hot
  /// restart the native side outlives the Dart code, and macOS answers
  /// "Advertising has already started." (Android: "Already started"). The
  /// message is localised on Apple, so the platform is asked instead of the
  /// text being matched; when it says it is advertising, so are we.
  ///
  /// Only a failed start asks: Android's answer is a cached flag that a later
  /// failure or Bluetooth turning off does not clear. An answer that comes
  /// back after a newer report or a stop is ignored.
  @visibleForTesting
  Future<void> handleAdvertisingStatusUpdate(bool advertising, String? error) async {
    debugPrint('[BLE Server] Advertising status: advertising=$advertising, error=$error');

    final int report = ++_advertisingReports;
    _isAdvertising = advertising;

    if (error != null) {
      debugPrint('[BLE Server] Advertising error: $error');
      if (!advertising && await _platformSaysAdvertising() && report == _advertisingReports) {
        _isAdvertising = true;
        debugPrint('[BLE Server] The platform is advertising already - treated as advertising');
      }
    }
  }

  /// Advertising status reports and stops so far, so a late platform answer
  /// cannot overwrite a newer state
  int _advertisingReports = 0;

  /// Whether the platform says it is advertising; a failed query counts as no
  Future<bool> _platformSaysAdvertising() async {
    try {
      return await _queryAdvertising() == true;
    } catch (e) {
      debugPrint('[BLE Server] Could not ask the platform whether it is advertising: $e');
      return false;
    }
  }

  /// Handle a Bluetooth state report from the plugin ([poweredOn] true when on)
  ///
  /// When Bluetooth is not powered on, every client is gone: the subscribers
  /// to B and the payload limits are forgotten. CoreBluetooth reports no
  /// unsubscribe when the Back Office's own radio turns off, so without this a
  /// stale subscriber would let updates be marked synced with no one there.
  @visibleForTesting
  void handleBleStateChange(bool poweredOn) {
    debugPrint('[BLE Server] Bluetooth state: ${poweredOn ? 'powered on' : 'not powered on'}');
    if (poweredOn) return;
    _statusSubscribers.clear();
    _payloadLimits.clear();
    debugPrint('[BLE Server] Bluetooth is off; subscribers to Queue Status and payload limits forgotten');
  }

  /// Handle client connection status changes
  ///
  /// A disconnect forgets that device's payload limit, read snapshot and
  /// subscription to B (all devices' when the id is empty).
  @visibleForTesting
  void handleConnectionStateChange(String deviceId, bool connected) {
    debugPrint('');
    debugPrint('═══════════════════════════════════════════════════════════');
    debugPrint('[BLE Server] 🔔 CONNECTION STATE CHANGE');
    debugPrint('[BLE Server] Device ID: $deviceId');
    debugPrint('[BLE Server] Connected: $connected');
    debugPrint('[BLE Server] Time: ${DateTime.now()}');
    debugPrint('═══════════════════════════════════════════════════════════');
    debugPrint('');

    _isClientConnected = connected;
    if (!connected) {
      // The limit and the read snapshot belong to the client that left; the
      // next one reports its own. Without a usable device id, forget them all.
      if (deviceId.isEmpty) {
        _payloadLimits.clear();
        _fullQueuePages.clear();
        _statusSubscribers.clear();
      } else {
        _payloadLimits.remove(deviceId);
        _fullQueuePages.drop(deviceId);
        _statusSubscribers.remove(deviceId);
      }
    }
    onClientConnectionChanged?.call(connected);

    if (connected) {
      debugPrint('[BLE Server] ✅ Client successfully connected!');
      debugPrint('[BLE Server] Ready to receive requests from Front Desk');
    } else {
      debugPrint('[BLE Server] ❌ Client disconnected');
    }
  }

  /// Handle an MTU report for the connected client
  ///
  /// [mtu] is the ATT MTU on Android and `maximumUpdateValueLength` (already a
  /// payload size) on Apple; see [payloadLimitFromReported].
  @visibleForTesting
  void handleMtuChange(String deviceId, int mtu) {
    final bool reportsAttMtu = defaultTargetPlatform == TargetPlatform.android;
    _payloadLimits[deviceId] = payloadLimitFromReported(mtu, reportsAttMtu: reportsAttMtu);
    debugPrint(
      '[BLE Server] MTU reported for $deviceId: $mtu '
      '(${reportsAttMtu ? 'ATT MTU' : 'maximum update length'}; '
      'limit for this device: ${_payloadLimits[deviceId]} bytes, '
      'status update limit: $maxPayloadBytes bytes)',
    );
  }

  /// Handle a client subscribing to or unsubscribing from a characteristic
  ///
  /// Only Queue Status (B) counts. A subscribe adds the device to the
  /// subscribers and calls [onStatusSubscribed]. An unsubscribe removes it,
  /// and removes its payload limit: it is no longer listening, so its limit no
  /// longer bounds status updates.
  @visibleForTesting
  void handleSubscriptionChange(
    String deviceId,
    String characteristicId,
    bool isSubscribed,
    String? name,
  ) {
    debugPrint(
      '[BLE Server] Subscription change from $deviceId: char=$characteristicId, '
      'subscribed=$isSubscribed',
    );
    if (!sameUuid(characteristicId, queueStatusCharacteristicUuid)) return;
    if (isSubscribed) {
      _statusSubscribers.add(deviceId);
      debugPrint(
        '[BLE Server] $deviceId subscribed to Queue Status '
        '(${_statusSubscribers.length} subscribed)',
      );
      onStatusSubscribed?.call(deviceId);
    } else {
      _statusSubscribers.remove(deviceId);
      _payloadLimits.remove(deviceId);
      debugPrint(
        '[BLE Server] $deviceId unsubscribed from Queue Status; its limit removed '
        '(status update limit now: $maxPayloadBytes bytes, '
        '${_statusSubscribers.length} subscribed)',
      );
    }
  }

  /// Handle read requests from Front Desk
  ///
  /// Used for Full Queue Sync Characteristic (C)
  ///
  /// Note: This callback must be synchronous. For async operations, cache the data beforehand.
  ///
  /// Each read returns the page after the device's last page request, from
  /// [offset] on ([FullQueuePageServer.handleRead]). A page is sized to fit
  /// one read response (see pageBudget), so this normally serves offset 0
  /// only; a client reads a longer value with Read Blob requests at growing
  /// offsets, and ble_peripheral passes our value through as is. A read at
  /// offset 0 snapshots the page for the device; its later reads are served
  /// from that snapshot.
  ///
  /// An offset equal to the length gives an empty value (the end). An offset
  /// beyond the end, or a negative one, also gives an empty value with status
  /// 0: that is what the platform really sends. ble_peripheral 2.4.0 ignores
  /// `status` on a read reply (Apple answers success whenever the value is
  /// non-null, Android sends GATT_SUCCESS), and turns a null result into a
  /// one-byte [0x00] success (lib/src/pigeon/ble_callback_handler.dart,
  /// onReadRequest), so neither an error status nor null would reach the
  /// client as a failure.
  ReadRequestResult? _handleReadRequest(
      String deviceId, String characteristicId, int offset, Uint8List? value) {
    debugPrint('[BLE Server] Read request from $deviceId: char=$characteristicId, offset=$offset');

    // Only handle reads for Full Queue Sync Characteristic (C)
    if (sameUuid(characteristicId, fullQueueSyncCharacteristicUuid)) {
      try {
        final Uint8List part = _fullQueuePages.handleRead(deviceId, offset);

        debugPrint(
          '[BLE Server] Full queue page read after "${_fullQueuePages.cursorOf(deviceId) ?? ''}" '
          '- returning ${part.length} bytes from offset $offset'
          '${offset == 0 ? ' (new snapshot, ${_cachedQueue.length} records in the list)' : ''}',
        );

        if (part.isEmpty && offset != 0) {
          debugPrint('[BLE Server] Read offset $offset is at or past the end; answering with an empty value');
        }
        return ReadRequestResult(value: part, offset: offset, status: 0); // Success
      } catch (e) {
        debugPrint('[BLE Server] Failed to handle read request: $e');
        return ReadRequestResult(
          value: Uint8List(0),
          status: 1, // Error
        );
      }
    }

    // Unknown characteristic
    debugPrint('[BLE Server] Unknown read request for characteristic: $characteristicId');
    return ReadRequestResult(
      value: Uint8List(0),
      status: 1, // Error
    );
  }

  /// Handle write requests from Front Desk
  ///
  /// Used for Request Characteristic (A), buffered for a second to join
  /// fragments, and for page requests on Full Queue Sync (C), handled at once
  /// so the cursor is stored before the read that follows. A page request is
  /// under 50 bytes, one write at the MTUs the app meets (185 and up); at a
  /// smaller MTU it arrives as a long write, whose parts
  /// [FullQueuePageServer.handleWrite] joins by offset. Each part it takes is
  /// answered with success, echoing the part's value and offset; a part it
  /// refuses (a wrong offset, past 512 bytes, or a whole malformed request)
  /// is answered with an error.
  ///
  /// The echo matters on Android: ble_peripheral sends our value and offset
  /// as they are, and a long write's Prepare Write Response must repeat the
  /// part it answers (a client that gets something else cancels the write).
  /// Apple ignores both. Even with the echo, a long write to an Android Back
  /// Office cannot finish: ble_peripheral 2.4.0 has no Execute Write handler
  /// there, so the client's Execute Write Request is never answered. A page
  /// request at an MTU of 23 (failed MTU negotiation) is therefore not
  /// supported on an Android Back Office; a request on A at that MTU needs a
  /// long write too, so that MTU was not workable before paging either.
  WriteRequestResult? _handleWriteRequest(
      String deviceId, String characteristicId, int offset, Uint8List? value) {
    if (value == null) {
      debugPrint('[BLE Server] Write request with null value');
      return WriteRequestResult(status: 1); // Error
    }

    // WORKAROUND: macOS ble_peripheral doesn't trigger connection callback
    // If we're receiving writes, a client must be connected
    if (!_isClientConnected) {
      debugPrint('[BLE Server] 🔔 Client connected (detected via write request)');
      _isClientConnected = true;
      onClientConnectionChanged?.call(true);
    }

    debugPrint('[BLE Server] Write request from $deviceId: char=$characteristicId, offset=$offset, ${value.length} bytes');

    // Log only: a device writing to A or C without a subscription to B gets
    // no live status updates. Once per device.
    if ((sameUuid(characteristicId, requestCharacteristicUuid) ||
            sameUuid(characteristicId, fullQueueSyncCharacteristicUuid)) &&
        !_statusSubscribers.contains(deviceId) &&
        _loggedUnsubscribedWriters.add(deviceId)) {
      debugPrint(
        '[BLE Server] $deviceId is connected (it writes) but not subscribed to Queue Status (B); '
        'status updates stay unsynced until it subscribes. Likely cause: a hot restart of the '
        'Back Office, which forgets subscriptions the native side still holds',
      );
    }

    // Only handle writes for Request Characteristic (A)
    if (sameUuid(characteristicId, requestCharacteristicUuid)) {
      // Append incoming data to the buffer for this device
      final currentBuffer = _writeBuffers[deviceId] ?? [];
      _writeBuffers[deviceId] = currentBuffer..addAll(value);

      debugPrint('[BLE Server] Buffered ${value.length} bytes, total buffer size: ${_writeBuffers[deviceId]!.length} bytes');

      // Cancel the existing timer and start a new one
      // Wait 1 second after last write to ensure all fragments are received
      _writeTimers[deviceId]?.cancel();
      _writeTimers[deviceId] = Timer(const Duration(seconds: 1), () {
        _processWriteBuffer(deviceId);
      });

      return WriteRequestResult(
        status: 0, // Success
      );
    }

    // Page request for Full Queue Sync Characteristic (C)
    if (sameUuid(characteristicId, fullQueueSyncCharacteristicUuid)) {
      if (!_fullQueuePages.handleWrite(deviceId, offset, value)) {
        debugPrint(
          '[BLE Server] Page request part from $deviceId at offset $offset refused (wrong offset, '
          'over $kMaxPageRequestBytes bytes, or a malformed request); request and cursor cleared',
        );
        return WriteRequestResult(status: 1); // Error
      }
      debugPrint(
        '[BLE Server] Page request part from $deviceId at offset $offset taken; '
        'cursor: "${_fullQueuePages.cursorOf(deviceId) ?? ''}"',
      );
      // Success, echoing the part (a Prepare Write Response repeats it on Android).
      return WriteRequestResult(value: value, offset: offset, status: 0);
    }

    // Unknown characteristic
    debugPrint('[BLE Server] Unknown write request for characteristic: $characteristicId');
    return WriteRequestResult(
      status: 1, // Error
    );
  }

  /// Process the write buffer for a device
  void _processWriteBuffer(String deviceId) {
    final bufferedBytes = _writeBuffers.remove(deviceId);
    _writeTimers.remove(deviceId);

    if (bufferedBytes == null) {
      return;
    }

    try {
      final jsonString = utf8.decode(bufferedBytes);
      debugPrint('[BLE Server] Received complete request: $jsonString');

      final json = jsonDecode(jsonString) as Map<String, dynamic>;
      final posterRequest = PosterRequest.fromJsonSynced(json, isSynced: true);

      debugPrint('[BLE Server] Parsed request: ${posterRequest.uniqueId} - ${posterRequest.posterNumber}');

      // Notify callback
      onRequestReceived?.call(posterRequest);
    } catch (e) {
      debugPrint('[BLE Server] Failed to handle write request: $e');
    }
  }

  /// Dispose of resources
  Future<void> dispose() async {
    _statusSubscribers.clear();
    await stopAdvertising();
    await BlePeripheral.clearServices();
    _writeTimers.forEach((_, timer) => timer.cancel());
  }
}
