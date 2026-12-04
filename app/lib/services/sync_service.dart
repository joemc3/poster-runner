import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import '../models/poster_request.dart';
import '../providers/ble_connection_provider.dart';
import '../providers/front_desk_provider.dart';
import '../providers/back_office_provider.dart';
import 'ble_service.dart';
import 'ble_server_service.dart';
import 'persistence_service.dart';

/// Sync Service
///
/// Orchestrates the three-step reconnection handshake between Front Desk
/// and Back Office devices after connection is established or re-established.
///
/// Three-Step Handshake:
/// 1. Front Desk pushes all unsynced requests (Client → Server)
/// 2. Back Office pushes all unsynced status updates (Server → Client)
/// 3. Front Desk reads full queue state for reconciliation, in pages (Client reads from Server)
///
/// See: docs/specs/Synchronization Protocol and Error Handling.md
class SyncService {
  final BleService? _bleService;
  final BleServerService? _bleServerService;
  final BleConnectionProvider _connectionProvider;
  final PersistenceService _persistenceService;

  // Optional providers (depends on device role)
  final FrontDeskProvider? _frontDeskProvider;
  final BackOfficeProvider? _backOfficeProvider;

  StreamSubscription<DiscoveredDevice>? _scanSubscription;

  // Retry configuration
  static const int maxRetries = 3;
  static const Duration retryDelay = Duration(seconds: 2);

  /// How long a waiting handshake waits for the running one before it runs anyway
  static const Duration defaultHandshakeWaitLimit = Duration(minutes: 10);

  /// How long a waiting handshake waits for the running one (see
  /// [executeReconnectionHandshake]); [defaultHandshakeWaitLimit] unless a
  /// test sets a shorter one.
  final Duration handshakeWaitLimit;

  /// How long one side of the handshake waits for the other side's step
  /// (the Front Desk before Step 3, the Back Office before Step 2)
  static const Duration defaultHandshakeStepWait = Duration(seconds: 2);

  /// [defaultHandshakeStepWait] unless a test sets a shorter one
  final Duration handshakeStepWait;

  /// Least time between the starts of two status updates on B, live or in
  /// Step 2 (one shared gate, see [_waitForSendSlot])
  ///
  /// ble_peripheral 2.4.0 has no flow control: Android posts each
  /// notification without waiting for the last one to be sent, and Apple
  /// ignores the false `updateValue` returns when its queue is full, so a
  /// burst can lose updates silently. 150 ms covers an indication and its
  /// confirmation (two connection intervals) even at a slow 50 ms interval,
  /// with room to spare, and still sends 100 waiting updates in 15 s.
  static const Duration defaultStatusUpdatePacing = Duration(milliseconds: 150);

  /// [defaultStatusUpdatePacing] unless a test sets a shorter one
  final Duration statusUpdatePacing;

  /// Pause between tries of one status update; [retryDelay] unless a test
  /// sets a shorter one
  final Duration statusRetryDelay;

  /// Handshakes a subscription to B may start: the first and its retries
  /// (see [handshakeForSubscriber])
  static const int subscriberHandshakeTries = 3;

  /// Pause before a failed subscriber handshake is tried again
  static const Duration defaultSubscriberHandshakeRetryDelay = Duration(seconds: 5);

  /// [defaultSubscriberHandshakeRetryDelay] unless a test sets a shorter one
  final Duration subscriberHandshakeRetryDelay;

  // The status updates being sent now, live or in Step 2, by uniqueId: each
  // one's send and mark, with whether it was sent. The other path does not
  // send the same record a second time; Step 2 waits for a live one.
  final Map<String, Future<bool>> _statusSendsInFlight = <String, Future<bool>>{};

  // When the next status update on B may start: [statusUpdatePacing] after
  // the previous one started, live or in Step 2 (see [_waitForSendSlot])
  Future<void> _nextSendSlot = Future<void>.value();

  // The subscriber handshake loop running now, if any (one at a time)
  Future<bool>? _subscriberHandshake;

  SyncService({
    BleService? bleService,
    BleServerService? bleServerService,
    required BleConnectionProvider connectionProvider,
    required PersistenceService persistenceService,
    FrontDeskProvider? frontDeskProvider,
    BackOfficeProvider? backOfficeProvider,
    this.handshakeWaitLimit = defaultHandshakeWaitLimit,
    this.handshakeStepWait = defaultHandshakeStepWait,
    this.statusUpdatePacing = defaultStatusUpdatePacing,
    this.statusRetryDelay = retryDelay,
    this.subscriberHandshakeRetryDelay = defaultSubscriberHandshakeRetryDelay,
  })  : _bleService = bleService,
        _bleServerService = bleServerService,
        _connectionProvider = connectionProvider,
        _persistenceService = persistenceService,
        _frontDeskProvider = frontDeskProvider,
        _backOfficeProvider = backOfficeProvider {
    // Validate role-specific providers
    if (bleService != null && frontDeskProvider == null) {
      throw ArgumentError('Front Desk role requires FrontDeskProvider');
    }
    if (bleServerService != null && backOfficeProvider == null) {
      throw ArgumentError('Back Office role requires BackOfficeProvider');
    }
  }

  /// Start scanning for Back Office devices and connect when found
  void startScan() {
    if (_bleService == null) return; // Only Front Desk scans

    debugPrint('[Sync Service] Starting BLE scan...');
    debugPrint('[Sync Service] Looking for device with service UUID: 0000A000-...');
    _scanSubscription?.cancel();
    _scanSubscription = _bleService.startScanning().listen(
      (device) {
        debugPrint('[Sync Service] Checking device: "${device.name}" (ID: ${device.id})');

        // Match by service UUID instead of name (macOS ignores localName parameter)
        final hasOurService = device.serviceUuids.any((uuid) =>
            uuid.toString().toLowerCase() == '0000a000-0000-1000-8000-00805f9b34fb');

        if (hasOurService) {
          debugPrint('');
          debugPrint('═══════════════════════════════════════════════════════════');
          debugPrint('[Sync Service] ✅ FOUND MATCH! Device: "${device.name}"');
          debugPrint('[Sync Service] Matched by service UUID (macOS compatibility)');
          debugPrint('[Sync Service] Device ID: ${device.id}');
          debugPrint('[Sync Service] Stopping scan and connecting...');
          debugPrint('═══════════════════════════════════════════════════════════');
          debugPrint('');

          _scanSubscription?.cancel();
          connectToDevice(device.id);
        } else {
          debugPrint('[Sync Service] ❌ Not a match - missing Poster Runner service UUID');
        }
      },
      onError: (error) {
        debugPrint('[Sync Service] ❌ Scan error: $error');
      },
    );
  }

  /// Connect to a specific device
  Future<void> connectToDevice(String deviceId) async {
    if (_bleService == null) return;

    debugPrint('');
    debugPrint('🔗 [Sync Service] ==========================================');
    debugPrint('🔗 [Sync Service] ATTEMPTING CONNECTION');
    debugPrint('🔗 [Sync Service] Device ID: $deviceId');
    debugPrint('🔗 [Sync Service] Time: ${DateTime.now()}');
    debugPrint('🔗 [Sync Service] ==========================================');
    debugPrint('');

    try {
      await _bleService.connect(deviceId);
      debugPrint('🔗 [Sync Service] ✅ Connection initiated successfully');
    } catch (e) {
      debugPrint('🔗 [Sync Service] ❌ Connection failed: $e');
      rethrow;
    }
  }

  // Whether a handshake is running, and which (the number of the last one started).
  bool _handshakeRunning = false;
  int _handshakeNumber = 0;

  // The one handshake waiting for the running one (its result), and the timer
  // that starts it anyway at the wait limit.
  Completer<bool>? _waitingHandshake;
  Timer? _waitLimitTimer;

  /// Execute the complete three-step reconnection handshake
  ///
  /// This method should be called after BLE connection is established.
  ///
  /// One handshake runs at a time: the Back Office keeps one page cursor per
  /// device, so two Step 3 reads at once would move each other's cursor and
  /// could skip records. A call made while one runs waits for it to finish,
  /// then runs its own (its connect may need its own run). At most one
  /// handshake waits: a further call made while one is waiting joins it and
  /// gets its result, since one run after the running one covers them all.
  /// A waiting handshake waits at most [handshakeWaitLimit] (10 minutes) for
  /// the running one, then runs anyway, so one handshake that never finishes
  /// cannot block every later one.
  ///
  /// Returns true if sync completed successfully, false otherwise.
  Future<bool> executeReconnectionHandshake() {
    if (!_handshakeRunning) return _startHandshake();

    final Completer<bool>? waiting = _waitingHandshake;
    if (waiting != null) {
      debugPrint('[Sync Service] A handshake is running and one is waiting; this call joins the waiting one');
      return waiting.future;
    }

    debugPrint('[Sync Service] A handshake is running; this one waits for it to finish');
    final Completer<bool> next = Completer<bool>();
    _waitingHandshake = next;
    _waitLimitTimer = Timer(handshakeWaitLimit, () {
      debugPrint(
        '[Sync Service] The running handshake has not finished after '
        '${handshakeWaitLimit.inSeconds} s; the waiting one runs anyway',
      );
      _startWaitingHandshake();
    });
    return next.future;
  }

  /// The Back Office handshake a subscription to Queue Status (B) starts
  ///
  /// Runs [executeReconnectionHandshake] (one at a time, as always). A failed
  /// handshake is tried again after [subscriberHandshakeRetryDelay] while a
  /// Front Desk is still subscribed, up to [subscriberHandshakeTries]
  /// handshakes in all; it stops as soon as no one is subscribed (the next
  /// subscription starts again). Returns whether a handshake succeeded.
  ///
  /// One loop runs at a time: a subscription that comes while one runs gets
  /// the running loop's result instead of starting a second (the loop checks
  /// for a subscriber before each try).
  Future<bool> handshakeForSubscriber() {
    final Future<bool>? running = _subscriberHandshake;
    if (running != null) {
      debugPrint('[Sync Service] A subscriber handshake is running; this subscription joins it');
      return running;
    }
    final Future<bool> started = _runSubscriberHandshakes();
    _subscriberHandshake = started;
    // _runSubscriberHandshakes never completes with an error, so the future
    // whenComplete returns, which nothing awaits, cannot carry one either.
    started.whenComplete(() => _subscriberHandshake = null);
    return started;
  }

  // Completes with false instead of an error: its callers (the subscription
  // callback, and the whenComplete above) do not await it.
  Future<bool> _runSubscriberHandshakes() async {
    try {
      return await _tryHandshakesWhileSubscribed();
    } catch (e) {
      debugPrint('[Sync Service] Subscriber handshake failed with an error: $e');
      return false;
    }
  }

  Future<bool> _tryHandshakesWhileSubscribed() async {
    final BleServerService? server = _bleServerService;
    bool noSubscriber() {
      if (server == null || server.hasStatusSubscriber) return false;
      debugPrint('[Sync Service] No Front Desk subscribed; subscriber handshake stopped');
      return true;
    }

    for (int attempt = 1;; attempt++) {
      if (noSubscriber()) return false;
      if (await executeReconnectionHandshake()) return true;
      if (noSubscriber()) return false;
      if (attempt >= subscriberHandshakeTries) {
        debugPrint('[Sync Service] Subscriber handshake failed $attempt times; waiting for the next subscription');
        return false;
      }
      debugPrint(
        '[Sync Service] Subscriber handshake failed (try $attempt/$subscriberHandshakeTries); '
        'trying again in ${subscriberHandshakeRetryDelay.inMilliseconds} ms',
      );
      await Future.delayed(subscriberHandshakeRetryDelay);
    }
  }

  // Start a handshake now; when it ends, start the waiting one, if any.
  Future<bool> _startHandshake() {
    _handshakeRunning = true;
    final int number = ++_handshakeNumber;
    return _runHandshake().whenComplete(() {
      // Overtaken at the wait limit: the later handshake is the running one now.
      if (number != _handshakeNumber) return;
      if (_waitingHandshake != null) {
        _startWaitingHandshake();
      } else {
        _handshakeRunning = false;
      }
    });
  }

  void _startWaitingHandshake() {
    _waitLimitTimer?.cancel();
    _waitLimitTimer = null;
    final Completer<bool> next = _waitingHandshake!;
    _waitingHandshake = null;
    next.complete(_startHandshake());
  }

  Future<bool> _runHandshake() async {
    debugPrint('[Sync Service] Starting three-step reconnection handshake');

    try {
      if (_bleService != null) {
        return await _executeFrontDeskHandshake();
      } else {
        return await _executeBackOfficeHandshake();
      }
    } catch (e) {
      debugPrint('[Sync Service] Handshake failed: $e');
      _connectionProvider.setError('Sync failed: $e');
      return false;
    }
  }

  /// Execute Front Desk side of handshake
  Future<bool> _executeFrontDeskHandshake() async {
    debugPrint('[Sync Service] Executing Front Desk handshake');

    // Step 1: Push all unsynced requests to Back Office
    final step1Success = await _pushUnsyncedRequests();
    if (!step1Success) {
      debugPrint('[Sync Service] Step 1 failed: Push unsynced requests');
      return false;
    }

    // Step 2: Wait for Back Office to push unsynced status updates
    // (This happens passively via Queue Status Characteristic subscription)
    debugPrint('[Sync Service] Step 2: Waiting for status updates from Back Office');
    // Give Back Office time to send status updates
    await Future.delayed(handshakeStepWait);

    // Step 3: Read full queue state for reconciliation
    final step3Success = await _readFullQueueSync();
    if (!step3Success) {
      debugPrint('[Sync Service] Step 3 failed: Read full queue sync');
      return false;
    }

    debugPrint('[Sync Service] Front Desk handshake completed successfully');
    _connectionProvider.updateLastSyncTime();
    return true;
  }

  /// Execute Back Office side of handshake
  Future<bool> _executeBackOfficeHandshake() async {
    debugPrint('[Sync Service] Executing Back Office handshake');

    // Step 1: Wait for Front Desk to push unsynced requests
    // (This happens passively via Request Characteristic writes)
    debugPrint('[Sync Service] Step 1: Waiting for requests from Front Desk');
    // Give Front Desk time to send requests
    await Future.delayed(handshakeStepWait);

    // Step 2: Push all unsynced status updates to Front Desk
    final step2Success = await _pushUnsyncedStatusUpdates();
    if (!step2Success) {
      debugPrint('[Sync Service] Step 2 failed: Push unsynced status updates');
      return false;
    }

    // Step 3: Prepare to serve full queue sync when Front Desk reads
    // (This happens passively via Full Queue Sync Characteristic read)
    debugPrint('[Sync Service] Step 3: Ready to serve full queue sync');

    debugPrint('[Sync Service] Back Office handshake completed successfully');
    _connectionProvider.updateLastSyncTime();
    return true;
  }

  // ============================================================================
  // STEP 1: FRONT DESK PUSHES UNSYNCED REQUESTS
  // ============================================================================

  /// Push all unsynced requests from Front Desk to Back Office
  ///
  /// Scans local storage for requests with isSynced: false and status: SENT
  Future<bool> _pushUnsyncedRequests() async {
    if (_frontDeskProvider == null) {
      debugPrint('[Sync Service] No Front Desk provider available');
      return false;
    }

    debugPrint('[Sync Service] Step 1: Pushing unsynced requests');

    // Get all unsynced requests from persistence
    final unsyncedRequests = _persistenceService.getUnsyncedSubmittedRequests();

    if (unsyncedRequests.isEmpty) {
      debugPrint('[Sync Service] No unsynced requests to push');
      return true;
    }

    debugPrint('[Sync Service] Found ${unsyncedRequests.length} unsynced requests');

    // Push each request with retry logic
    for (final request in unsyncedRequests) {
      final success = await _writeRequestWithRetry(request);
      if (!success) {
        debugPrint('[Sync Service] Failed to push request: ${request.uniqueId}');
        return false;
      }

      // Mark as synced in local storage
      final syncedRequest = request.copyWith(isSynced: true);
      await _persistenceService.saveSubmittedRequest(syncedRequest);
      debugPrint('[Sync Service] Request synced: ${request.uniqueId}');
    }

    debugPrint('[Sync Service] All unsynced requests pushed successfully');
    return true;
  }

  /// Write request to Back Office with retry logic
  Future<bool> _writeRequestWithRetry(PosterRequest request) async {
    if (_bleService == null) return false;

    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        if (attempt == 1) {
          await Future.delayed(const Duration(seconds: 2));
        }
        debugPrint('[Sync Service] Writing request ${request.uniqueId} (attempt $attempt/$maxRetries)');
        await _bleService.writeRequest(request);
        return true;
      } catch (e) {
        debugPrint('[Sync Service] Write failed (attempt $attempt/$maxRetries): $e');

        if (attempt < maxRetries) {
          await Future.delayed(retryDelay);
        }
      }
    }

    debugPrint('[Sync Service] All retry attempts exhausted for request ${request.uniqueId}');
    return false;
  }

  // ============================================================================
  // STEP 2: BACK OFFICE PUSHES UNSYNCED STATUS UPDATES
  // ============================================================================

  /// Push all unsynced status updates from Back Office to Front Desk
  ///
  /// Scans local storage for fulfilled requests with isSynced: false. A record
  /// is marked synced once its update was handed to the platform for a
  /// subscribed client; delivery over B is not confirmed (the plugin has no
  /// flow control), so the sends are paced [statusUpdatePacing] apart, and
  /// the Front Desk's Step 3 read is what guarantees it ends with every
  /// release. With no client subscribed, Step 2 fails and marks nothing (the
  /// next subscription to B starts the handshake again).
  ///
  /// Each record is checked again just before its send: one cleared (Clear
  /// All) or already synced is skipped. For one being sent live right now,
  /// Step 2 waits for that send and then checks again, so a live send that
  /// failed is sent here.
  Future<bool> _pushUnsyncedStatusUpdates() async {
    if (_backOfficeProvider == null) {
      debugPrint('[Sync Service] No Back Office provider available');
      return false;
    }

    if (_bleServerService != null && !_bleServerService.hasStatusSubscriber) {
      debugPrint('[Sync Service] Step 2: no Front Desk subscribed to Queue Status; nothing pushed');
      return false;
    }

    debugPrint('[Sync Service] Step 2: Pushing unsynced status updates');

    // Get all fulfilled requests from persistence
    final allFulfilled = _persistenceService.getAllFulfilledRequests();

    // Filter for unsynced
    final unsyncedUpdates = allFulfilled.where((r) => !r.isSynced).toList();

    if (unsyncedUpdates.isEmpty) {
      debugPrint('[Sync Service] No unsynced status updates to push');
      return true;
    }

    debugPrint('[Sync Service] Found ${unsyncedUpdates.length} unsynced status updates');

    // Push each update with retry logic (paced in _sendInFlight)
    for (final PosterRequest listed in unsyncedUpdates) {
      Future<bool>? live = _statusSendsInFlight[listed.uniqueId];
      while (live != null) {
        debugPrint('[Sync Service] Status update ${listed.uniqueId} is being sent live; waiting for it');
        await live;
        live = _statusSendsInFlight[listed.uniqueId];
      }
      final PosterRequest? request = _persistenceService.getFulfilledRequest(listed.uniqueId);
      if (request == null || request.isSynced) {
        debugPrint('[Sync Service] Status update ${listed.uniqueId} cleared or synced meanwhile; skipped');
        continue;
      }

      final bool success = await _sendInFlight(request);
      if (!success) {
        debugPrint('[Sync Service] Failed to push status update: ${request.uniqueId}');
        return false;
      }
    }

    debugPrint('[Sync Service] All unsynced status updates pushed successfully');
    return true;
  }

  /// Send [request] on B when its pacing slot comes, and mark it synced if
  /// sent, with the whole counted as in flight meanwhile
  ///
  /// Returns whether it was sent.
  Future<bool> _sendInFlight(PosterRequest request) {
    final String uniqueId = request.uniqueId;
    final Future<bool> sending = () async {
      await _waitForSendSlot();
      final bool sent = await _sendStatusUpdateWithRetry(request);
      if (sent) await _markStatusSynced(uniqueId);
      return sent;
    }();
    _statusSendsInFlight[uniqueId] = sending;
    return sending.whenComplete(() {
      if (identical(_statusSendsInFlight[uniqueId], sending)) {
        _statusSendsInFlight.remove(uniqueId);
      }
    });
  }

  /// Wait until [statusUpdatePacing] has passed since the previous status
  /// update on B started, live or in Step 2 (no wait when none is recent)
  Future<void> _waitForSendSlot() {
    final Future<void> slot = _nextSendSlot;
    _nextSendSlot = slot.then((_) => Future<void>.delayed(statusUpdatePacing));
    return slot;
  }

  /// Mark a sent status update synced, if its record is still there
  ///
  /// The record is read again and that copy saved with isSynced: true, so a
  /// record cleared while its update was being sent (Clear All) stays gone.
  Future<void> _markStatusSynced(String uniqueId) async {
    final PosterRequest? current = _persistenceService.getFulfilledRequest(uniqueId);
    if (current == null) {
      debugPrint('[Sync Service] Status update $uniqueId sent, but its record was cleared meanwhile; not saved');
      return;
    }
    await _persistenceService.saveFulfilledRequest(current.copyWith(isSynced: true));
    debugPrint('[Sync Service] Status update synced: $uniqueId');
  }

  /// Send status update to Front Desk with retry logic
  ///
  /// With no client subscribed to Queue Status (B) it fails at once, without
  /// retries: nothing could receive the update.
  Future<bool> _sendStatusUpdateWithRetry(PosterRequest request) async {
    if (_bleService == null && _bleServerService != null && !_bleServerService.hasStatusSubscriber) {
      debugPrint('[Sync Service] No Front Desk subscribed - status update ${request.uniqueId} not sent');
      return false;
    }
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        debugPrint('[Sync Service] Sending status update ${request.uniqueId} (attempt $attempt/$maxRetries)');
        if (_bleService != null) {
          await _bleService.sendStatusUpdate(request);
        } else if (_bleServerService != null) {
          await _bleServerService.sendStatusUpdate(request);
        } else {
          return false; // No service available
        }
        return true;
      } on NoStatusSubscriberException catch (e) {
        // The subscriber left: a retry cannot reach anyone either.
        debugPrint('[Sync Service] Send failed, no retry: $e');
        return false;
      } catch (e) {
        debugPrint('[Sync Service] Send failed (attempt $attempt/$maxRetries): $e');

        if (attempt < maxRetries) {
          await Future.delayed(statusRetryDelay);
        }
      }
    }

    debugPrint('[Sync Service] All retry attempts exhausted for status update ${request.uniqueId}');
    return false;
  }

  // ============================================================================
  // STEP 3: FRONT DESK READS FULL QUEUE SYNC
  // ============================================================================

  /// Read full queue state from Back Office and reconcile
  ///
  /// The read is paged (BleService.readFullQueueSync); it returns only when
  /// every page has arrived and throws otherwise, so a drop part-way saves
  /// nothing and Step 3 fails. Saves the fulfilled records by uniqueId.
  Future<bool> _readFullQueueSync() async {
    if (_frontDeskProvider == null || _bleService == null) {
      debugPrint('[Sync Service] No Front Desk provider or BLE service available');
      return false;
    }

    debugPrint('[Sync Service] Step 3: Reading full queue sync');

    try {
      final allRequests = await _bleService.readFullQueueSync();
      debugPrint('[Sync Service] Received ${allRequests.length} requests from Back Office');

      await reconcileDeliveredAudit(_persistenceService, allRequests);
      return true;
    } catch (e) {
      debugPrint('[Sync Service] Failed to read full queue sync: $e');
      return false;
    }
  }

  /// Save every fulfilled request from a Characteristic C read to the delivered audit
  ///
  /// The reconciliation step of [_readFullQueueSync], kept apart so it can be
  /// tested without BLE. Each record is saved by uniqueId, the same key the live
  /// status update path uses, so a release that arrives both ways is one record.
  /// Returns the number of fulfilled requests saved.
  @visibleForTesting
  static Future<int> reconcileDeliveredAudit(
    PersistenceService persistenceService,
    List<PosterRequest> allRequests,
  ) async {
    // Filter for fulfilled requests (these go in Delivered Audit)
    final fulfilledRequests =
        allRequests.where((r) => r.status == RequestStatus.fulfilled).toList();

    debugPrint('[Sync Service] Processing ${fulfilledRequests.length} fulfilled requests');

    // Clear existing delivered audit and replace with authoritative data
    // This ensures complete reconciliation
    for (final request in fulfilledRequests) {
      await persistenceService.saveToDeliveredAudit(request);
    }

    debugPrint('[Sync Service] Delivered audit reconciled with ${fulfilledRequests.length} requests');
    return fulfilledRequests.length;
  }

  // ============================================================================
  // REAL-TIME SYNC (DURING NORMAL OPERATION)
  // ============================================================================

  /// Handle incoming request from Front Desk (Back Office only)
  ///
  /// Called when Back Office receives a new request via Request Characteristic (A)
  Future<void> handleIncomingRequest(PosterRequest request) async {
    if (_backOfficeProvider == null) {
      debugPrint('[Sync Service] No Back Office provider available');
      return;
    }

    debugPrint('[Sync Service] Handling incoming request: ${request.uniqueId}');

    // Check for duplicate uniqueId (per error handling spec)
    final existing = _persistenceService.getFulfilledRequest(request.uniqueId);
    if (existing != null) {
      debugPrint('[Sync Service] Duplicate request ignored: ${request.uniqueId}');
      return;
    }

    // Convert to BLE message format and add to Back Office queue via provider
    final bleMessage = request.toRequestCharacteristicJson();
    await _backOfficeProvider.handleIncomingRequest(bleMessage);
    debugPrint('[Sync Service] Request added to queue: ${request.uniqueId}');
  }

  /// Handle incoming status update from Back Office (Front Desk only)
  ///
  /// Called when Front Desk receives status update via Queue Status Characteristic (B)
  Future<void> handleIncomingStatusUpdate(Map<String, dynamic> payload) async {
    if (_frontDeskProvider == null) {
      debugPrint('[Sync Service] No Front Desk provider available');
      return;
    }

    debugPrint('[Sync Service] Handling incoming status update: $payload');

    try {
      // Update Front Desk provider with the payload directly
      await _frontDeskProvider.handleStatusUpdate(payload);
      debugPrint('[Sync Service] Status updated: ${payload['uniqueId']}');
    } catch (e) {
      debugPrint('[Sync Service] Failed to handle status update: $e');
    }
  }

  /// Send new request from Front Desk to Back Office (Front Desk only)
  ///
  /// Called when user submits a new request via Front Desk UI
  Future<bool> sendNewRequest(PosterRequest request) async {
    if (_frontDeskProvider == null || _bleService == null) {
      debugPrint('[Sync Service] No Front Desk provider or BLE service available');
      return false;
    }

    if (!_bleService.isConnected) {
      debugPrint('[Sync Service] Not connected - request will be queued');
      // Request is already saved with isSynced: false by FrontDeskProvider
      return true; // Return true because we successfully queued it
    }

    debugPrint('[Sync Service] Sending new request: ${request.uniqueId}');

    // Try to send with retry logic
    final success = await _writeRequestWithRetry(request);

    if (success) {
      // Mark as synced
      final syncedRequest = request.copyWith(isSynced: true);
      await _persistenceService.saveSubmittedRequest(syncedRequest);
      debugPrint('[Sync Service] Request sent and marked as synced');
    } else {
      debugPrint('[Sync Service] Request send failed - marked as unsynced for later');
      // Already saved with isSynced: false
    }

    return success;
  }

  /// Send status update from Back Office to Front Desk (Back Office only)
  ///
  /// Called when Back Office marks a request as fulfilled
  Future<bool> sendStatusUpdate(PosterRequest request) async {
    if (_backOfficeProvider == null) {
      debugPrint('[Sync Service] No Back Office provider available');
      return false;
    }

    // Check connection based on service type
    bool isConnected = false;
    if (_bleServerService != null) {
      // For Back Office, a client must be subscribed to Queue Status (B): a
      // connected client that is not subscribed would not get the update
      // (and on Apple the connected flag is never cleared)
      isConnected = _bleServerService.hasStatusSubscriber;
    } else if (_bleService != null) {
      // For Front Desk, check if connected to server
      isConnected = _bleService.isConnected;
    }

    if (!isConnected) {
      debugPrint('[Sync Service] No Front Desk subscribed - status update will be queued');
      // Update is already saved with isSynced: false by BackOfficeProvider;
      // Step 2 of the handshake the next subscription starts sends it
      return true; // Return true because we successfully queued it
    }

    if (_statusSendsInFlight.containsKey(request.uniqueId)) {
      // Step 2 is sending this record now and marks it when done
      debugPrint('[Sync Service] Status update ${request.uniqueId} is being sent in Step 2; not sent twice');
      return true;
    }

    debugPrint('[Sync Service] Sending status update: ${request.uniqueId}');

    // Try to send with retry logic; marked synced when sent: handed to the
    // platform for a subscribed Front Desk (delivery is not confirmed; the
    // Front Desk's Step 3 read covers a loss)
    final success = await _sendInFlight(request);

    if (success) {
      debugPrint('[Sync Service] Status update sent and marked as synced');
    } else {
      debugPrint('[Sync Service] Status update send failed - marked as unsynced for later');
      // Already saved with isSynced: false
    }

    return success;
  }
}
