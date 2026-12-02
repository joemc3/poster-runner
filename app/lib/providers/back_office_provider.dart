import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/poster_request.dart';
import '../services/persistence_service.dart';
import '../services/sync_service.dart';

/// Back Office Data Provider
///
/// Manages all data and operations for the Back Office role:
/// - Active pending queue (requests to be fulfilled)
/// - Fulfilled log (completed requests)
/// - Request fulfillment and status tracking
///
/// Phase 4 Status: INTEGRATED - Connected to BLE services for data synchronization
///
/// Data Flow:
/// 1. Provider receives requests via BLE Request Characteristic (A) from SyncService
/// 2. Provider saves each request to Hive (active_queue box), then adds it to the
///    in-memory active queue
/// 3. User pulls request via Live Queue screen
/// 4. Provider marks as fulfilled, saves to Hive (fulfilled_requests box), and
///    removes it from the active_queue box
/// 5. Provider transmits status update via BLE Queue Status Characteristic (B) using SyncService
///
/// The active queue is loaded from the active_queue box when the provider starts,
/// so it survives a Back Office restart.
///
/// Usage:
/// ```dart
/// final backOfficeProvider = Provider.of<BackOfficeProvider>(context);
/// await backOfficeProvider.fulfillRequest(request);
/// ```
class BackOfficeProvider extends ChangeNotifier {
  final PersistenceService _persistenceService;

  // Active queue state
  List<PosterRequest> _activeQueue = [];
  bool _isInitialized = false;

  // Callback to notify BleServerService of queue changes
  Function(List<PosterRequest>)? onQueueChanged;

  // BLE sync service (set when role is selected)
  SyncService? _syncService;

  // Listener on the fulfilled_requests box, kept so dispose can remove it
  ValueListenable<Box<PosterRequest>>? _fulfilledListenable;

  BackOfficeProvider(this._persistenceService) {
    _initializeListeners();
    _loadInitialQueue();
  }

  /// Set sync service (called after provider initialization when role is selected)
  void setSyncService(SyncService syncService) {
    _syncService = syncService;
  }

  // Getters
  List<PosterRequest> get activeQueue => _activeQueue;
  int get pendingCount => _activeQueue.length;
  bool get isInitialized => _isInitialized;
  bool get hasRequests => _activeQueue.isNotEmpty;

  /// Get fulfilled requests from Hive
  List<PosterRequest> getFulfilledRequests() {
    return _persistenceService.getAllFulfilledRequests();
  }

  /// Get count of fulfilled requests
  int getFulfilledCount() {
    return _persistenceService.getFulfilledCount();
  }

  /// Get count of unsynced fulfilled requests
  ///
  /// Returns the number of fulfilled requests that haven't been transmitted
  /// to Front Desk via BLE yet. Used for offline queue badge indicator.
  int getUnsyncedFulfilledCount() {
    final unsynced = _persistenceService.getUnsyncedFulfilledRequests();
    return unsynced.length;
  }

  /// Initialize Hive box listeners for real-time updates
  void _initializeListeners() {
    // Listen to fulfilled_requests box changes
    _fulfilledListenable = Hive.box<PosterRequest>('fulfilled_requests').listenable();
    _fulfilledListenable!.addListener(_onFulfilledBoxChanged);
  }

  /// React to changes in the fulfilled_requests box
  void _onFulfilledBoxChanged() {
    _notifyQueueChanged();
    notifyListeners();
  }

  /// Load initial queue data
  ///
  /// Restores the active queue from the active_queue Hive box, sorted by
  /// timestampSent (oldest first). New requests are added via BLE.
  void _loadInitialQueue() {
    _activeQueue = _persistenceService.getAllQueuedRequests();
    _sortQueue();
    _isInitialized = true;
    _notifyQueueChanged();
    notifyListeners();
  }

  /// Handle incoming request from BLE
  ///
  /// Called when Front Desk sends Request Characteristic (A) message.
  /// Saves the request to the active_queue box first (write-immediately), then
  /// adds it to the in-memory active queue in chronological order.
  ///
  /// Note: the BLE write itself is acknowledged earlier, by BleServerService,
  /// before the buffered payload is parsed and reaches this method.
  Future<void> handleIncomingRequest(Map<String, dynamic> bleMessage) async {
    try {
      // Parse BLE message
      final request = PosterRequest.fromJsonSynced(
        bleMessage,
        isSynced: true, // Received via BLE
      );

      // Check for duplicate uniqueId
      final isDuplicate = _activeQueue.any((r) => r.uniqueId == request.uniqueId);
      if (isDuplicate) {
        debugPrint('Warning: Duplicate request received: ${request.uniqueId}');
        return;
      }

      // Persist before showing (write-immediately pattern)
      await _persistenceService.saveQueuedRequest(request);

      // Add to active queue, sorted by timestampSent (chronological, oldest first)
      _activeQueue.add(request);
      _sortQueue();

      _notifyQueueChanged();
      notifyListeners();
    } catch (e) {
      debugPrint('Error handling incoming request: $e');
    }
  }

  /// Fulfill a request (mark as pulled)
  ///
  /// Called when Back Office user presses "PULL" button.
  /// Updates request status, saves to fulfilled_requests box,
  /// removes from active queue, and transmits status update via BLE.
  Future<bool> fulfillRequest(PosterRequest request) async {
    try {
      // Create fulfilled version of the request
      final fulfilledRequest = request.copyWith(
        status: RequestStatus.fulfilled,
        timestampPulled: DateTime.now(),
        isSynced: false, // Not yet transmitted via BLE
      );

      // Save to persistent storage (write-immediately pattern)
      await _persistenceService.saveFulfilledRequest(fulfilledRequest);

      // The fulfilled record is safe, so drop the request from the stored queue
      await _persistenceService.removeQueuedRequest(request.uniqueId);

      // Transmit status update to Front Desk via BLE (if connected)
      if (_syncService != null) {
        final success = await _syncService!.sendStatusUpdate(fulfilledRequest);
        if (!success) {
          debugPrint(
            '[Back Office Provider] BLE transmission failed - status update queued for sync',
          );
          // Status update is already saved with isSynced: false, so it will be synced later
        }
      } else {
        debugPrint('[Back Office Provider] No sync service - offline mode');
      }

      // Remove from active queue
      _activeQueue.removeWhere((r) => r.uniqueId == request.uniqueId);

      _notifyQueueChanged();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error fulfilling request: $e');
      return false;
    }
  }

  /// Provide full queue state for BLE sync
  ///
  /// Called by SyncService when Front Desk reads Full Queue Sync Characteristic (C)
  /// during reconnection handshake (step 3).
  ///
  /// Returns all requests (active and fulfilled) for reconciliation.
  List<PosterRequest> getFullQueueState() {
    // Combine active queue and fulfilled log
    final allRequests = [..._activeQueue, ...getFulfilledRequests()];

    return allRequests;
  }

  /// Note: syncUnsyncedFulfilledRequests is now handled automatically by
  /// SyncService during the three-step reconnection handshake.
  /// No manual intervention needed from this provider.

  /// Clear all fulfilled requests from persistent storage
  ///
  /// Used by Fulfilled Log screen's "Clear All" function
  Future<bool> clearAllFulfilledRequests() async {
    try {
      await _persistenceService.clearAllFulfilledRequests();
      _notifyQueueChanged();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error clearing fulfilled requests: $e');
      return false;
    }
  }

  /// Notify BleServerService of queue changes
  void _notifyQueueChanged() {
    onQueueChanged?.call(getFullQueueState());
  }

  /// Refresh active queue
  ///
  /// Called to manually refresh queue state
  /// Phase 4 TODO: May be triggered by BLE events
  void refreshQueue() {
    notifyListeners();
  }

  /// Add a request to the queue manually (for testing)
  ///
  /// This is a development/testing method. Keeps the active_queue box in step.
  Future<void> addRequestToQueue(PosterRequest request) async {
    await _persistenceService.saveQueuedRequest(request);
    _activeQueue.removeWhere((r) => r.uniqueId == request.uniqueId);
    _activeQueue.add(request);
    _sortQueue();
    _notifyQueueChanged();
    notifyListeners();
  }

  /// Remove a request from the queue manually (for testing)
  ///
  /// This is a development/testing method. Keeps the active_queue box in step.
  Future<void> removeRequestFromQueue(String uniqueId) async {
    await _persistenceService.removeQueuedRequest(uniqueId);
    _activeQueue.removeWhere((r) => r.uniqueId == uniqueId);
    _notifyQueueChanged();
    notifyListeners();
  }

  /// Sort the active queue by timestampSent (chronological, oldest first)
  void _sortQueue() {
    _activeQueue.sort((a, b) => a.timestampSent.compareTo(b.timestampSent));
  }

  @override
  void dispose() {
    _fulfilledListenable?.removeListener(_onFulfilledBoxChanged);
    super.dispose();
  }
}
