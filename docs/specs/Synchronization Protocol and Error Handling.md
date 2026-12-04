
The goal is to ensure that the Back Office (Server) and Front Desk (Client) always converge to the same, correct state whenever they are connected.

---

### 1. Connection Loss Handling

When the BLE connection is unexpectedly terminated (e.g., devices move out of range or a device is powered off), the application must immediately switch to a **disconnected state**.

|**Device**|**Action Taken**|
|---|---|
|**Front Desk**|1. **Immediate Feedback:** Display a visual warning (e.g., a red banner: "**Connection Lost - Caching Requests Locally**"). 2. **Local Caching:** All new requests created by the user are saved locally in the Hive box with the `isSynced: false` flag. 3. **Block Status Updates:** Stop attempting to read or subscribe to the Queue Status Characteristic (B).|
|**Back Office**|1. **Immediate Feedback:** Display a visual warning (e.g., a yellow banner: "**Client Disconnected - Pending Status Updates Will Be Sent When Client Returns**"). 2. **Local Flagging:** Any subsequent "PULL" actions will update the local Hive box and set the request's `isSynced: false` flag for transmission later. "Disconnected" here means no Front Desk is subscribed to the Queue Status Characteristic (B): a client that is connected but not subscribed would not receive the update, and an Apple Back Office gets no disconnect callback, so the Back Office goes by subscriptions to B, which both platforms report (an Apple Back Office also reports an unsubscribe when the client disconnects; Android reports an unsubscribe for each subscribed characteristic).|

---

### 2. Connection Regain Synchronization (The Handshake)

When the Back Office (Server) and Front Desk (Client) successfully re-establish a connection, a mandatory three-step handshake ensures all data is accounted for.

One handshake runs at a time on each device. A connect while a handshake is still running (a quick drop and reconnect) does not start a second one beside it: it waits for the running one to finish, then runs its own from Step 1. Two Step 3 reads at once would share the one page cursor the Back Office keeps for the device, and one of them could skip records yet still look complete.

At most one handshake waits. A further connect while one is already waiting joins the waiting one and gets its result: one run after the running one covers every connect made in the meantime. A waiting handshake waits at most 10 minutes for the running one; if that has not finished by then (a hung read, for example), the waiting one runs anyway, so one handshake that never finishes cannot block every later one. A handshake normally takes seconds, so the limit is only a backstop.

#### Step 1: Front Desk Pushes Unsynced Requests (Client $\to$ Server)

The Front Desk prioritizes sending any requests that were created while offline.

1. The Front Desk (Client) scans its local Hive box for all `PosterRequest` objects where **`status` is `SENT`** and **`isSynced` is `false`**.
    
2. For each unsynced request, the Client performs a **Write With Response** operation on the **Request Characteristic (A)**.
    
3. Upon receiving the successful acknowledgment, the Client updates the local request's **`isSynced` to `true`**.
    

#### Step 2: Back Office Pushes Unsynced Statuses (Server $\to$ Client)

The Back Office pushes any "PULLED" status updates that occurred while the Front Desk was offline.

1. The Back Office (Server) scans its local Hive box for all `PosterRequest` objects where **`status` is `PULLED`** and **`isSynced` is `false`**.
    
2. For each unsynced status, the Server performs an **Indication** operation on the **Queue Status Characteristic (B)**.
    
3. Upon receiving the successful acknowledgment from the Client, the Server updates the local request's **`isSynced` to `true`**.
    

The Back Office starts its handshake each time a Front Desk subscribes to Characteristic B; that is when the updates made while no one was subscribed go out. With no Front Desk subscribed, Step 2 fails and marks nothing, and a live update is not sent and stays `isSynced: false` (no retries: nothing could receive it). A record is marked synced once its update was handed to the platform for a subscribed Front Desk. Delivery over B is not confirmed (the BLE plugin has no flow control, so a burst can lose updates silently; every send on B, live or in Step 2, starts at least 150 ms after the previous one): the Step 3 read at every Front Desk reconnect is what guarantees the Front Desk ends with every release. If the Back Office handshake fails while the Front Desk stays subscribed, it is tried again 5 seconds later, at most three handshakes in all, and stops as soon as no Front Desk is subscribed; one such retry loop runs at a time. A record is marked synced only if it is still stored, so one cleared while its update was being sent stays gone. When a record is being sent live at that moment, Step 2 waits for that send and checks the record again: sent, it is skipped; failed, Step 2 sends it. A live send skips a record Step 2 is sending. Neither path sends a record twice. A release the Front Desk missed reaches it at the next reconnect once: in Step 2 over B, and in the Step 3 read, which serves every fulfilled record whatever its `isSynced` and is saved by `uniqueId`. A record an older build marked synced without sending it is not sent again in Step 2; the Step 3 read delivers it.

#### Status Updates on the Front Desk (live and in Step 2)

Each status update on Characteristic B is handled the same way, whether it arrives live or during Step 2.

- **A request the Front Desk sent:** the Front Desk copies its submitted request with the new `status` and `timestampPulled`, sets `isSynced: true`, and saves it to the Delivered Audit. This works with any of the three forms of the payload.
- **A request the Front Desk never sent** (a poster released by scan on the Back Office, with no Front Desk request): if the update is fulfilled and carries a `posterNumber`, the Front Desk builds a new Delivered Audit record from the update (`uniqueId`, `posterNumber`, `timestampSent`, `status`, `timestampPulled`, `isSynced: true`, no local fields). When `timestampSent` is missing or unreadable, `timestampPulled` stands in for it. The record is saved before the screen is notified.
- **Dropped:** an update for an unknown request with no poster number (an older Back Office, or the short form) or with a status other than fulfilled is dropped with a debug log line and no error.

When the full payload does not fit the limit the Front Desk's connection reported, the Back Office sends the middle form, which drops only `timestampSent`; a release the Front Desk never sent is still recorded live, with `timestampPulled` as the time sent. Only when the middle form does not fit either does it send the short form, which carries no poster number (see the BLE GATT Architecture Design). A release the Front Desk never sent is then not recorded live; it reaches the Front Desk through the Step 3 read on the next reconnect.

#### Step 3: Full Queue Reconciliation (Client Pulls from Server)

To ensure the Front Desk's Delivered Audit log is complete, the Client requests the full current state.

1. The Front Desk (Client) reads the **Full Queue Sync Characteristic (C)** in pages: it writes `{"after": ""}`, reads a page, then writes `{"after": "<last uniqueId received>"}` and reads the next, until a page says `"more": false` (see the BLE GATT Architecture Design, "Paging").
    
2. The Back Office (Server) answers each read with the next records of **all** `PosterRequest` objects for the session (active and fulfilled), in `uniqueId` order, as many as fit one read response. Local fields are never sent.
    
3. The Front Desk uses this full dataset to reconcile its local Hive box, overwriting any conflicting or missing data, ensuring both devices now have the exact same list of completed posters. Every fulfilled record in the read is saved to the Delivered Audit by `uniqueId`, including releases the Front Desk never sent. The live status update path saves by the same key, so a release that arrives both live and through this read (or twice live) leaves one record.
    
    The list can change while the pages are read. The cursor only moves forward, so no record is read twice; a record released after its page was read reaches the Front Desk as a live status update on Characteristic B (or in Step 2 of the next handshake), and the Front Desk keeps only fulfilled records from the read, so a page cannot turn a delivered record back into a pending one.

    If the connection drops part-way, the read fails and Step 3 fails; nothing from the partial read is saved. The next reconnect runs the whole handshake again and reads from the first page. Saving by `uniqueId` means nothing is doubled.

    The order of the handshake is unchanged: unsynced requests (Step 1), unsynced status updates (Step 2), then this read.
    
4. Both devices display a success message (e.g., "**Sync Complete**") and return to the fully connected operational mode.
    

---

### 3. Error Handling

|**Error Scenario**|**Resolution Strategy**|
|---|---|
|**BLE Write/Indicate Timeout**|Retry the operation up to **three times** after a short delay (e.g., 2 seconds). If all retries fail, immediately flag the request as **`isSynced: false`** and return to the **Disconnected State**.|
|**No Front Desk Subscribed to B**|The status update is not sent and stays **`isSynced: false`**, without retries; the Back Office's unsynced count shows it. The next subscription to B starts the Back Office handshake, whose Step 2 sends it. After a hot restart of the Back Office (debug builds only) a Front Desk still subscribed from before is not known until it reconnects; until then releases stay unsynced and reach it through the Step 3 read.|
|**Data Corruption**|If a received BLE payload is malformed, reject the packet, do not apply the change, and log the error locally. Rely on the **Full Queue Reconciliation** (Step 3) to correct the state upon the next successful connection.|
|**Duplicate `uniqueId` Received**|If a device receives a new request that shares a `uniqueId` with an existing local request, **ignore the incoming request** and rely on the local state, as the duplicate suggests a delayed retry or an old packet. The status will be updated later by a proper status change or the full sync.|

This synchronization framework ensures that when connectivity is available, any differences are quickly and reliably resolved with minimal impact on the user experience.