The Poster Runner application will use **Hive** for local data storage on both the Front Desk and Back Office devices.

### 1. Persistence Goal

The primary goal of local persistence is to ensure **data integrity**. Every `PosterRequest` object created or updated must be stored locally before its status is confirmed to guarantee that no request is lost due to temporary BLE disconnection, app closure, or device restart.

### 2. Hive Data Structure

We will use a single **Hive Box** (similar to a table in a relational database) to store all `PosterRequest` objects.

|**Hive Element**|**Specification**|**Rationale**|
|---|---|---|
|**Box Name**|`poster_requests_box`|A single container for all requests for the current operational session.|
|**Key**|`uniqueId` (`String`)|The unique identifier of the `PosterRequest` is the key, allowing for fast retrieval and updating of any request's status.|
|**Value**|`PosterRequest` object|The entire serialized object, including all timestamps and the current `status`.|

### 3. Front Desk Persistence Logic

The Front Desk device needs to maintain its sent list and track which fulfillment acknowledgments have been received.

|**Action**|**Persistence Step**|
|---|---|
|**New Request Creation**|Immediately write the new `PosterRequest` object (with `status: SENT` and `isSynced: false`) to the local Hive box.|
|**BLE Write Failure**|If the BLE write to the Back Office fails, the request remains in the box with `isSynced: false`. The app will attempt to re-sync this request once the connection is restored.|
|**Status Update Received**|When the Back Office sends the `PULLED` status update via BLE, update the local `PosterRequest` object in the box by changing the `status` to `PULLED`, setting `timestampPulled`, and setting `isSynced: true`.|
|**Status Update for a Request Never Sent**|A fulfilled status update for a `uniqueId` this Front Desk never sent (a poster released by scan on the Back Office) that carries a `posterNumber` is written to `delivered_audit` as a new record (`uniqueId`, `posterNumber`, `timestampSent`, `status`, `timestampPulled`, `isSynced: true`), keyed by `uniqueId`, before the screen is notified. Without a poster number, or with a status other than fulfilled, nothing is written. The Characteristic C read on reconnect writes by the same key, so a release that arrives both ways is one record.|
|**Display Audit Log**|The **Delivered Audit** screen reads all objects from the box where `status` is `PULLED`.|

### 4. Back Office Persistence Logic

The Back Office device is the **GATT Server** and the primary source of truth, requiring persistence for the entire queue.

|**Action**|**Persistence Step**|
|---|---|
|**Receive New Request**|Write the new `PosterRequest` object (`status: SENT`, `isSynced: true`) to the `active_queue` box before it is added to the in-memory queue or shown. See section 5 for why this follows, rather than precedes, the BLE acknowledgment.|
|**User Clicks "PULL" (or a poster is released by scan)**|Both go through one release step (`BackOfficeProvider.release`). Write the fulfilled `PosterRequest` (`status` fulfilled, `timestampPulled` set, `isSynced: false`, plus the local fields `releasedToBadge`, `orderId`, `posterTitle`, `source`) to the `fulfilled_requests` box first, then remove it from the `active_queue` box. `isSynced: false` flags the status change for transmission back to the Front Desk. A poster not in the queue is written as a new record (`source: scan`) the same way.|
|**Problem scan**|Write a `ReviewItem` to the `needs_review` box (section 6).|
|**BLE Indication Failure**|If the BLE **Indication** to the Front Desk fails, the object remains with `isSynced: false`. The Back Office device must re-attempt to send this status update when the connection is restored.|
|**Full Queue Sync**|The **Full Queue Sync Characteristic (C)** reads directly from the Hive box, serializing all stored requests for transmission to the Front Desk.|

### 5. Back Office Active Queue Box (`active_queue`)

The Back Office keeps its queue of received, not yet fulfilled requests in its own Hive box, so the queue survives an app restart. Without it, a restarted Back Office starts with an empty queue while the Front Desk, whose requests are already `isSynced: true`, does not send them again.

|**Hive Element**|**Specification**|
|---|---|
|**Box Name**|`active_queue`|
|**Key**|`uniqueId` (`String`)|
|**Value**|`PosterRequest` object, stored as received (`status: SENT`, `isSynced: true`; Characteristic A carries no status)|

|**Event**|**Box Operation**|
|---|---|
|**Request received** (`BackOfficeProvider.handleIncomingRequest`)|After the duplicate check (a `uniqueId` already in the queue is dropped), the request is written to the box, then added to the in-memory queue and shown.|
|**Request released** (`BackOfficeProvider.release`, used by `fulfillRequest`)|Once the fulfilled record is saved to `fulfilled_requests`, the request is removed from the box.|
|**App start** (`BackOfficeProvider` constructor)|The in-memory queue is loaded from the box and sorted by `timestampSent`, oldest first.|

**Acknowledgment order.** The BLE write on Request Characteristic (A) is acknowledged by `BleServerService` as soon as the bytes arrive. The server buffers incoming writes for one second to reassemble fragmented payloads, and only then parses the request and hands it to the provider. Persistence therefore happens after the acknowledgment, not before it; the guarantee is that a request is stored before it is added to the queue or shown to staff. Closing this gap would need a protocol change.

The other Back Office boxes are `fulfilled_requests`, which holds fulfilled records keyed by `uniqueId`, and `needs_review` (section 6). Front Desk uses `submitted_requests` and `delivered_audit`. The single `poster_requests_box` described in section 2 was the original design; the app stores each list in its own box.

### 6. Back Office Needs-Review Box (`needs_review`)

Problem scans (a poster with no badge waiting, a badge that timed out, a poster already released) are kept for staff to review by hand. `fulfilled_requests` only accepts fulfilled records, so review items have their own box and model (`ReviewItem`, see the Data Structure Specification). Local only; never transmitted over BLE.

|**Hive Element**|**Specification**|
|---|---|
|**Box Name**|`needs_review`|
|**Key**|`ReviewItem.id` (`String`)|
|**Value**|`ReviewItem` object|

`BackOfficeProvider` exposes the items newest first (`reviewItems`), their count (`reviewCount`), and `addReviewItem`, `removeReviewItem` and `clearReviewItems`. Each change is written to the box before listeners are notified.

### 7. Hive Type IDs

|**Type ID**|**Type**|
|---|---|
|0|`PosterRequest` (fields 0 to 9; 6 to 9 are the nullable local fields `releasedToBadge`, `orderId`, `posterTitle`, `source`)|
|1|`RequestStatus`|
|2|`ReviewItem`|
|3|`ReviewKind`|
|4|`RequestSource`|

All five adapters are registered in `PersistenceService.initialize`. Adapters are generated with `dart run build_runner build`.

---

This framework ensures that data is saved locally the moment an action occurs, guaranteeing resilience against connectivity issues and device power cycles.
