# Plan: Scan to Release

**Status:** planned, not started. Written 2026-12-01 in a research session; no code written yet.
**Branch:** `feature/scan-to-release`
**This file is temporary.** Before the pull request merges, fold the decisions into the specs in `docs/specs/` and delete this file.

## Goal

Replace the Back Office PULL tap with two barcode scans, so that every poster leaving inventory records who received it.

A runner carries a handheld scanner paired to the Back Office device. For each poster released, the runner scans:

1. **The recipient's badge.** Any QR code or barcode. The raw text is stored as-is, with no lookup. The recipient can be the author or anyone collecting or hanging the poster for them. When there is no recipient badge (releasing to someone without one, or staff hanging the poster), staff scan their own badge. That records who authorized the release.
2. **The poster's 2D barcode.** It contains the poster order number, which includes the order ID, the poster title and the other order details. The format is not final yet.

The pair does what PULL does today: it marks the request fulfilled, moves it to the Delivered log, and syncs to Front Desk. It also stores the badge text and the order details.

Everything else stays: Front Desk, Back Office, the BLE protocol, the queue order, and the Delivered Audit.

## Release rules

- **Exactly two scans per release, badge then poster.** A badge counts for one poster only, and is cleared once that poster is released. Several posters for the same person need a badge scan before each one. This is deliberate: holding a badge across scans risks crediting a poster to the wrong person.
- **Two badges in a row:** the second replaces the first. That is how a runner corrects a wrong badge scan.
- **Waiting badge times out** after a short period (suggested 60 seconds; decide). A timed-out badge goes to the review list.
- **Poster in the queue:** run the existing PULL path, plus the new fields.
- **Poster not in the queue:** still create a released record in the Delivered log. Leaving inventory is what counts; the poster does not have to have come from Front Desk.
- **The runner usually cannot see the Back Office screen,** and an HID scanner only beeps to say it read something. So on-screen errors are not enough. Every problem scan goes to a **needs-review list** on Back Office, with a count badge:
  - a poster with no badge waiting (recorded with its scan time; **not** released),
  - a badge that timed out,
  - a poster that was already released.

  Review items are cleared by hand. A short SnackBar on Back Office is fine as an extra, for whoever is at the screen.

## Open decisions (settle before or at the start of the build)

1. **PULL button.** Recommended: keep it as the fallback for a poster barcode that will not scan, and have it also require a badge scan first. Then every release still has a badge. Alternative: remove it.
2. **Poster scanned again after release.** Recommended: put it on the review list, showing the earlier release time and badge. Alternative: record a second release.
3. **Badge timeout length.** Suggested 60 seconds.
4. **Duplicate poster numbers in the queue.** Nothing prevents two pending requests with the same poster number (`back_office_provider.dart:113` dedupes by uniqueId only). Recommended: match the oldest by `timestampSent`. Once the poster barcode carries an order ID, match on that wherever the request has one.
5. **Poster barcode format.** Not final. Keep the parser in one small class so the format can change without touching anything else. Badges and posters are told apart by format: anything that parses as a poster barcode is a poster, and everything else is a badge.

## Stages

Each stage ends green on `flutter analyze` and `flutter test`. Stage 0 is a prerequisite. Stages 1 and 2 probably fit in one implementation session.

### Stage 0: Persist the Back Office active queue (prerequisite)

Today `_activeQueue` lives only in memory and starts empty on every launch (`providers/back_office_provider.dart:32, 89-96`). Only fulfilled records are stored (`services/persistence_service.dart:29-38, 64`). Front Desk does not push again after a Back Office restart, because its requests are already `isSynced: true` (`services/sync_service.dart:211, 229-230`).

Without this stage, every scan after a Back Office restart becomes a "not in queue" release with a new uniqueId, and Front Desk keeps the original request as pending forever. The Local Persistence Specification §4 already expects the queue to be stored, so this is also a spec gap being closed.

- Add an `active_queue` Hive box. Write each incoming request (`handleIncomingRequest`, :104) before acknowledging it. Remove it on release. Load it in `initialize()`.
- Update `docs/specs/Local Persistence Specification.md`.

### Stage 1: Data model and a shared release path

- **`PosterRequest`** (`models/poster_request.dart`): add nullable Hive fields from index 6: `releasedToBadge` (raw string), `orderId`, `posterTitle`, and `source` (frontDesk or scan). Nullable fields are safe for existing boxes, because the adapter reads by field map (`poster_request.g.dart:15-26`). Then:
  - Regenerate the adapter with build_runner.
  - Update `copyWith` (:84-100), `==`/`hashCode` (:200-218) and `toString`.
  - Note that `copyWith` cannot set a field back to null.
- **Keep badge text off BLE.** Do not add `releasedToBadge` to `toJson`. Characteristic C sends the whole list (active plus all fulfilled) as one read (`ble_server_service.dart:257`). That is already near the 512-byte limit with only a handful of records, and per-record badge text would make it worse. Use a separate local-only serializer if one is needed, and check long-read/offset handling on C at the same time (a pre-existing risk).
- **Shared release step.** Split `fulfillRequest` (`back_office_provider.dart:137-170`) into a lookup step and a `release(record, badge, orderDetails)` step: save, send on B, remove from the queue, notify. PULL and the scanner both call `release`. A poster not in the queue gets a new record built with `uuid.v4()` (uuid is already a dependency; Back Office does not import it yet), `timestampSent` set to the scan time, and `source: scan`. The SnackBar stays in the screen layer.
- **Poster number normalization:** use `trim().toUpperCase()`, the same as Front Desk (`request_entry_screen.dart:56`, `front_desk_provider.dart:119`).
- **Needs-review box:** a new Hive box registered in `persistence_service.dart:54-66`. `saveFulfilledRequest` rejects anything that is not fulfilled, so review items need their own box and a small model: kind, raw scan text, time, and any earlier release.

### Stage 2: Scanner capture and the badge-then-poster state

- **Listener:** in `screens/back_office/back_office_home.dart`, register `HardwareKeyboard.instance.addHandler` in initState and remove it in dispose. This does not depend on focus, and the `IndexedStack` (:91-94) keeps both tabs mounted. Collect characters and end the scan on Enter. Add a per-character timing guard (start around 30-50 ms and tune on the real scanner), so a human typing is not taken as a scan.
- **Focus stealers:** the Delivered log search `TextField` (`fulfilled_log_screen.dart:273-277`) and dialogs. While a text field has focus, either ignore scanner input or route it to the listener. Decide which and test it.
- **Scanner state:** a small class, separate from the widget, so it can be unit tested: idle, then badge waiting, then the release or a review item. It includes the timeout.
- **Needs-review indicator:** a count badge, reusing `widgets/sync_badge.dart`, in the Live Queue header (`live_queue_screen.dart:85-103`) or on a bottom-nav item (`back_office_home.dart:98-109`). Plus a simple list to view and clear items.
- **Poster barcode parser:** one class with a placeholder format until the real one is settled.

### Stage 3: Front Desk and the Delivered log

- **Front Desk, released posters it never sent:**
  - Today `handleStatusUpdate` (`front_desk_provider.dart:174-208`) drops a status update for an unknown uniqueId (:185-188). The B payload has no `posterNumber` (`poster_request.dart:179-185`).
  - Add `posterNumber` and `timestampSent` to `toQueueStatusJson`, which adds about 40 bytes to a payload of about 120. Then create the delivered-audit record when the original request is missing.
  - The full-sync handshake (`sync_service.dart:342-372`) already saves unknown fulfilled items, so the two paths agree.
  - Update the BLE GATT Architecture Design and the Data Structure Specification.
- **Delivered log:**
  - Show the recipient (badge text, shortened) and the title.
  - Extend search (`fulfilled_log_screen.dart:41-56`) to badge text, title and order ID.
- **Clear All** (`back_office_provider.dart:195-205`) wipes fulfilled records, which also wipes "already released" detection. Decide whether Clear All also clears the review list, and say so in the confirmation dialog.

### Later, not in this plan

- CSV export of the release log (fits #32, request history).
- Wiping badge data after the event (badge text can be a full vCard with name, email and phone).
- Scanner feedback to the runner. Socket Mobile scanners let the app send its own good-or-bad beep, light or vibration (believed to be the "data confirmation" feature of their developer kit; verify first). Consider it only if a real event shows that review-list volume is a problem.

## Hardware test checklist (Eyoyo EY-015 or EY-017P, HID mode)

Run these on a real device early. They are where the unknowns are.

- [ ] Scanner and Back Office paired while Front Desk is connected over BLE: no lost requests, no dropped scanner characters.
- [ ] Range: scans arrive from the counter to the Back Office position, through the real walls and crowd.
- [ ] Out-of-range scans: does the scanner hold them and send them on reconnect, or are they lost? (Eyoyo's storage mode is undocumented.)
- [ ] First trigger press after sleep: does it only wake the scanner and lose the scan? If so, set the sleep timeout.
- [ ] iOS letter case: uppercase arriving as lowercase has been reported with HID scanners on iOS in Flutter.
- [ ] Non-ASCII titles in the poster barcode (accents, Greek letters): do they come through HID intact? If not, match on order ID and treat the scanned title as display only.
- [ ] Long badge payloads (a vCard of about 300 or more characters): do they arrive complete, and how fast?
- [ ] Back Office app in the background: the scans are lost. Confirm, and tell staff.
- [ ] Scanner settings to use: Enter suffix, and keyboard language matching the host.

## Testing

- Unit tests: the scanner state class (every transition, plus the timeout), the poster barcode parser, the release path for in-queue and not-in-queue posters, and the persisted queue surviving a restart.
- There are almost no tests today (`app/test/widget_test.dart` only). Add test setup for Hive as part of Stage 0.

## Sources

The research was done in-session on 2026-12-01. Summary:

- Eyoyo EY-015 and EY-017P support HID, SPP and BLE over Bluetooth, plus USB-C. HID mode pairs with iOS, Android and macOS. SPP does not work on iOS. The BLE GATT details are undocumented.
- Flutter capture: `HardwareKeyboard` with an Enter terminator. See https://www.boxhero.io/engineering/external-barcode-scanners-flutter for the iOS case issue.
- Socket Mobile: `capturesdk_flutter` (iOS and Android). See https://pub.dev/documentation/capturesdk_flutter/latest/
