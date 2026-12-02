import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/poster_request.dart';
import '../models/review_item.dart';
import '../scanner/scan_release_target.dart';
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
/// 3. A badge scan, then a poster scan or a PULL tap, releases it (ScanReleaseController)
/// 4. The shared [release] step marks it fulfilled, saves it to Hive
///    (fulfilled_requests box), and removes it from the active_queue box
/// 5. Provider transmits status update via BLE Queue Status Characteristic (B) using SyncService
///
/// Release lookup and the release itself are separate: [findQueuedMatch] and
/// [findEarlierRelease] find records, [release] and [releaseUnqueued] release them.
/// Problem scans are kept as [ReviewItem]s in the needs_review box.
///
/// The active queue is loaded from the active_queue box when the provider starts,
/// so it survives a Back Office restart.
///
/// Usage:
/// ```dart
/// final backOfficeProvider = Provider.of<BackOfficeProvider>(context);
/// await backOfficeProvider.fulfillRequest(request);
/// ```
class BackOfficeProvider extends ChangeNotifier implements ScanReleaseTarget {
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
  /// timestampSent (oldest first). New requests are added via BLE. A stored
  /// queue entry whose uniqueId is already in fulfilled storage (its release
  /// saved but its queue removal failed) is dropped, and deleted from the box
  /// (best-effort), so it cannot come back after the fulfilled log is cleared.
  void _loadInitialQueue() {
    final List<PosterRequest> stored = _persistenceService.getAllQueuedRequests();
    _activeQueue = <PosterRequest>[];
    for (final PosterRequest r in stored) {
      if (_persistenceService.getFulfilledRequest(r.uniqueId) == null) {
        _activeQueue.add(r);
      } else {
        _persistenceService.removeQueuedRequest(r.uniqueId).catchError((Object e) {
          debugPrint('Could not delete released request ${r.uniqueId} from the queue box: $e');
          return false;
        });
      }
    }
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
      ).copyWith(source: RequestSource.frontDesk); // Local only, not on the wire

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
  /// Called when Back Office user presses "PULL" button. A thin wrapper over
  /// [release], so PULL and the scanner share one release step. [badge] is
  /// optional here; on screen, PULL goes through ScanReleaseController.pullPressed,
  /// which only releases when a badge is waiting.
  ///
  /// Returns true when the fulfilled record was saved.
  Future<bool> fulfillRequest(PosterRequest request, {String? badge}) async {
    final PosterRequest? released = await release(request, badge: badge);
    return released != null;
  }

  /// Normalize a poster number the same way Front Desk does
  static String normalizePosterNumber(String posterNumber) {
    return posterNumber.trim().toUpperCase();
  }

  /// Records among [records] that match a poster scan
  ///
  /// When [orderId] is given, records with that order ID and the same normalized
  /// poster number win (one order can hold several posters); otherwise (or
  /// when none has it) records match on the normalized poster number. In that
  /// fallback, a record that carries a different order ID of its own never
  /// matches: it is another order that happens to share the poster number.
  List<PosterRequest> _matching(
    Iterable<PosterRequest> records,
    String posterNumber, {
    String? orderId,
  }) {
    final String? wantedOrder = orderId?.trim();
    final bool hasWantedOrder = wantedOrder != null && wantedOrder.isNotEmpty;
    if (hasWantedOrder) {
      final String wantedNumber = normalizePosterNumber(posterNumber);
      final List<PosterRequest> byOrder = records
          .where(
            (PosterRequest r) =>
                r.orderId?.trim() == wantedOrder &&
                normalizePosterNumber(r.posterNumber) == wantedNumber,
          )
          .toList();
      if (byOrder.isNotEmpty) {
        return byOrder;
      }
    }
    final String wanted = normalizePosterNumber(posterNumber);
    return records.where((PosterRequest r) {
      if (normalizePosterNumber(r.posterNumber) != wanted) {
        return false;
      }
      final String? ownOrder = r.orderId?.trim();
      final bool hasOwnOrder = ownOrder != null && ownOrder.isNotEmpty;
      return !(hasWantedOrder && hasOwnOrder && ownOrder != wantedOrder);
    }).toList();
  }

  /// Find the queued request a poster scan releases
  ///
  /// Matches on [orderId] and the normalized poster number when an order ID is
  /// given, else on the poster number alone. Among several matches, the oldest
  /// by timestampSent comes first.
  /// Returns null when nothing in the queue matches.
  PosterRequest? findQueuedMatch(String posterNumber, {String? orderId}) {
    final List<PosterRequest> matches = findQueuedMatches(posterNumber, orderId: orderId);
    return matches.isEmpty ? null : matches.first;
  }

  /// Every queued request a poster scan releases, oldest first
  ///
  /// One scan releases all pending requests for the poster (owner, 2026-12-02).
  /// Same matching as [findQueuedMatch]. Empty when nothing in the queue matches.
  @override
  List<PosterRequest> findQueuedMatches(String posterNumber, {String? orderId}) {
    final List<PosterRequest> matches = _matching(_activeQueue, posterNumber, orderId: orderId);
    matches.sort((PosterRequest a, PosterRequest b) => a.timestampSent.compareTo(b.timestampSent));
    return matches;
  }

  /// Find the most recent earlier release of a poster
  ///
  /// Same matching as [findQueuedMatch], over the fulfilled records. Returns the
  /// one with the latest timestampPulled, or null when the poster was never released.
  @override
  PosterRequest? findEarlierRelease(String posterNumber, {String? orderId}) {
    final List<PosterRequest> matches = _matching(
      getFulfilledRequests(),
      posterNumber,
      orderId: orderId,
    );
    if (matches.isEmpty) {
      return null;
    }
    final DateTime epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    matches.sort(
      (PosterRequest a, PosterRequest b) =>
          (b.timestampPulled ?? epoch).compareTo(a.timestampPulled ?? epoch),
    );
    return matches.first;
  }

  /// Release a poster: the one step PULL and the scanner share
  ///
  /// Builds the fulfilled copy of [record] (status fulfilled, timestampPulled
  /// [now] or the current time, isSynced false, releasedToBadge [badge], and
  /// [orderId]/[posterTitle] when given, else the record's own). Saves it to the
  /// fulfilled_requests box first (write-immediately), removes the request from
  /// the active_queue box and the in-memory queue, sends the status update on
  /// Characteristic B when a sync service is set, and notifies listeners. The
  /// status update is the full form (uniqueId, status, timestampPulled,
  /// posterNumber, timestampSent), or a smaller form when the client's reported
  /// limit is too small for it (see BleServerService.statusPayloadBytes). Badge
  /// text, order ID and title are never sent over BLE.
  ///
  /// Returns the saved record, or null if it could not be saved.
  @override
  Future<PosterRequest?> release(
    PosterRequest record, {
    required String? badge,
    String? orderId,
    String? posterTitle,
    DateTime? now,
  }) async {
    try {
      final PosterRequest fulfilledRequest = PosterRequest(
        uniqueId: record.uniqueId,
        posterNumber: record.posterNumber,
        timestampSent: record.timestampSent,
        timestampPulled: now ?? DateTime.now(),
        status: RequestStatus.fulfilled,
        isSynced: false, // Not yet transmitted via BLE
        releasedToBadge: badge,
        orderId: orderId ?? record.orderId,
        posterTitle: posterTitle ?? record.posterTitle,
        source: record.source ?? RequestSource.frontDesk,
      );

      // Save to persistent storage first (write-immediately pattern)
      await _persistenceService.saveFulfilledRequest(fulfilledRequest);

      // The fulfilled record is safe, so drop the request from the stored queue.
      // A failure here must not undo the release: the queue load drops any
      // stored queue entry that is already fulfilled.
      try {
        await _persistenceService.removeQueuedRequest(record.uniqueId);
      } catch (e) {
        debugPrint('Error removing released request ${record.uniqueId} from the queue box: $e');
      }
      _activeQueue.removeWhere((PosterRequest r) => r.uniqueId == record.uniqueId);

      // Transmit status update to Front Desk via BLE (if connected)
      if (_syncService != null) {
        final bool success = await _syncService!.sendStatusUpdate(fulfilledRequest);
        if (!success) {
          debugPrint(
            '[Back Office Provider] BLE transmission failed - status update queued for sync',
          );
          // Status update is already saved with isSynced: false, so it will be synced later
        }
      } else {
        debugPrint('[Back Office Provider] No sync service - offline mode');
      }

      _notifyQueueChanged();
      notifyListeners();
      return fulfilledRequest;
    } catch (e) {
      debugPrint('Error releasing request ${record.uniqueId}: $e');
      return null;
    }
  }

  /// Release a poster that is not in the queue
  ///
  /// Leaving inventory is what counts, so the poster becomes a new record: a
  /// fresh uniqueId, the normalized poster number, timestampSent [scannedAt]
  /// (or now), and source [RequestSource.scan]. It then goes through [release].
  @override
  Future<PosterRequest?> releaseUnqueued(
    String posterNumber, {
    required String badge,
    String? orderId,
    String? posterTitle,
    DateTime? scannedAt,
  }) {
    final DateTime now = DateTime.now();
    final PosterRequest record = PosterRequest(
      uniqueId: const Uuid().v4(),
      posterNumber: normalizePosterNumber(posterNumber),
      timestampSent: scannedAt ?? now,
      status: RequestStatus.pending,
      isSynced: false,
      orderId: orderId,
      posterTitle: posterTitle,
      source: RequestSource.scan,
    );
    return release(record, badge: badge, now: now);
  }

  // ============================================================================
  // NEEDS-REVIEW LIST
  // ============================================================================

  /// Review items, newest scan first
  List<ReviewItem> get reviewItems {
    final List<ReviewItem> items = _persistenceService.getAllReviewItems();
    items.sort((ReviewItem a, ReviewItem b) => b.scannedAt.compareTo(a.scannedAt));
    return items;
  }

  /// Number of review items waiting
  int get reviewCount => _persistenceService.getReviewCount();

  /// Add a review item (saved before listeners are notified)
  ///
  /// Returns true when the item was saved.
  @override
  Future<bool> addReviewItem(ReviewItem item) async {
    try {
      await _persistenceService.saveReviewItem(item);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error adding review item ${item.id}: $e');
      return false;
    }
  }

  /// Remove one review item by id
  ///
  /// Returns true when an item was found and removed.
  Future<bool> removeReviewItem(String id) async {
    try {
      final bool removed = await _persistenceService.deleteReviewItem(id);
      if (removed) {
        notifyListeners();
      }
      return removed;
    } catch (e) {
      debugPrint('Error removing review item $id: $e');
      return false;
    }
  }

  /// Clear every review item
  ///
  /// Returns true when the list was cleared.
  Future<bool> clearReviewItems() async {
    try {
      await _persistenceService.clearAllReviewItems();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error clearing review items: $e');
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

  /// Clear all fulfilled requests and every review item from persistent storage
  ///
  /// Used by the Delivered log's "Clear All". The review list goes too
  /// (decision 6): a review item can point at an earlier release, which would
  /// point at nothing once the fulfilled records are gone. On success
  /// [reviewCount] is 0.
  ///
  /// The review list is cleared first, and the fulfilled records only if that
  /// succeeded, so a failure never leaves review items pointing at records
  /// that are gone. Stops and returns false at the first failure; listeners
  /// are notified either way.
  Future<bool> clearAllFulfilledRequests() async {
    bool ok = false;
    try {
      await _persistenceService.clearAllReviewItems();
      try {
        await _persistenceService.clearAllFulfilledRequests();
        ok = true;
      } catch (e) {
        debugPrint('Error clearing fulfilled requests: $e');
      }
    } catch (e) {
      debugPrint('Error clearing review items; fulfilled requests left as they were: $e');
    }
    _notifyQueueChanged();
    notifyListeners();
    return ok;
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
