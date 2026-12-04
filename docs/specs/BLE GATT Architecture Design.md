(Generic ATTribute Profile)
### 1. Device Roles

|**Role**|**GATT Role**|**Purpose**|
|---|---|---|
|**Back Office Device** (Monitor)|**Primary GATT Server**|Stores the definitive queue (all requests, all statuses) and publishes updates.|
|**Front Desk Device** (Sender)|**Primary GATT Client**|Connects to the Server to send new requests and subscribe to fulfillment status changes.|

### 2. Custom Service Definition

We will define one custom primary service to handle all application-specific data.

|**Component**|**UUID**|**Description**|
|---|---|---|
|**Poster Runner Service**|`0000A000-0000-1000-8000-00805F9B34FB`|A unique 128-bit custom UUID to ensure only Poster Runner devices connect.|

### 3. Characteristics (Data Points)

We need three main characteristics for reliable, bidirectional data exchange.

#### A. Request Characteristic (Front Desk → Back Office)

|**Field**|**Detail**|**Property/Use**|
|---|---|---|
|**UUID**|`0000A001-0000-1000-8000-00805F9B34FB`||
|**Data Payload**|JSON/Byte array: `{`unique_id`,` poster_number`,` timestamp_sent`}`||
|**Permissions**|**Write With Response** (Client writes to Server)|**Crucial for reliability.** The Front Desk (Client) writes the new request to this characteristic on the Back Office (Server) and waits for an acknowledgment (Write Response) to confirm receipt.|

#### B. Queue Status Characteristic (Back Office → Front Desk)

|**Field**|**Detail**|**Property/Use**|
|---|---|---|
|**UUID**|`0000A002-0000-1000-8000-00805F9B34FB`||
|**Data Payload**|JSON/Byte array: `{uniqueId, status, timestampPulled, posterNumber, timestampSent}`, with `status` as the enum name (e.g. `fulfilled`)|`posterNumber` and `timestampSent` let the Front Desk record a release for a request it never sent (a poster released by scan on the Back Office). Badge text, order ID and poster title are never sent over Bluetooth.|
|**Middle Form**|JSON/Byte array: `{uniqueId, status, timestampPulled, posterNumber}` (the full form without `timestampSent`)|Sent when the full payload does not fit the limit the connected client reported but this one does. The Front Desk can still record a release it never sent, using `timestampPulled` as the time sent (see "Status update size" below).|
|**Short Form**|JSON/Byte array: `{uniqueId, status, timestampPulled}` (the payload before the poster fields were added)|Sent when neither the full nor the middle form fits the limit the connected client reported.|
|**Permissions**|**Indicate** (Server pushes update to Client with acknowledgment)|The Back Office (Server) uses this to push fulfillment status updates to the Front Desk (Client). **Indication** is used to ensure the Front Desk acknowledges receipt of the fulfillment status.|

##### No subscriber

A status update goes out on B only when a Front Desk is subscribed to it; the Back Office keeps the set of subscribed devices from the `ble_peripheral` subscription callback (a subscribe adds the device, an unsubscribe or a disconnect removes it; a disconnect with no usable device id clears them all). Bluetooth turning off clears them all, with the payload limits (the plugin's Bluetooth state callback; CoreBluetooth reports no unsubscribe when the Back Office's own radio turns off), and so do stopping advertising and disposing of the server. With none subscribed, `BleServerService.sendStatusUpdate` throws `NoStatusSubscriberException` and sends nothing, since the plugin's update would succeed silently with no one listening. Being connected is not enough: a client may be connected and not subscribed, and an Apple Back Office gets no disconnect callback. Each subscription to B starts the Back Office's reconnection handshake, whose Step 2 sends the updates saved while no one was subscribed (see the Synchronization Protocol).

Delivery is not confirmed even with a subscriber. `ble_peripheral` 2.4.0 has no flow control: Android posts each notification without waiting for the previous one to be sent, and Apple ignores the false that `updateValue` returns when its transmit queue is full. A burst of updates can therefore lose some silently. The Back Office marks an update synced once it was handed to the platform for a subscribed Front Desk, and paces every update it sends on B, live or in Step 2: each starts at least 150 ms after the previous one started. What guarantees the Front Desk ends with every release is the Characteristic C read at each of its reconnects.

After a hot restart of the Back Office (debug builds only), the native peripheral and the Front Desk's subscription to B survive, but the Back Office's subscriber set starts empty. Until the Front Desk reconnects, releases stay unsynced and are not sent live; they reach the Front Desk through the Characteristic C read at its next reconnect. The Back Office logs once per device when a device writes to A or C without being subscribed to B. A full restart drops the connection, so this does not arise in a release build. There is no workaround by design.

##### Status update size

An indication cannot be split, so the whole payload must fit in one packet. A realistic status update (a 36-character `uniqueId`, a 10-character poster number such as `T5B-SPCA-9`, local ISO 8601 timestamps with microseconds) is 192 bytes in the full form, 147 bytes in the middle form and 119 bytes in the short form. The Front Desk requests a 512-byte MTU, which leaves 509 bytes of payload, so the full form fits. An Apple central picks its own MTU, however (`requestMtu` cannot raise it there); at an MTU of 185 the limit is 182 bytes: the full form does not fit, and the middle form does.

The Back Office therefore records a limit for each client, by device, from the `ble_peripheral` MTU callback (`setMtuChangeCallback`). What the plugin reports differs by platform:

- **Android Back Office:** the ATT MTU. The limit is the reported value minus 3 bytes of ATT overhead (512 gives 509).
- **Apple Back Office (iOS, macOS):** `maximumUpdateValueLength` of the subscribed central, which is already a payload size. It is used as is (182 at an MTU of 185).

A notification goes to every subscribed client, so the smallest of the recorded limits applies (`BleServerService.smallestLimit`); with none recorded there is no limit. A device's limit is removed when that device disconnects and when it unsubscribes from Characteristic B; a disconnect that carries no usable device id removes them all. An Apple Back Office gets no connection callback from the plugin, so there the unsubscribe is what removes it; the plugin reports a fresh limit when a central subscribes. Characteristics are matched with `BleServerService.sameUuid`, which ignores case and expands a short id (such as `A002`, which CoreBluetooth may report) to the full Bluetooth base UUID.

- No limit recorded: the full payload is sent.
- Full payload fits the limit: the full payload is sent.
- Full payload is larger than the limit, middle form fits: the middle form is sent, and the Back Office logs it. The Front Desk handles it for a request it sent exactly as before, and records a release it never sent with `timestampPulled` standing in for the time sent.
- Middle form is larger than the limit too: the short form is sent, and the Back Office logs it. The Front Desk handles the short form for a request it sent exactly as before. A release it never sent is not recorded from the short form; it reaches the Front Desk through the Characteristic C read on the next reconnect.

#### C. Full Queue Sync Characteristic (Back Office $\longleftrightarrow$ Front Desk)

|**Field**|**Detail**|**Property/Use**|
|---|---|---|
|**UUID**|`0000A003-0000-1000-8000-00805F9B34FB`||
|**Data Payload**|Write: a page request `{"after": "<uniqueId>"}`. Read: one page `{"items": [...], "more": true or false}`.|The full queue (every active and fulfilled request on the Back Office) is read in pages, because one attribute value cannot be longer than 512 bytes and the list passes that at about three records.|
|**Permissions**|**Write With Response** and **Read**|The Front Desk writes which page it wants, then reads it. Used after a disconnection (Step 3 of the handshake) to pull the whole, up-to-date queue from the Back Office.|

**Paging (2026-12-02, work order poster-runner-2026-12-02-03).** The simplest design that gets a list of any length across: keyset pages, with the Back Office keeping only the last page request of each device.

1. **Order and cursor.** The Back Office orders its full list (active plus fulfilled, one record per `uniqueId`; where the same `uniqueId` is both active and fulfilled, the fulfilled record is kept) by `uniqueId`, as a plain string comparison. A page is the records whose `uniqueId` is greater than the cursor, in that order.
2. **Request.** The Front Desk writes `{"after": "<uniqueId>"}` to C with response: an empty string for the first page, then the `uniqueId` of the last record it received. The Back Office stores it as that device's cursor. A read with no stored cursor (no write first) gets the first page. A request is at most 48 bytes, so it fits one write at the MTUs the app meets (185 and up). At the default MTU of 23 (if MTU negotiation failed) a request with a `uniqueId` arrives as a long write, in parts at growing offsets, and the Back Office joins them for that device (`FullQueuePageServer.handleWrite`): a part at offset 0 starts a new request, a part at the length joined so far is added to it, and any other part is refused and the request so far dropped. Two more kinds of part are refused, with the request so far dropped: one that takes the joined parts past 512 bytes (the attribute maximum; a real request is under 50), and a write at offset 0 that does not read as a page request but ends in `}`, which is a whole request, just a malformed one (a first part of a long request cannot end in `}`). While the joined parts read as a whole page request, the cursor is theirs; whenever they do not (from the first part of a request until the last, after a part added to a request that had already parsed, and after a refused part), the device has no cursor, so a read gets the first page: a request that never arrives whole can only give a page the Front Desk rejects (its records are not above the Front Desk's own cursor), never a page after an older cursor that would skip records. Every part taken is answered with success, and the reply echoes the part's value and offset; a refused part is answered with an error. A device's parts are dropped with its cursor when it disconnects. (Corrected twice on 2026-12-02: the design first said a request fits one write at any MTU; the build then refused a request in parts, which made Step 3 fail every time at MTU 23.)

    **MTU 23 on an Android Back Office is not supported** (review round 2, 2026-12-02). A long write is a series of Prepare Write Requests, each answered by a Prepare Write Response that must repeat the part's value and offset, then one Execute Write Request. `ble_peripheral` 2.4.0 on Android sends whatever value and offset our write reply holds (an empty value at offset 0 if it holds none), which is why the reply echoes the part; but it has no `onExecuteWrite` handler, so the Execute Write Request is never answered and the client's long write cannot finish. A page request at MTU 23 (only when MTU negotiation fails) therefore works with an Apple Back Office and not with an Android one. MTU 23 was not workable before paging either: a request on Characteristic A is longer than 20 bytes, so it needs a long write too. Both are on the hardware checklist.
3. **Page.** The Back Office answers a read of C with `{"items": [...], "more": true|false}`. Each item is an array `[uniqueId, posterNumber, timestampSent, timestampPulled or null, status]`, timestamps as ISO 8601 and `status` as the enum name, which is about 125 bytes for a realistic record. Badge text, order ID, title, source and the sync flag are never in a page. Items are added while the encoded page stays within the device's page budget, always at least one item, and `more` is false when no record is left after the last item.
4. **Page budget.** One ATT read response carries the MTU minus 1 byte. The budget is the status update limit the device reported (see "Status update size": the ATT MTU minus 3 on Android, `maximumUpdateValueLength` on Apple, both at most the MTU minus 1), or 182 bytes when nothing has been reported (an Apple central at MTU 185), and never more than 509. So a page fits one read response at the smallest MTU the app meets, and no page needs a long read; the long-read handling below remains for a page that does not fit (a pathological record, or a lower MTU).
5. **How the Front Desk knows it has everything.** It repeats request and read until a page says `"more": false`. A page with no items and `"more": true`, or a page with a `uniqueId` not greater than the one before it (the cursor for its first item, which covers its last), is an error, and the read fails (so it cannot loop forever or take a record twice).
6. **A list that changes between pages.** The cursor only moves forward through `uniqueId` order, so no record is read twice and the result never holds two copies of one record. A record released, added or changed after its page was read (or added with a `uniqueId` below the cursor) is not in the result as changed. That is safe: a release goes to the Front Desk on Characteristic B as it happens (or in Step 2 of the next handshake if that fails), and a new request comes from the Front Desk itself. A record that changes before its page is read arrives in its new state. The Front Desk keeps only fulfilled records from the read and saves them by `uniqueId`, so a page never turns a delivered record back into a pending one, and a release that arrives both live and in a page is one record.
7. **A drop mid-read.** The read fails, Step 3 fails, and nothing from the partial read is saved. On the next reconnect the handshake starts again from the first page (the first request overwrites the stale cursor). Saving by `uniqueId` means a release cannot be doubled either way.

Paging needs both devices on the same build: an older Front Desk reads C without writing and gets only the first page. Both devices run the same build (decision 8 of the scan-to-release plan).

**Long reads.** A value longer than the client's MTU allows is read in parts: the client sends Read Blob requests at a growing offset. `ble_peripheral` 2.4.0 does not slice the value itself (on Android it replies at `offset ?: 0` with the value we return; on Apple it sets `request.value` to our data), so `BleServerService._handleReadRequest` returns the part of the page from the requested `offset`, with the offset set (`FullQueuePageServer.handleRead`, the same code the tests run). With the page budget above this should not happen, but a page that does not fit is still read whole.

The parts of one long read must come from one value: a read at offset 0 encodes the page and keeps those bytes as a snapshot for that device, and the device's reads at a later offset are served from its snapshot (`LongReadSnapshots`). Each new read at offset 0 takes a fresh snapshot; each device has its own; a device's snapshot is dropped when it disconnects.

An offset equal to the length returns an empty value. An offset past the end (or negative) also gets an empty value with a success status, because that is what the platform really sends: `ble_peripheral` 2.4.0 ignores `status` on a read reply (Apple answers success whenever the value is non-null; Android sends `GATT_SUCCESS`), and turns a null result into a one-byte `0x00` success (`lib/src/pigeon/ble_callback_handler.dart`, `onReadRequest`).

**To check on hardware:** a reconnect with more than twenty delivered posters ends with the Front Desk's delivered audit matching the Back Office (on the checklist in `docs/plans/scan-to-release.md`). Adding Write to C changes the GATT table; a central that cached the old table (a bonded device) may need Bluetooth turned off and on once.

### 4. Communication Flow Summary

1. **Front Desk sends new request:**
    
    - Front Desk (Client) executes a **Write With Response** operation on the **Request Characteristic** on the Back Office (Server).
        
    - The Front Desk waits for the acknowledgement before showing the "SENT" status.
        
2. **Back Office fulfills poster:**
    
    - Back Office (Server) updates its local database.
        
    - Back Office (Server) executes an **Indication** on the **Queue Status Characteristic**, sending the fulfillment status to the Front Desk (Client).
        
    - The Front Desk receives the Indication, updates its Delivered Audit log, and sends an acknowledgment back. If the update is for a request the Front Desk never sent (a poster released by scan), it records a new Delivered Audit entry from the update's poster number, provided the update is fulfilled and carries a poster number.
        
3. **Front Desk reconnects/starts up:**
    
    - Front Desk (Client) reads the **Full Queue Sync Characteristic** on the Back Office (Server) page by page (write the page request, then read the page, until a page says there is no more) to get the entire current status of all outstanding and fulfilled requests.
        

This architecture prioritizes data integrity and requires acknowledgment for critical operations (**Write With Response** for new requests and **Indicate** for fulfillment status updates), which is essential for a reliable system.

For more on implementing reliable Bluetooth Low Energy data exchange in Flutter, see [Connecting BLE Devices with Flutter (Part 3) – BLE Communication](https://www.google.com/search?q=https://www.youtube.com/watch%3Fv%3DkYJvR87v3gY).