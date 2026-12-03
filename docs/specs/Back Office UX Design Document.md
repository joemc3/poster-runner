
### 1. General Principles

- **Focus:** Real-time chronological monitoring and immediate actioning (fulfillment) of requests.
    
- **Navigation:** Simple two-tab (or bottom bar) navigation between the active queue and the audit screen.
    
- **Aesthetics:** High-contrast, highly scannable layout. The active queue must be easily readable from a short distance.
    

### 2. Tab 1: Live Request Queue (Active Screen)

This screen is optimized for instantly seeing and processing the incoming "pull" requests in the order they were received.

#### **Screen Description**

- A prioritized list where the next task is highlighted and clearly actionable.
    
- The list is strictly ordered by the timestamp sent from the Front Desk.
    
- The "Pull" button is the primary action.
    

#### **ASCII Art Layout**

Code snippet

```
+---------------------------------+
| Back Office      [Review 2][BLE]|
|---------------------------------|
|          (Header Bar)           |
|                                 |
| **ACTIVE QUEUE** (4 Pending)    |
|                  [🔄1 unsynced] |
|[Badge scanned: BADGE-ADA - scan |
|  the poster or tap PULL]        |
| --------------------------------|
|                                 |
| 1. **C055** (10:50 AM) [ PULL ] |
|    (Next to Pull)               |
|                                 |
| 2. **B211** (11:30 AM) [ PULL ] |
|                                 |
| 3. **C001** (11:59 AM) [ PULL ] |
|                                 |
| 4. **A457** (12:05 PM) [ PULL ] |
|    (Scrollable List...)         |
|                                 |
|---------------------------------|
| [ Queue ] [ Delivered ]         |
+---------------------------------+
```

#### **Key Elements**

|**Element**|**Detail**|
|---|---|
|**Sync Badge**|Amber badge showing count of unsynced fulfilled requests (e.g., "🔄1 unsynced"). Appears next to pending count when status updates are waiting to sync to Front Desk via BLE. Auto-hides when count is 0 (all synced).|
|**Queue Items**|Each row clearly shows the **Rank/Order**, **Poster Number (bold, large font)**, and **Time Received**.|
|**PULL Button**|Large, high-visibility button, the fallback for a poster barcode that will not scan. Tapping it marks the request as **Fulfilled/Pulled**, sends the status back via BLE, and removes the item from the queue. It also releases every other pending request with the same poster number. With a badge waiting, the release records that badge and clears it; without one, PULL still releases and records the fixed text "Released by PULL, no badge scan" in place of a badge.|
|**Waiting-Badge Banner**|Slim info-blue banner under the header while a scanned badge waits for its poster: "Badge scanned: <shortened badge> - scan the poster or tap PULL". Hidden when no badge is waiting.|
|**Needs-Review Count**|In the app bar (both tabs). A review icon with an amber count pill (SyncBadge styling) when items wait; the icon alone, in neutral gray, when none. 56dp tap target. Tapping it opens the Needs Review list.|
|**Order**|Strictly **chronological**, sorted by the `timestamp_sent` (oldest requests at the top).|
|**Navigation**|Bottom navigation bar for switching to the Delivered Audit tab.|

### 3. Tab 2: Delivered Audit (Audit Screen)

This screen provides a secondary check and reference for all fulfilled requests, searchable by poster number, badge text, title and order ID.

#### **Screen Description**

- A complete log of all posters marked as "Pulled" for the current session/day.
    
- Includes a search bar and is sorted for quick numerical/alphabetical look-up.
    
- Each row shows who received the poster and, where known, the order and title.
    

#### **ASCII Art Layout**

Code snippet

```
+---------------------------------+
| Back Office       [BLE] [gear]  |
|---------------------------------|
|          (Header Bar)           |
|                                 |
| **FULFILLED LOG**               |
| -------------------             |
|                                 |
| [ Search poster #, badge, title, order ] |
|                                 |
| --- Sorted A-Z ---              |
|                                 |
| **A102** | Sent: 09:30 AM  | Pulled: 10:15 AM |
|   [badge] BADGE-ADA             |
|---------------------------------|
| **A105** | Sent: 09:40 AM  | Pulled: 09:42 AM |
|   [badge] Released by PULL, no badge scan |
|---------------------------------|
| **B211** | Sent: 11:15 AM  | Pulled: 11:30 AM |
|---------------------------------|
| **T5B-SPCA-9** | Sent: 11:50 AM | Pulled: 11:50 AM |
|   [badge] BEGIN:VCARD VERSION:3.0 FN:Ad... |
|   [doc] Order 006RSNA26             |
| (Scrollable List...)            |
|                                 |
|---------------------------------|
| [ Queue ] [ Delivered ]         |
+---------------------------------+
```

#### **Key Elements**

|**Element**|**Detail**|
|---|---|
|**BLE Status Icon**|Shows real-time Bluetooth connection status in header: Connected (green), Scanning/Connecting (amber), Disconnected (gray), Error (red). Tap for tooltip with status text.|
|**Settings Menu (gear icon)**|Gear icon in header opens menu with: "Clear All" (see below) and "Theme" (Light/Dark/System mode selection).|
|**Search Bar**|Hint "Search poster #, badge, title, order". Matches the poster number, the badge text (as shown, on one line), the poster title and the order ID, case-insensitively, anywhere in the field. The fixed PULL text ("Released by PULL, no badge scan") is not a recipient and is not matched. The query is trimmed; an empty query shows every record.|
|**Poster List**|Top line: **Poster Number (bold)**, **Time Sent**, and **Time Pulled** for a complete audit trail. Below it, each on one line cut with an ellipsis so a long or multi-line badge cannot break the row: **Recipient line** (badge icon): the badge text with line breaks and runs of whitespace collapsed to single spaces, or the fixed text "Released by PULL, no badge scan" for a PULL with no badge; no line for a record with no badge text (released before badges were recorded). **Order and title line** (document icon), only when either is known: "Order X - Title", order first so it survives when a long title is cut; "Order X" or the title alone when only one is known.|
|**Clear All**|Offered while the delivered log or the review list has items; when both are empty it shows "Nothing to clear: no delivered records or review items". The confirmation dialog is titled "Clear delivered log and review list?" and names both, with counts (for example "This will permanently delete all 12 delivered record(s) and the 3 item(s) on the review list."), noting either one that is already empty. Confirming clears the delivered records and the review list together, and the needs-review count returns to zero. A review item can point at an earlier release, which would point at nothing once the delivered records are gone.|
|**Sort Order**|Permanently sorted **alphabetically/numerically by Poster Number**.|
|**Data Source**|Local storage of fulfilled items, synchronized status updates sent to the Front Desk.|

### 4. Barcode Scanning (Badge Then Poster)

A runner carries a handheld HID barcode scanner paired to the Back Office device and usually cannot see the screen. Each release is two scans: the recipient's badge, then the poster.

#### **Scan Flow**

|**Step**|**Detail**|
|---|---|
|**Badge scan**|Any scan that is not a poster barcode is a badge. Its raw text is stored as-is. The waiting-badge banner appears. A second badge replaces the first (that is how a wrong badge scan is corrected).|
|**Poster scan**|Releases every pending request with that poster number (matched on order number first when a queued request has one; a queued request with a different order number is never matched). Each gets its own release record with the badge text. The badge is then cleared: a badge counts for one poster scan only.|
|**Poster not in the queue**|Still released, as a new record in the Delivered log. Leaving inventory is what counts.|
|**Badge timeout**|A badge with no poster within 60 seconds is cleared and goes to the review list.|
|**Poster with no badge**|Not released. Goes to the review list.|
|**Poster already released**|Only when no pending request matches. Not released again. Goes to the review list with the earlier release time and badge; the waiting badge stays.|
|**Feedback**|A short SnackBar for each scan or PULL (an extra for whoever is at the screen). Every problem goes to the review list, because the runner cannot see the screen.|

**Poster barcode format (for now):** `OrderNumber_PosterNumber`, split at the first underscore. Example from an RSNA label: `006RSNA26_T5B-SPCA-9` is order number `006RSNA26` and poster number `T5B-SPCA-9`. To be a poster, the scan must be a single line with no whitespace, both parts non-empty, and neither part containing `/`, `:` or `@` (so URLs, email addresses and vCards with underscores stay badges).

**Scanner input:** scans are recognised from key events whatever has focus; keys are observed, never consumed, so scanner text can also land in a focused text field. A scan is at least 3 characters typed at most 300 ms apart and ended by Enter (a Bluetooth scanner sends keys up to about 175 ms apart), so slow typing is not taken for a scan; fast typing ended by Enter can be. A scanner types each newline inside a payload as Enter, so Enter is held briefly: fast keys right after it continue the same scan, and a multi-line badge (a vCard) is recorded whole.

#### **Needs Review List**

```
+---------------------------------+
| <- Needs Review     [Clear All] |
|---------------------------------|
| Poster already released     [x] |
| Poster T5B-SPCA-9               |
| Scan: 006RSNA26_T5B-SPCA-9      |
| At 10:00:00 AM                  |
| Released earlier at 9:15:00 AM  |
| Earlier badge: BADGE-ADA        |
|---------------------------------|
| Badge timed out             [x] |
| Scan: BADGE-GRACE               |
| At 10:05:00 AM                  |
+---------------------------------+
```

|**Element**|**Detail**|
|---|---|
|**Items**|Newest first. Each shows the kind, the poster number (when a poster), the scan text (shortened), the scan time, and for an already-released poster the earlier release time and badge.|
|**Delete**|The trash button (56dp) removes one item.|
|**Clear All**|Removes every item after a confirmation dialog. The Delivered log's Clear All also empties this list.|

