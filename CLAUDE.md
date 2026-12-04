# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**Poster Runner** is a cross-platform Flutter application designed for offline communication between Front Desk and Back Office staff at temporary event locations. The app uses Bluetooth Low Energy (BLE) to sync poster pull requests in environments with unreliable or no internet connectivity.

### Quick Start

**Run the app:**
```bash
cd app
flutter pub get
flutter run  # Run on two devices to test BLE sync
```

An agent session does not run `flutter run` directly: it starts the app through `tool/session-run.sh` (`make run-macos` for the macOS app; for another device, `cd app && ../tool/session-run.sh flutter run -d <device-id>`), so that `make tidy` can stop it. See "Check and tidy" below. The interactive commands here are for a person at the terminal.

**View current work:**
```bash
# Session start protocol (AUTOMATIC)
git pull --rebase
gh issue list --state open --label task --search "no:assignee"  # ready work
/context-prime  # Load project context

# View all issues
gh issue list --label epic
gh issue list --label task
```

**Work tracking:** All development is tracked in [GitHub Issues](https://github.com/joemc3/poster-runner/issues). See [Epic #35](https://github.com/joemc3/poster-runner/issues/35) for completed foundation work.

## Essential Commands

### Check and tidy (repository root)

```bash
make check      # the tidy test, then flutter analyze and flutter test in app/; must exit 0 before a commit is called green
make run-macos  # flutter run -d macos from app/, in the background through tool/session-run.sh (PID recorded, log under .session/logs/)
make tidy       # stops the processes this session recorded, and their descendants; nothing else
make test-tidy  # the tidy test alone: stand-in sleep processes, a temporary PID file, a few seconds
```

Anything long-running a session starts (the app, `flutter run`, a watcher) goes through `tool/session-run.sh <command> [args...]`, run from the directory the command needs (`make run-macos` does this for the macOS app). The script starts it in the background with nohup, writes its output to `.session/logs/`, and records its PID and start time in `.session/pids` (gitignored). `make tidy` (`tool/session-tidy.sh`) stops each recorded process and its descendants (so a recorded `flutter run` and the app it launched), by PID only: TERM, then KILL after 5 seconds for any still running. It never matches names or command lines, so an app started any other way, such as from VS Code or by hand in this checkout, keeps running; a session that starts the app without the script leaves it for the owner to stop. A recorded PID that has exited, or that now belongs to another process (its start time differs), is skipped. If a recorded `flutter run` died and left its app running, the app is no longer its child and tidy cannot find it by PID; tidy says so, and the session finds that app's PID with `ps` and stops it by PID. It says so when nothing is recorded.

Gradle daemons are left alone: they are shared by every project on this machine and reused across builds, so a session cannot tell which one it started; they stop on their own after 3 hours idle; and `gradlew --stop` would stop other projects' daemons too.

To see scan to release in the real macOS app (no scanner needed; isolated Hive store, scans sent as fast timed key events, screenshot path printed at the end):

```bash
cd app && flutter test integration_test/back_office_scan_driver_test.dart -d macos
```

`make check` is the one check command for this repository. `make tidy` is the cleanup step at the end of every session; this project uses no containers or shared data, so it only stops the local processes this session recorded.

### Development
```bash
# Navigate to the Flutter app directory
cd app

# Get dependencies
flutter pub get

# Run on connected device
flutter run

# Run on specific device
flutter run -d <device-id>

# Agent sessions: start it through the session script instead, so make tidy can stop it
../tool/session-run.sh flutter run -d <device-id>

# Hot reload: Press 'r' in terminal
# Hot restart: Press 'R' in terminal

# Run tests
flutter test

# Analyze code
flutter analyze

# Generate Hive type adapters (required after model changes)
flutter pub run build_runner build

# Build for iOS
flutter build ios

# Build for Android
flutter build apk
```

### Git Workflow

**IMPORTANT:** Always use feature branches for development work.

```bash
# Before starting work on an issue/task:
git checkout main
git pull
git checkout -b feature/issue-description

# After completing work:
git add <files>
git commit -m "feat/fix/chore: description"
git push -u origin <branch-name>  # Always push immediately after commit
# Then create PR when ready
```

**Rules:**
- NEVER make changes directly on `main` branch
- Create a feature branch before any file modifications
- Branch naming: `feature/`, `fix/`, `chore/` prefixes
- One branch per issue/task
- Commit messages should reference issue numbers where applicable
- ALWAYS push immediately after committing (protects work from local machine failure)

**Workflow for starting a new task:**
1. Confirm current branch (`git branch --show-current`)
2. If on main, create feature branch
3. Then start making changes

## CCPM Integration

GitHub Issues is the only tracker for this project. Beads (`bd`) was retired on 2026-12-02; do not use it. Priority is a `P0` to `P4` label, work underway carries `in-progress` and an assignee, and a dependency is a `Blocked by #N` line in the issue body (with the `blocked` label).

### Breaking Down Epics (Automated)

Use `/pm-epic-breakdown` to automatically:
- Read PRD/TAD/specs
- Identify major features
- Create GitHub issues for epics and tasks (with appropriate labels)
- Set up dependencies (`Blocked by #N` lines, epic checklists)

### Starting Work on a GitHub Issue

Use `/pm-issue-start <number>` to:
- Create a feature branch
- Establish a git worktree in a separate directory
- Change to that directory
- Assign the issue and add the `in-progress` label
- Load issue context

Work must occur in the worktree, not on the main branch.

### During Development

ALWAYS work in the feature branch/worktree created by `/pm-issue-start`.

- Sync progress via `/pm-issue-sync <number>`
- Create newly-discovered tasks with `/pm-task-create`
- Track dependencies with `Blocked by #N` lines in issue bodies
- Check other agents' work to avoid conflicts

### Checking Status

- `/pm-dashboard` - Full project overview
- `/pm-status` - Summary view
- Next priority tasks: open, unassigned `task` issues by priority label

### Why This Workflow

- Feature branches prevent conflicts - Multiple agents can work simultaneously
- Worktrees isolate work - No branch switching needed
- GitHub issues provide visibility - Team knows what's being worked on

## Session End Protocol (AUTOMATIC)

Runs only when user explicitly says "done," "end session," or "stop":

1. Ask about completed work and close the GitHub issues with closure details
2. Ask about in-progress work and add progress notes as issue comments
3. Ask about Pull Request creation
4. Show the next available work (open, unassigned `task` issues by priority label)
5. Display session summary showing completed issues, in-progress items, PRs created, next work, epic progress, and branch status

## Installed Dependencies

**Runtime Packages:**
```yaml
flutter: sdk: flutter
cupertino_icons: ^1.0.8        # iOS-style icons
google_fonts: ^6.2.1           # Inter font family for typography
intl: ^0.19.0                  # Date/time formatting and internationalization
hive: ^2.2.3                   # Local NoSQL database (initialized in main.dart)
hive_flutter: ^1.1.0           # Flutter-specific Hive initialization
uuid: ^4.5.1                   # UUID generation for unique request IDs
flutter_reactive_ble: ^5.3.1   # BLE GATT Client (Front Desk)
ble_peripheral: ^2.4.0         # BLE GATT Server (Back Office)
provider: ^6.1.2               # State management
permission_handler: ^11.3.1    # Runtime Bluetooth permissions (Android 12+, iOS)
```

**Dev Dependencies:**
```yaml
flutter_test: sdk: flutter
flutter_lints: ^5.0.0          # Dart linting rules
hive_generator: ^2.0.1         # Code generation for Hive type adapters
build_runner: ^2.4.13          # Code generation framework
```

**Platform Support:**
- iOS: ✅ Fully supported (both Front Desk and Back Office roles)
- Android: ✅ Fully supported (both roles)
- macOS: ✅ Fully supported (both roles)
  - Note: macOS advertises with system device name, not custom name
  - Device matching uses service UUID instead of device name

**Platform Configuration:**
- Android: Bluetooth permissions for API 31+ and legacy (AndroidManifest.xml)
- iOS: NSBluetoothAlwaysUsageDescription in Info.plist
- macOS: NSBluetoothAlwaysUsageDescription + bluetooth entitlements

## Architecture Overview

### Core Data Model

The entire application revolves around a single data structure: `PosterRequest` (implemented in `lib/models/poster_request.dart`)

**All Fields (Fully Implemented):**
- `uniqueId` (String): Unique identifier (UUID format for BLE transmission)
- `posterNumber` (String): Poster number (e.g., "A457")
- `status` (RequestStatus enum): sent, pending, or fulfilled
- `timestampSent` (DateTime): When request was submitted
- `timestampPulled` (DateTime?): When marked as fulfilled
- `isSynced` (bool): Whether current state has been transmitted via BLE
- `releasedToBadge` (String?): Raw badge text scanned at release (local only)
- `orderId` (String?): Order ID from the poster barcode (local only)
- `posterTitle` (String?): Poster title from the poster barcode (local only)
- `source` (RequestSource?): `frontDesk` or `scan` (local only)

The last four (and `isSynced`) are never sent over BLE, in any payload.

**Review items:** `ReviewItem` (`lib/models/review_item.dart`) records a problem scan (`ReviewKind`: posterWithoutBadge, badgeTimedOut, alreadyReleased) in the `needs_review` box. Local only.

**Serialization Capabilities:**
- `toJson()` / `fromJson()`: Full object serialization for storage and transmission
- `toRequestCharacteristicJson()`: Optimized for BLE Request Characteristic (A)
- `toQueueStatusJson()`: Optimized for BLE Queue Status Characteristic (B); includes `posterNumber` and `timestampSent`
- `toQueueStatusMediumJson()`: Middle form of the Characteristic B payload (the full form without `timestampSent`), sent when the full form does not fit the client's limit but this does
- `toQueueStatusShortJson()`: Short form of the Characteristic B payload (`uniqueId`, `status`, `timestampPulled`), sent when neither the full nor the middle form fits
- `fromJsonSynced()`: Factory constructor with explicit sync state control

**Hive Integration:**
- Type adapters defined with annotations (typeId: 0 PosterRequest, 1 RequestStatus, 2 ReviewItem, 3 ReviewKind, 4 RequestSource)
- Run `flutter pub run build_runner build` to generate adapter code
- Box key uses `uniqueId` field for fast lookups

### Two-Role Architecture

**Front Desk (BLE Client):**
- Submits poster requests
- Displays delivery audit sorted by poster number
- Maintains local state with Hive persistence

**Back Office (BLE Server):**
- Receives requests
- Displays live queue sorted by timestamp
- Marks requests as fulfilled
- Acts as source of truth

### BLE Communication Protocol

**Service UUID:** `0000A000-0000-1000-8000-00805F9B34FB`

**Three Characteristics:**

1. **Request Characteristic (A)** - `0000A001-...`
   - Front Desk → Back Office
   - Write With Response (for reliability)
   - Payload: `{uniqueId, posterNumber, timestampSent}`

2. **Queue Status Characteristic (B)** - `0000A002-...`
   - Back Office → Front Desk
   - Indicate (with acknowledgment)
   - Payload: `{uniqueId, status, timestampPulled, posterNumber, timestampSent}` (about 192 bytes for a realistic record). The poster number and time sent let the Front Desk record a release it never sent (a scan on the Back Office) in its delivered audit.
   - Three forms, the largest that fits the limit the client reported is sent (`BleServerService.statusPayloadBytes`; no limit known means the full form). An indication cannot be split, and an Apple central picks its own MTU (185 gives a 182-byte limit).
   - Middle form: `{uniqueId, status, timestampPulled, posterNumber}` (about 147 bytes). The Front Desk still records a release it never sent, with `timestampPulled` as the time sent.
   - Short form: `{uniqueId, status, timestampPulled}` (about 119 bytes), when the middle form does not fit either. A release the Front Desk never sent then reaches it through Characteristic C on the next reconnect.
   - The limit comes from the `ble_peripheral` MTU callback: minus 3 on Android (it reports the ATT MTU), as is on iOS and macOS (it reports `maximumUpdateValueLength`). The limit is kept per device and the smallest applies; a device's limit is removed when it disconnects or unsubscribes from B. Characteristics are matched with `BleServerService.sameUuid` (case ignored, a short id such as `A002` expanded to the full base UUID).
   - Badge text, order ID and title are never sent.
   - Sent only to a subscriber. The Back Office keeps the devices subscribed to B (`BleServerService.hasStatusSubscriber`; subscribe adds, unsubscribe or disconnect removes, a disconnect with an empty id clears all; Bluetooth not powered on (`setBleStateChangeCallback`, since CoreBluetooth sends no unsubscribe when the Back Office radio turns off), `stopAdvertising` and `dispose` clear all, Bluetooth off also the payload limits). A device that writes to A or C without being subscribed to B is logged once (likely a hot restart). With none, `sendStatusUpdate` throws `NoStatusSubscriberException` and sends nothing (the plugin's update is a silent success with no subscriber, and an Apple Back Office's connected flag, set by the first write, is never cleared). The update stays `isSynced: false`. Each subscription to B calls `onStatusSubscribed`, which starts the Back Office handshake (`BleInitializer.handshakeOnStatusSubscribe`, `SyncService.handshakeForSubscriber`); its Step 2 sends what is waiting. The plugin call is behind the constructor's `updateCharacteristic` seam.
   - Delivery is not confirmed. `ble_peripheral` 2.4.0 has no flow control (Android posts each notification without waiting for the last to be sent; Apple ignores the false `updateValue` returns when its queue is full), so a burst can lose updates silently. "Synced" on the Back Office means the update was handed to the platform for a subscribed Front Desk. Every send on B, live or Step 2, starts at least `statusUpdatePacing` (150 ms) after the previous one started (one shared gate); the Step 3 read at every Front Desk reconnect is what guarantees the Front Desk ends with every release.

3. **Full Queue Sync Characteristic (C)** - `0000A003-...`
   - Back Office → Front Desk, read in pages (`lib/services/full_queue_pages.dart`); properties Write (with response) and Read
   - Page request (Front Desk writes): `{"after": "<uniqueId>"}`, an empty string for the first page, then the last uniqueId received. The Back Office keeps it as that device's cursor; a read with no request gets the first page. Handled at once, not through the one-second write buffer of A. At MTU 23 a request arrives as a long write; `FullQueuePageServer.handleWrite` joins the parts by offset (offset 0 starts again; refused, with the request dropped: a part at the wrong offset, a part past 512 bytes, and a whole malformed request, one at offset 0 that does not parse but ends in `}`) and the cursor is set while the joined parts parse, cleared while they do not. A part taken is answered with success echoing its value and offset (an Android Prepare Write Response must repeat the part). A page request at MTU 23 is not supported on an Android Back Office: `ble_peripheral` 2.4.0 has no Execute Write handler there, so a long write never finishes (a request on A at MTU 23 needs a long write too)
   - Page (Front Desk reads): `{"items": [[uniqueId, posterNumber, timestampSent, timestampPulled or null, status], ...], "more": true|false}`. Records are every active and fulfilled request, one per uniqueId (fulfilled wins), in uniqueId order (plain string compare), as many as fit the device's page budget (its reported payload limit, 182 when none, at most 509), always at least one. At MTU 185 that is one realistic record per page; at 512, three or four
   - The Front Desk repeats request and read until `"more": false`; a page with no items that says more, or a uniqueId not past the one before it, fails the read. A failed read fails Step 3 and saves nothing
   - A page longer than one read response is read in parts: a read at offset 0 snapshots the page for that device (`LongReadSnapshots`), later offsets are served from it (`FullQueuePageServer.handleRead`, which `_handleReadRequest` calls). Cursor, request parts and snapshot are dropped on disconnect. A read past the end gets an empty success (`ble_peripheral` 2.4.0 ignores `status` on read replies and turns a null result into a `0x00` success)

### Persistence Strategy

**Technology:** Hive (local NoSQL database)

**Hive Boxes:**
- `active_queue` - Back Office queue of received, not yet fulfilled requests (survives restart)
- `fulfilled_requests` - Back Office fulfilled requests
- `needs_review` - Back Office problem scans for staff to review by hand
- `submitted_requests` - Front Desk submitted requests
- `delivered_audit` - Front Desk delivered audit (synced from Back Office)
- `app_preferences` - Theme and app settings

**Key Principles:**
- Write-immediately pattern - all state changes persisted BEFORE confirming to user
- `isSynced` flag tracks sync state (false = needs BLE transmission, true = synced)
- Type adapters generated with `flutter pub run build_runner build`
- ValueListenableBuilder for real-time UI updates

### Connection Loss & Re-sync Protocol

**On Disconnection:**
- Front Desk: Displays warning banner, caches new requests locally with `isSynced: false`
- Back Office: Displays warning banner, flags status updates with `isSynced: false`. "Disconnected" here means no Front Desk subscribed to B: a status update is marked synced only once it was handed to the platform for a subscriber (delivery not confirmed; see B above). With none, it is not sent (no retries), stays unsynced and shows in the unsynced count (`getUnsyncedFulfilledCount`, refreshed by the provider's listener on the `fulfilled_requests` box)

**Three-Step Reconnection Handshake:**
1. Front Desk pushes all unsynced requests
2. Back Office pushes all unsynced status updates
3. Front Desk reads full queue state for reconciliation

The Front Desk starts its handshake on connect; the Back Office starts its own when a Front Desk subscribes to B. Back Office Step 2 with no subscriber fails and marks nothing. A release the Front Desk missed reaches it once at the next reconnect: over B in Step 2, and in the Step 3 read (which serves every fulfilled record whatever its isSynced; the audit is saved by uniqueId). The passive waits (Front Desk before Step 3, Back Office before Step 2) are `handshakeStepWait`, 2 s.

Back Office details: a failed handshake started by a subscription is tried again `subscriberHandshakeRetryDelay` (5 s) later while a Front Desk is still subscribed, at most `subscriberHandshakeTries` (3) handshakes, stopping as soon as no one is subscribed. One such loop runs at a time; a subscription that comes while one runs joins it. A record is marked synced by reading it again and saving that copy, and only if it is still in `fulfilled_requests`, so one cleared (Clear All) while its update was being sent stays gone. Step 2 checks each record again just before its send and skips one cleared or already synced. `SyncService` keeps each status send in flight (its send and mark) by uniqueId: Step 2 waits for a live one and then checks the record again, so a live send that failed is sent by Step 2; a live send of a record Step 2 is sending is not made.

One handshake runs at a time (`SyncService.executeReconnectionHandshake`): a call while one runs waits for it, then runs its own. At most one waits; a further call joins the waiting one. A waiting handshake waits at most 10 minutes (`handshakeWaitLimit`) for the running one, then runs anyway.

### Data Architecture Decisions

**Field Naming Convention:**
The PosterRequest model uses field names that align with the Data Structure Specification rather than typical Dart conventions (e.g., `uniqueId` instead of `id`, `timestampPulled` instead of `timestampFulfilled`). This decision prioritizes:
- Consistency with BLE protocol specification
- Cross-platform data interchange clarity
- Alignment with product requirements documentation

**JSON Serialization Approach:**
- Manual serialization (no json_serializable or freezed) for maximum control over BLE payload format
- DateTime objects serialized to ISO 8601 strings for standard compliance
- `isSynced`, `releasedToBadge`, `orderId`, `posterTitle` and `source` intentionally excluded from JSON (local-only fields)
- Specialized methods (`toRequestCharacteristicJson`, `toQueueStatusJson`, `toQueueStatusMediumJson`, `toQueueStatusShortJson`) for BLE characteristics

**Hive Type Adapter Strategy:**
- Annotations-based approach using hive_generator for compile-time safety
- Type IDs: 0 (PosterRequest), 1 (RequestStatus), 2 (ReviewItem), 3 (ReviewKind), 4 (RequestSource)
- Generate adapters with: `flutter pub run build_runner build`
- Required before first app run after cloning repository

**Mock Data Design:**
- Static mock data in `lib/models/mock_data.dart` for UI development
- Provides pre-sorted views matching screen requirements (liveQueue, deliveredAudit, fulfilledLog)
- Includes offline scenario data for testing sync logic
- Can generate batches for stress testing

## Project Documentation

Product and technical documentation is in `docs/`:
- **docs/PRD.md**: Product requirements overview
- **docs/TAD.md**: Technical architecture overview

Critical design specifications are in `docs/specs/`:

- **Product Requirements Document (PRD) - Poster Runner.md**: Feature requirements and user roles
- **BLE GATT Architecture Design.md**: BLE protocol specification
- **Data Structure Specification.md**: `PosterRequest` object definition
- **Local Persistence Specification.md**: Hive storage patterns
- **Synchronization Protocol and Error Handling.md**: Reconnection logic
- **project-theme.md**: Complete Flutter theme specification (colors, typography, spacing)
- **Front Desk UX Design Document.md**: Front Desk UI specifications with ASCII mockups
- **Back Office UX Design Document.md**: Back Office UI specifications with ASCII mockups

## UI Development Guidelines

### Theme Implementation

All UI components MUST reference `docs/specs/project-theme.md` for:
- Color palette (light/dark themes)
- Typography (Inter font family)
- Spacing (8dp grid system)
- Touch targets (56dp minimum)
- Component shapes (8dp border radius)
- Animation durations (150ms/300ms)

### Status Color Convention

**Light Theme:**
- SENT: `#0277BD` (Info Blue)
- PENDING: `#F57C00` (Warning Amber)
- FULFILLED: `#2E7D32` (Success Green)

**Dark Theme:** See project-theme.md for adjusted variants

### Sorting Requirements

**CRITICAL:** Sorting logic determines user workflow

- **Queue Screen:** Sort by `timestampSent` (chronological, oldest first)
- **Delivered Audit Screen:** Sort by `posterNumber` (alphanumeric ascending)

## Barcode Scanning (Back Office)

A runner releases a poster with two scans from an HID barcode scanner paired to the Back Office device: the recipient's badge, then the poster. Code is in `lib/scanner/`; the plan is `docs/plans/scan-to-release.md`.

- `ScanKeyboardCapture` is registered with `HardwareKeyboard` by `BackOfficeHome`. It observes key events and never consumes them. A scan is at least 3 characters, at most 300 ms between keys (`kScanMaxInterKeyGap`; the Eyoyo over Bluetooth sends keys about 100 to 175 ms apart, so fast typing ended by Enter can pass for a scan: typed text is taken as a badge and can replace a waiting badge or receive the next poster; accepted, plan decision 7), ended by Enter. Enter is held: a key stamped within the gap after it continues the same scan with a newline (multi-line badges such as a vCard arrive as one scan), judged by event timestamps; the hold timer (`kScanEnterHoldSlack` times the gap) only emits when no further key arrives.
- `PosterBarcodeParser` decides poster or badge. Format for now: `OrderNumber_PosterNumber`, split at the first underscore (e.g. `006RSNA26_T5B-SPCA-9`). A poster scan is one line with no whitespace, both parts non-empty, and no `/`, `:` or `@` in either part; anything else is a badge. `splitAtPosterLines` splits one scan at every line that is a poster barcode, so a badge and a poster typed in one stream (a Bluetooth scanner still typing the badge when the poster is scanned) are handled as badge then poster; no vCard line parses as a poster.
- `ScanReleaseController` holds the badge-then-poster state. A badge waits 60 seconds (`kBadgeTimeout`); a second badge replaces it. One poster scan releases every pending request with that poster number (when the scan carries an order number, a request with that order ID must also have that poster number; requests with a different order ID never match), each with its own record and the badge. A poster with no badge, a re-scan of a released poster, and a timed-out badge go to the needs-review list; so does a badge still waiting when Back Office closes.
- PULL works with or without a badge. Without one, the record carries `kPullNoBadgeMessage` as its badge text. PULL also releases every other pending request with the same poster number. A PULL on a row that is no longer queued (a double tap, or a scan got there first) does nothing.
- The Back Office app bar shows the needs-review count; tapping it opens `ReviewListScreen`.
- The Delivered log (`FulfilledLogScreen`, rows from `DeliveredLogRow`) shows under each poster the recipient (badge text collapsed to one line with an ellipsis, or `kPullNoBadgeMessage`; no line when there is no badge text) and "Order X - Title" where known. Search (`fulfilledRecordMatches`) matches poster number, badge text, title and order ID, case-insensitively, query trimmed; the fixed `kPullNoBadgeMessage` is not matched as badge text. Clear All also clears the review list (`clearAllFulfilledRequests`: the review list first, the fulfilled records only if that succeeded); its dialog names both with counts, and the review count returns to zero.

## BLE Communication (Phase 5 - COMPLETE)

BLE services are initialized via `BleInitializer` when user selects their role:
- `BleInitializer.initializeForFrontDesk(context)` - Creates GATT Client, connects to Back Office
- `BleInitializer.initializeForBackOffice(context)` - Creates GATT Server, starts advertising

**Verified Functionality (tested on real devices):**
- Front Desk → Back Office: Request submission via BLE
- Back Office → Front Desk: Status updates via BLE notifications
- Automatic connection, service discovery, MTU negotiation (512 bytes)
- Three-step reconnection handshake with retry logic
- Full bidirectional sync with persistence integration

## Current Project Structure

```
app/lib/
├── main.dart                          # App entry point (Hive initialization)
├── models/
│   ├── poster_request.dart            # PosterRequest data model (Complete)
│   ├── poster_request.g.dart          # Generated Hive adapters (Complete)
│   ├── review_item.dart               # Needs-review item model (local only)
│   ├── review_item.g.dart             # Generated Hive adapters
│   └── mock_data.dart                 # Mock data generator (Complete)
├── theme/
│   └── app_theme.dart                 # Theme configuration (Complete)
├── widgets/
│   ├── status_badge.dart              # Status indicator widget (Complete)
│   ├── request_list_item.dart         # List item widget (Complete)
│   ├── search_bar_widget.dart         # Search input widget (Complete)
│   ├── poster_entry_keypad.dart       # Custom keypad for poster number entry (Complete with customization)
│   ├── sync_badge.dart                # Offline queue badge indicator (Complete)
│   ├── review_count_badge.dart        # Needs-review count in the Back Office app bar
│   ├── scan_outcome_snack_bar.dart    # Short SnackBar for each scan or PULL
│   ├── delivered_log_row.dart         # Back Office Delivered log row: times, recipient, order and title
│   └── customize_keypad_dialog.dart   # Dialog for customizing A, B, C, D button labels (Complete)
├── providers/
│   ├── theme_provider.dart            # Theme management (Phase 3)
│   ├── keypad_customization_provider.dart # A, B, C, D button customization (Phase 6)
│   ├── ble_connection_provider.dart   # BLE connection state (Phase 4 - integrated with BLE)
│   ├── front_desk_provider.dart       # Front Desk data & ops (Phase 4 - BLE integrated)
│   └── back_office_provider.dart      # Back Office data & ops (Phase 4 - BLE integrated)
├── scanner/
│   ├── poster_barcode_parser.dart     # Poster barcode vs badge (OrderNumber_PosterNumber)
│   ├── scan_keyboard_capture.dart     # HID scanner key events to scans (timing guard)
│   ├── scan_release_controller.dart   # Badge-then-poster state, 60 s badge timeout
│   └── scan_release_target.dart       # Interface BackOfficeProvider implements
├── screens/
│   ├── role_selection_screen.dart     # Role selection (Complete)
│   ├── front_desk/
│   │   ├── front_desk_home.dart       # Navigation wrapper (Complete)
│   │   ├── request_entry_screen.dart  # Request entry (Complete with BLE)
│   │   └── delivered_audit_screen.dart # Audit log (Complete with BLE)
│   └── back_office/
│       ├── back_office_home.dart      # Navigation wrapper (Complete)
│       ├── live_queue_screen.dart     # Live queue, waiting-badge banner (Complete with BLE)
│       ├── fulfilled_log_screen.dart  # Delivered log: search, Clear All with the review list (Complete with BLE)
│       └── review_list_screen.dart    # Needs-review list (view, delete, clear all)
└── services/
    ├── persistence_service.dart       # Hive storage (Complete)
    ├── ble_service.dart               # BLE GATT Client - Front Desk (Phase 4)
    ├── ble_server_service.dart        # BLE GATT Server - Back Office (Phase 4)
    ├── full_queue_pages.dart          # Characteristic C paged read, both ends (no plugin code)
    ├── sync_service.dart              # Sync orchestration (Phase 4)
    └── ble_initializer.dart           # Role-based BLE setup (Phase 4)
```

## Available Claude Code Agents

This project has specialized agents configured in `.claude/agents/` to help with specific development tasks:

### flutter-ui-builder
**Purpose:** Create, modify, or refactor Flutter widgets and UI components based on UX specifications.

**When to use:**
- Implementing screens from UX Design Documents
- Creating custom widgets, layouts, animations
- Updating UI to match design mockups
- Building theme-compliant components

**What it does:**
- Reads UX specs and project-theme.md
- Creates widgets with proper theming
- Uses placeholder data when business logic doesn't exist
- Maintains separation between UI and business logic
- Adds TODO comments for integration points

**What it does NOT do:**
- Business logic or state management
- API integrations or BLE communication
- Database operations or persistence
- Application architecture decisions

**Example usage:**
```
"Use flutter-ui-builder to implement the settings screen from the UX spec"
"Update the request list item widget to match the new design"
```

### flutter-data-architect
**Purpose:** Create, modify, or refactor data models, DTOs, serialization logic, and data transformation utilities.

**When to use:**
- Creating data classes and models
- Building JSON serialization/deserialization
- Designing data transformation pipelines
- Creating extension methods for data manipulation
- Setting up freezed or json_serializable configurations

**What it does:**
- Creates data models from API specifications
- Implements serialization methods
- Builds data validators and parsers
- Defines enums and type definitions
- Creates mapper functions between data formats

**What it does NOT do:**
- Business logic or state management
- UI components or widgets
- Database/local storage implementation (use persistence layer instead)
- API client or networking code
- Navigation or routing logic

**Example usage:**
```
"Use flutter-data-architect to create models for the BLE message payloads"
"Create serialization methods for PosterRequest to/from JSON"
```

### theme-architect
**Purpose:** Create comprehensive theme templates (internal use only).

**When to use:**
- Only invoked via `/createThemeTemplate` slash command
- Do NOT invoke directly

**Note:** The theme has already been created in `docs/specs/project-theme.md` and implemented in `app/lib/theme/app_theme.dart`.

### flutter-ble-engineer
**Purpose:** Implement, modify, or debug BLE GATT communication for Flutter applications.

**When to use:**
- Implementing GATT Client/Server services
- Managing BLE connection state and reconnection
- Implementing sync protocols for bidirectional data exchange
- Handling MTU negotiation and payload chunking
- Debugging BLE communication issues

**What it does:**
- Creates BLE client services (flutter_reactive_ble)
- Creates BLE server services (ble_peripheral)
- Implements characteristic operations (read, write, indicate)
- Handles retry logic and error recovery
- Manages connection state and reconnection

**What it does NOT do:**
- UI components or widgets
- Data model creation
- Persistence logic
- State management unrelated to BLE

**Example usage:**
```
"Use flutter-ble-engineer to implement the status indication characteristic"
"Fix the reconnection handshake after connection loss"
```

### flutter-test-engineer
**Purpose:** Write, fix, or improve tests for Flutter applications.

**When to use:**
- Writing unit tests for models, services, providers
- Creating widget tests for UI components
- Implementing integration tests for end-to-end flows
- Fixing broken or flaky tests
- Setting up test fixtures and mocks

**What it does:**
- Creates comprehensive test suites
- Sets up proper mocking (Hive, BLE, platform channels)
- Implements test fixtures and helpers
- Follows arrange-act-assert pattern
- Tests edge cases and error conditions

**What it does NOT do:**
- Production code implementation
- UI design or UX decisions
- Architecture decisions

**Example usage:**
```
"Use flutter-test-engineer to create unit tests for PosterRequest serialization"
"Fix the widget_test.dart LateInitializationError"
```

### flutter-state-engineer
**Purpose:** Design and implement state management using Provider and ChangeNotifier patterns.

**When to use:**
- Creating ChangeNotifier classes for reactive state
- Orchestrating state between multiple providers
- Optimizing rebuilds with Selector and Consumer
- Connecting providers to services
- Handling complex state transitions

**What it does:**
- Designs provider architecture
- Implements proper notifyListeners patterns
- Creates ProxyProvider dependencies
- Optimizes rebuild performance
- Handles dispose and cleanup

**What it does NOT do:**
- UI components or widgets
- Data model creation
- Persistence implementation
- BLE communication

**Example usage:**
```
"Use flutter-state-engineer to create a SettingsProvider"
"Optimize the FrontDeskProvider to reduce rebuilds"
```

### flutter-persistence-architect
**Purpose:** Design and implement local data persistence using Hive.

**When to use:**
- Designing Hive box schemas
- Creating type adapters for custom objects
- Implementing write-immediately patterns
- Handling data migration between versions
- Optimizing storage queries

**What it does:**
- Designs box organization and schemas
- Implements PersistenceService methods
- Creates backup/restore mechanisms
- Handles data integrity patterns
- Optimizes query performance

**What it does NOT do:**
- Data model creation (use flutter-data-architect)
- UI components
- State management
- Network operations

**Example usage:**
```
"Use flutter-persistence-architect to add a new preferences box"
"Implement data migration for the new field"
```

### technical-writer
**Purpose:** Create user-facing documentation, guides, and troubleshooting content.

**When to use:**
- Writing user guides and tutorials
- Creating troubleshooting documentation
- Maintaining README files
- Writing release notes
- Creating in-app help content

**What it does:**
- Writes clear, user-friendly documentation
- Creates step-by-step guides
- Documents common issues and solutions
- Maintains consistent terminology
- Includes screenshot placeholders

**What it does NOT do:**
- Code implementation
- API or technical specifications
- Architecture decisions
- Internal developer documentation

**Example usage:**
```
"Use technical-writer to create a Front Desk user guide"
"Create troubleshooting docs for BLE connection issues"
```

### platform-researcher
**Purpose:** Research platform compatibility, limitations, and implementation strategies.

**When to use:**
- Researching platform-specific capabilities
- Analyzing Flutter package support
- Documenting permission requirements
- Creating feasibility reports
- Identifying platform workarounds

**What it does:**
- Researches official platform documentation
- Analyzes package compatibility
- Documents platform-specific requirements
- Creates feasibility reports
- Identifies risks and mitigations

**What it does NOT do:**
- Implement platform-specific code
- Make final architectural decisions
- Write production code

**Example usage:**
```
"Use platform-researcher to analyze Windows BLE support"
"Research macOS permission requirements for Bluetooth"
```

## Code Organization Principles

### Separation of Concerns

**UI Layer (Widgets):** ✅ FULLY IMPLEMENTED
- Only presentation and local UI state (e.g., animations, focus)
- Accept data via parameters, actions via callbacks
- NO business logic, NO API calls, NO persistence
- All screens have TODO comments indicating integration points
- **Use `flutter-ui-builder` agent for UI work**

**Data Layer (Models & Serialization):** ✅ FULLY IMPLEMENTED
- `PosterRequest` model complete with its 6 core fields plus 4 local-only release fields
- Full JSON serialization (toJson/fromJson) implemented
- Specialized BLE serialization methods (toRequestCharacteristicJson, toQueueStatusJson, toQueueStatusMediumJson, toQueueStatusShortJson)
- Hive type adapter annotations in place (requires code generation)
- RequestStatus enum with extensions
- Comprehensive mock data generator
- **Use `flutter-data-architect` agent for data model work**

**State Management Layer:** ✅ FULLY IMPLEMENTED (Phase 3)
- ✅ Provider package integrated
- ✅ ThemeProvider for theme management
- ✅ KeypadCustomizationProvider for A, B, C, D button customization
- ✅ BleConnectionProvider for connection state
- ✅ FrontDeskProvider for Front Desk operations
- ✅ BackOfficeProvider for Back Office operations
- ✅ All screens use Consumer pattern
- ✅ MultiProvider setup in main.dart
- ✅ Clean separation: UI ← Providers ← PersistenceService ← Hive

**Business Logic Layer:** ✅ FULLY IMPLEMENTED (Phase 5)
- ✅ Request submission validation (in FrontDeskProvider)
- ✅ Request fulfillment logic (in BackOfficeProvider)
- ✅ Error handling for persistence operations
- ✅ BLE communication implemented and tested
- ✅ Sync orchestration implemented and tested
- ✅ Three-step reconnection handshake working
- ✅ Offline-first architecture with sync queuing

**Persistence Layer:** ✅ FULLY IMPLEMENTED
- ✅ Hive database initialized in main.dart
- ✅ PersistenceService class complete for both roles
- ✅ Back office fulfilled requests persist to Hive
- ✅ Front desk submitted requests persist to Hive
- ✅ Front desk delivered audit persists to Hive
- ✅ Real-time UI updates via Provider and Hive listeners
- ✅ Write-immediately pattern for data safety

### When Building UI Components

1. Read the corresponding UX Design Document for ASCII mockups
2. Reference project-theme.md for all styling values
3. Create widgets with data and callback parameters
4. Use placeholder content if data models don't exist yet
5. Add TODO comments indicating where business logic should connect

## Testing Considerations

### Current Test Coverage

**Implemented Tests:**
- `test/widget_test.dart` - Smoke test verifying app launches with role selection
- `test/providers/back_office_provider_test.dart` - Back Office active queue persistence across restarts; Clear All group (delivered records and review list cleared together)
- `test/providers/release_path_test.dart` - Shared release step (PULL and scan), queue matching, earlier releases, needs-review list, badge text kept off BLE
- `test/models/poster_request_test.dart` - Wire-format key sets, value semantics, Hive round trips (PosterRequest, ReviewItem)
- `test/helpers/hive_test_helper.dart` - Hive in a temporary directory, with restart
- `test/scanner/poster_barcode_parser_test.dart` - Poster barcode format, the badge guards, and splitting a scan at poster lines
- `test/scanner/scan_keyboard_capture_test.dart` - Scanner timing with timed key events, the recorded Eyoyo timings, and human typing at 80 to 250 ms (taken as a scan: the known cost of 300 ms)
- `test/scanner/scan_release_controller_test.dart` - Every badge-then-poster transition, PULL, and the 60 s timeout (fake_async)
- `test/services/full_queue_pages_test.dart` - Characteristic C paging: page budget, request and page format, cursors per device, dedupe, 550 records read whole at MTU 185, 512 and 23 through a stand-in radio, page requests written in parts (long writes) joined by offset, requests refused (malformed, over 512 bytes) or cleared, reads at every kind of offset (`bytesFromOffset`, `handleRead`), a drop mid-read, short lists, loop guards
- `test/providers/full_queue_paged_sync_test.dart` - Paged read with real Back Office and Front Desk providers: releases between pages, a drop mid-read through SyncService (nothing saved), handshake order, two overlapping handshakes run one after the other, three make two runs (at most one waits), a hung handshake overtaken at the wait limit
- `test/helpers/full_queue_radio.dart` - Stand-in radio (ATT write, long write in parts of MTU minus 5, read and Read Blob at a given MTU; no Prepare Write Response or Execute Write) and realistic record factory
- `test/screens/back_office/back_office_scanning_test.dart` - Back Office widget tests: PULL, waiting banner, review count, review list
- `test/widgets/delivered_log_row_test.dart` - Delivered log row: badge text on one line, order and title line, PULL message, no recipient line without badge text
- `test/screens/back_office/fulfilled_log_search_test.dart` - Delivered log search fields and the Clear All confirmation text
- `test/screens/back_office/delivered_log_screen_test.dart` - Delivered log widget tests: recipient lines, search by badge, Clear All emptying the log and the review count
- `test/services/ble_server_service_test.dart` - Characteristic B status payload size, the middle and short forms, the MTU limit per platform and per device (smallest applies), UUID matching, the per-device Characteristic C read snapshot (page requests, pages and reads at an offset are in full_queue_pages_test.dart), "advertising already started" taken as advertising (the plugin stood in for), and the subscribers to B (subscribe, unsubscribe, disconnect, short UUID, other characteristics ignored, Bluetooth off and stopping advertising clear them; a send with none throws and reaches no plugin)
- `test/providers/refused_status_updates_test.dart` - Releases made while status updates were refused reach the Front Desk at the next reconnect (Step 2 push, or the Step 3 paged read)
- `test/providers/unsynced_without_client_test.dart` - Releases with no Front Desk subscribed to B (none connected, or connected and not subscribed, or after an unsubscribe or disconnect) stay unsynced and are sent over B once when one subscribes; a full reconnect (Step 2 over B, Step 3 over C) leaves one record; a record an older build marked synced but never sent arrives through Step 3 only; the provider notifies when Step 2 marks records synced; Step 2 sends are paced; a record cleared while it is sent (Step 2 or live) stays gone; a failed subscriber handshake is retried (succeeds once, stops after three, stops when no one is subscribed), and two subscriptions share one retry loop; a live send and Step 2 never send one record twice, and a live send that fails while Step 2 waits for it is sent by Step 2; a live send right after a Step 2 send is paced
- `test/services/sync_service_subscriber_handshake_test.dart` - A subscriber handshake that meets an error completes with false, not an error (nothing awaits it), and the next one starts afresh
- `test/providers/front_desk_status_update_test.dart` - Front Desk status updates, including releases it never sent and de-duplication with the full-sync read

**Test Coverage:** Low - models, Back Office provider, persistence, scanning, Front Desk status updates and the status payload size; no tests against a BLE device yet

### Critical Test Scenarios (To Be Implemented)

**Unit Tests Needed:**
1. **PosterRequest Serialization:** Test toJson/fromJson round-trip accuracy
2. **BLE Characteristic Serialization:** Test toRequestCharacteristicJson and toQueueStatusJson
3. **RequestStatus Extensions:** Test label and icon getters
4. **Mock Data Integrity:** Test filtering and sorting functions

**Widget Tests Needed:**
5. **StatusBadge:** Test color coding for each status type
6. **RequestListItem:** Test data display and fulfilled styling
7. **Screen Rendering:** Test each of the 7 screens renders correctly with mock data
8. **Search Functionality:** Test filtering in audit/log screens

**Integration Tests Needed:**
9. **Offline Request Creation:** Front Desk creates requests while disconnected
10. **Reconnection Sync:** Three-step handshake completes successfully
11. **Status Update During Disconnect:** Back Office marks fulfilled while Front Desk offline
12. **Duplicate Request Handling:** Reject requests with duplicate `uniqueId`
13. **BLE Timeout/Retry:** Handle Write/Indicate timeouts with 3-attempt retry logic
14. **Hive Persistence:** Test data survives app restart
15. **Concurrent Updates:** Test race conditions during sync

## Platform Notes

**Supported Platforms:**
- iOS 13.0+ (iPhone, iPad)
- Android 5.0+ (API 21+, with full BLE support on API 31+)
- macOS 10.15+ (Catalina or later)

**Platform-Specific Behavior:**
- **macOS:** Cannot change advertised BLE device name programmatically. Always advertises with system device name (e.g., "Alice's MacBook Pro"). Device discovery uses service UUID matching instead of name matching for cross-platform compatibility.
- **Android/iOS:** Can set custom advertised name ("PosterRunner-BO"), but UUID matching is used for consistency.

**Minimum Dart SDK:** 3.9.2
**Flutter Version:** 3.35.5 (Stable channel)
**Material Design:** Uses Material 3 (`useMaterial3: true`)

## Common Gotchas

1. **BLE Roles Are Fixed:** Back Office is ALWAYS the GATT Server, Front Desk is ALWAYS the Client
2. **Status Updates Are Unidirectional:** Only Back Office can mark requests as PULLED
3. **Timestamp Sorting Is Critical:** Queue MUST be chronological for fair processing
4. **isSynced Flag Drives Sync:** Always check/update this flag for offline scenarios
5. **MTU Negotiation Required:** Default 20-byte MTU is too small for JSON payloads, must request 512 bytes
6. **Service Discovery Timing:** Must wait 2+ seconds after connection before subscribing to characteristics
7. **CCCD Auto-Added:** ble_peripheral automatically adds CCCD descriptors for notify/indicate properties
8. **Payload Buffering:** BLE server buffers writes with 1-second timer to handle fragmented messages
9. **Advertising Already Started:** the native peripheral outlives a hot restart, and a second start fails with "Advertising has already started." (Android: "Already started"). `BleServerService` then asks the platform (`BlePeripheral.isAdvertising`) and counts as advertising if it says so. Only a failed start asks (Android's answer is a cached flag), and an answer that arrives after a newer report or a stop is ignored
10. **Hot Restart Forgets the Subscriber:** the native peripheral and the Front Desk's subscription to B survive a hot restart, but the Back Office's subscriber set starts empty. Until the Front Desk reconnects, releases stay unsynced and are not sent live; they reach the Front Desk through Step 3 at its next reconnect. Debug builds only (a full restart drops the connection); no workaround by design
11. **Connected Is Not Subscribed:** a Back Office status update goes out only to a client subscribed to B (`hasStatusSubscriber`), never on `isClientConnected`: with no subscriber the plugin's update succeeds silently on both platforms, and on Apple the connected flag (set by the first write, no connection callback) is never cleared

## Design Philosophy

Poster Runner prioritizes **operational efficiency over aesthetic decoration**:
- Fast, minimal data entry
- Clear visual hierarchy for status differentiation
- Large touch targets for event environments
- Offline-first with automatic sync
- Reliability and data integrity above all
- After making any code or specification changes, ALWAYS check to see if the README.md and CLAUDE.md files need to be updates and make those updates.
- I do not like emojis. Do not use emojis unless specifically asked to do so for that specific purpose

## Quick Command Reference

### Project Management (CCPM)

**Epic & Task Management:**
```bash
/pm-epic-breakdown          # Break down PRD into epics and tasks
/pm-task-create "..."       # Create new task with parent and priority
/pm-issue-start <number>    # Start work (creates feature branch/worktree)
/pm-issue-sync <number>     # Sync progress to GitHub
```

**Status & Dashboard:**
```bash
/pm-dashboard               # Full project dashboard
/pm-status                  # Project status summary
/context-prime              # Load project context
```

### Flutter Development
```bash
flutter pub get             # Get dependencies
flutter run                 # Run on device
flutter test                # Run tests
flutter analyze             # Analyze code
flutter pub run build_runner build  # Generate Hive adapters
```

### Git Operations
```bash
git checkout -b feature/... # Create feature branch
git add && git commit       # Stage and commit
git push -u origin <branch> # Push to remote
gh pr create                # Create pull request
gh issue list               # List issues
```