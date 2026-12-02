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
|**Short Form**|JSON/Byte array: `{uniqueId, status, timestampPulled}` (the payload before the poster fields were added)|Sent instead of the full payload when the full payload does not fit the limit the connected client reported (see "Status update size" below).|
|**Permissions**|**Indicate** (Server pushes update to Client with acknowledgment)|The Back Office (Server) uses this to push fulfillment status updates to the Front Desk (Client). **Indication** is used to ensure the Front Desk acknowledges receipt of the fulfillment status.|

##### Status update size

An indication cannot be split, so the whole payload must fit in one packet. A realistic status update (a 36-character `uniqueId`, a 10-character poster number such as `T5B-SPCA-9`, local ISO 8601 timestamps with microseconds) is 192 bytes in the full form and 119 bytes in the short form. The Front Desk requests a 512-byte MTU, which leaves 509 bytes of payload, so the full form fits. An Apple central picks its own MTU, however (`requestMtu` cannot raise it there); at an MTU of 185 the limit is 182 bytes, and the full form does not fit.

The Back Office therefore records the limit for the connected client from the `ble_peripheral` MTU callback (`setMtuChangeCallback`): the reported value minus 3 bytes of ATT overhead. Android reports the ATT MTU; Apple reports `maximumUpdateValueLength`, which is already a payload size, so subtracting 3 there is deliberately conservative. The limit is forgotten when the client disconnects.

- No limit reported yet: the full payload is sent.
- Full payload fits the limit: the full payload is sent.
- Full payload is larger than the limit: the short form is sent, and the Back Office logs it. The Front Desk handles the short form for a request it sent exactly as before. A release it never sent is not recorded from the short form; it reaches the Front Desk through the Characteristic C read on the next reconnect.

#### C. Full Queue Sync Characteristic (Back Office $\longleftrightarrow$ Front Desk)

|**Field**|**Detail**|**Property/Use**|
|---|---|---|
|**UUID**|`0000A003-0000-1000-8000-00805F9B34FB`||
|**Data Payload**|Large JSON/Byte array representing the **full current queue state**.||
|**Permissions**|**Read** (Client reads from Server)|Used by the Front Desk (Client) for initial sync or after a disconnection to quickly pull the entire, up-to-date queue state from the Back Office (Server).|

Each record in the array carries `uniqueId`, `posterNumber`, `timestampSent`, `timestampPulled` and `status`. Local fields (badge text, order ID, title, source, sync flag) are excluded. The payload did not change with the status update change above.

**Open item, to be checked on hardware:** the whole list is sent as one read, and `BleServerService._handleReadRequest` ignores the read `offset`, returning the whole list on every read. Whether `ble_peripheral` slices a long read itself is not known without a device. Once there are enough records to pass the MTU, confirm the Front Desk reads the whole list after a reconnect, or fix the offset handling. This is on the hardware test checklist in `docs/plans/scan-to-release.md`.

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