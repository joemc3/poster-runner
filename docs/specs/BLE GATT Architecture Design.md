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
|**Data Payload**|Large JSON/Byte array representing the **full current queue state**.||
|**Permissions**|**Read** (Client reads from Server)|Used by the Front Desk (Client) for initial sync or after a disconnection to quickly pull the entire, up-to-date queue state from the Back Office (Server).|

Each record in the array carries `uniqueId`, `posterNumber`, `timestampSent`, `timestampPulled` and `status`. Local fields (badge text, order ID, title, source, sync flag) are excluded. The payload did not change with the status update change above.

**Long reads.** A value longer than the client's MTU allows is read in parts: the client sends Read Blob requests at a growing offset. `ble_peripheral` 2.4.0 does not slice the value itself (on Android it replies at `offset ?: 0` with the value we return; on Apple it sets `request.value` to our data), so `BleServerService._handleReadRequest` returns the part of the whole list from the requested `offset`, with the offset set (`BleServerService.readResultAtOffset`).

The parts of one long read must come from one value: if the queue changed between two parts and each were encoded afresh, the client would join two different lists. So a read at offset 0 encodes the list and keeps those bytes as a snapshot for that device, and the device's reads at a later offset are served from its snapshot (`LongReadSnapshots`). Each new read at offset 0 takes a fresh snapshot; each device has its own; a device's snapshot is dropped when it disconnects. A later offset with no snapshot (the offset-0 read was missed) is served from a fresh encoding.

An offset equal to the length returns an empty value. An offset past the end (or negative) also gets an empty value with a success status, because that is what the platform really sends: `ble_peripheral` 2.4.0 ignores `status` on a read reply (Apple answers success whenever the value is non-null; Android sends `GATT_SUCCESS`), and turns a null result into a one-byte `0x00` success (`lib/src/pigeon/ble_callback_handler.dart`, `onReadRequest`). Neither an error status nor a null result reaches the client as a failure.

**Open item:** a list over 512 bytes, the ATT maximum attribute length, cannot be read whole, whatever the offset handling; it needs paging, which is not built. Confirming that a short list (2 to 3 records) reads whole after a reconnect at the real MTU is on the hardware test checklist in `docs/plans/scan-to-release.md`.

### 4. Communication Flow Summary

1. **Front Desk sends new request:**
    
    - Front Desk (Client) executes a **Write With Response** operation on the **Request Characteristic** on the Back Office (Server).
        
    - The Front Desk waits for the acknowledgement before showing the "SENT" status.
        
2. **Back Office fulfills poster:**
    
    - Back Office (Server) updates its local database.
        
    - Back Office (Server) executes an **Indication** on the **Queue Status Characteristic**, sending the fulfillment status to the Front Desk (Client).
        
    - The Front Desk receives the Indication, updates its Delivered Audit log, and sends an acknowledgment back. If the update is for a request the Front Desk never sent (a poster released by scan), it records a new Delivered Audit entry from the update's poster number, provided the update is fulfilled and carries a poster number.
        
3. **Front Desk reconnects/starts up:**
    
    - Front Desk (Client) executes a **Read** operation on the **Full Queue Sync Characteristic** on the Back Office (Server) to get the entire current status of all outstanding and fulfilled requests.
        

This architecture prioritizes data integrity and requires acknowledgment for critical operations (**Write With Response** for new requests and **Indicate** for fulfillment status updates), which is essential for a reliable system.

For more on implementing reliable Bluetooth Low Energy data exchange in Flutter, see [Connecting BLE Devices with Flutter (Part 3) – BLE Communication](https://www.google.com/search?q=https://www.youtube.com/watch%3Fv%3DkYJvR87v3gY).