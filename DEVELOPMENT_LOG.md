# NEXDROP — Development Log

## 2026-12-09 — v2.2.1 Auto-Join Compatibility Fix

### Completed
- **Root cause #1 (the real blocker)**: `ConnectivityManager.requestNetwork` threw `SecurityException: was not granted either of these permissions: CHANGE_NETWORK_STATE, WRITE_SETTINGS` on every Android 10+ device — the app never declared `CHANGE_NETWORK_STATE`, so auto-join could never even start the system Wi-Fi dialog. Added `CHANGE_NETWORK_STATE` (install-time normal permission) to the manifest.
- **Root cause #2 (compatibility)**: v2.2.0 pinned the receiver's Direct Hotspot to **5 GHz** on Android 13+. Senders whose radios are 2.4 GHz-only (or that couldn't match the 5 GHz AP) failed with `onUnavailable`. Receiver now starts the SoftAp on **2.4 GHz** (`SoftApConfiguration.setBand(1)`); OEM-restricted devices still fall back to default `startLocalOnlyHotspot`.
- **Richer join failures**: `joinReceiverWifi` now returns `{ok, reason}` (`permission`, `wifi_off`, `unsupported`, `unavailable`, `invalid`, `error`). The Kotlin side checks `WifiManager.isWifiEnabled` before requesting, denied permission is reported distinctly, and `requestNetwork` exceptions are logged under the `NEXDROP` tag.
- **Manual-join fallback**: when auto-join fails, the Send screen shows the hotspot SSID + password from the QR with "Copy password" and "Open Wi-Fi" actions. `SendProvider.joinManually()` opens Wi-Fi settings and polls `/api/status` for 90 s so the app connects by itself once the user joins. `PlatformBridge.openWifiSettings()` added (`Settings.ACTION_WIFI_SETTINGS`).
- **Race guard**: `SendProvider._connectEpoch` invalidates stale auto-join/manual polling loops when a new scan/disconnect happens.
- **Verification**: `flutter analyze` clean, 23/23 tests passing, release APK rebuilt as 2.2.1+5.
- **Emulator smoke test** (API 36.1, release APK): system Wi-Fi dialog now appears ("Searching for device…"); dismissing it fires `onUnavailable` and shows the "Could not join automatically" banner plus the manual panel (`Wi-Fi: NEXDROP_TEST • Password: …`, Copy password / Open Wi-Fi); Open Wi-Fi launches `WifiSettingsActivity` and the phase reads "Waiting for “NEXDROP_TEST” Wi-Fi…"; a reachable QR link (with credentials) still connects directly to the mock receiver without touching Wi-Fi.

## 2026-12-09 — v2.2.0 One-QR Auto-Join

### Completed
- **One QR for the whole app-to-app flow**: the Receive screen's primary QR now embeds the upload link plus the Direct Hotspot SSID/passphrase (`?token=…&ssid=…&pw=…`), so a single scan by the NEXDROP app is enough — no more "Join Wi-Fi QR → Device joined → Show Upload QR" two-step.
- **Sender auto-join (`MainActivity.kt`, `PlatformBridge`)**: new `joinReceiverWifi` / `leaveReceiverWifi` channel methods use `WifiNetworkSpecifier` (Android 10+) to join the receiver's hotspot, bind the app process to that network, and poll `/api/status` until the receiver answers (30 s window, system Wi-Fi prompt allowed via the existing Nearby-Wi-Fi permission flow). The binding is released on disconnect/dispose.
- **Connect progress UI**: the Send screen shows live phases ("Connecting to receiver…", "Joining “NEXDROP_XXXX”…", "Linked — connecting to receiver…").
- **Receive screen**: unified QR with caption "SCAN WITH THE NEXDROP APP — CONNECTS AUTOMATICALLY"; the iPhone no-app flow (Wi-Fi QR + Safari upload QR) moved into a collapsible "Using iPhone or no app?" section and kept fully functional with its own QR capture key.
- **Parsing/tests**: `ReceiverTarget` gains `wifiSsid` / `wifiPassphrase` / `hasWifiCredentials`; added unified-QR and plain-link parsing tests.
- **Verification**: `flutter analyze` clean, 23/23 tests passing, release APK rebuilt as 2.2.0+4.

## 2026-12-09 — v2.1.0 Premium Polish

### Completed
- **One-tap app-to-app flow**: scanning the receiver QR now auto-connects (token verified) and immediately opens the file picker when the list is empty — scan → pick files → send.
- **Scanner upgrade**: animated scan line, green detection flash with haptic feedback before returning, status pill ("QR detected — connecting…").
- **Connected card**: animated check-in, receiver device name, "Token verified • Direct Wi-Fi" line, per-file size limit, and a primary "Choose Files to Send" CTA.
- **Transfer aesthetics**: elapsed ETA next to live speed, elastic success animation with glow on completion, haptic cues on connect, mode switch, completion, and errors.
- **Branding**: removed "SHAREit Speed" wording — Direct Hotspot mode now reads "Direct Hotspot (NEXDROP Link)", with an Android hint under the receive QR ("NEXDROP → Send → Scan QR Code").
- **Verification**: `flutter analyze` clean, 21/21 tests passing, release APK rebuilt as 2.1.0+3.

## 2026-12-09 — Two-Way Transfer Upgrade (Android ⇄ iPhone, Android ⇄ Android)

### Completed
- **New Send experience (`lib/send/`, `lib/download_server/`)**:
  - `SenderClient` (`dart:io` `HttpClient`) speaks the receiver protocol natively: `/api/status`, `/api/transfer/request`, approval polling, resumable `/api/upload/chunk` with SHA-256 completion polling, and cancel. QR links are parsed and restricted to private/link-local IPv4 hosts.
  - `OutboxServer` turns the sender into a temporary, token-authenticated download server for Safari: inline mobile-first page, `Content-Disposition: attachment`, MIME types, HTTP Range (206), per-file byte progress, per-IP rate limiting, and expiring sessions (410).
  - `SendProvider` orchestrates both modes (files, connection, approval, progress/speed, cancel, outbox lifecycle, wakelock + foreground service).
  - Send UI with `SegmentedButton` mode switch, file picker, `mobile_scanner` QR scanner, manual link entry, upload progress, and outbox QR with live per-file download progress.
- **App shell**: 5-tab navigation (Home / Receive / Send / History / Settings), new Home Send hero card, platform-neutral copy (“Receive from any device”, “Send files anywhere”), updated splash/tagline/settings privacy text.
- **Android**: added `CAMERA` permission and (optional) camera features for QR scanning; `file_picker` 13.6 and `mobile_scanner` 7.5 integrated.
- **Tests**: added `outbox_server_test.dart` (auth, download page, full/Range streaming, expiry) and `sender_client_test.dart` (link parsing, approval + chunked upload + SHA-256 against the real receiver). Widget test updated for the new Send tab.
- **Verification**:
  - `flutter analyze --no-pub`: `No issues found!`
  - `flutter test --no-pub`: `21/21` passed.
  - `flutter build apk --release`: succeeded (`build/app/outputs/flutter-apk/app-release.apk`, ~82 MB).
- **Emulator smoke test** (Pixel/API 36.1, release APK):
  - Home shows “Receive from any device” + green “Send files anywhere” card; 5-tab nav.
  - Send tab: mode switch, SAF file picker, file list, outbox QR session (live URL/token, per-file progress, Stop Sharing restores idle).
  - Receive tab: Direct Hotspot / Same Wi-Fi, notification permission prompt, QR + token URL + session countdown, Stop Receiving.
  - No Flutter exceptions or app crashes in logcat.

- **Design decision**: no iOS app is required for any requested direction. Android → iPhone uses Safari downloads into the Files app; iOS → Android keeps the Safari upload page. iOS → iOS remains out of scope (would require an iOS build).

## 2026-12-08 — Persistent WebSocket Binary Streaming (`GET /api/ws`) & Deadlock Fix

### Completed
- **WebSocket Binary Transfer Engine (`LocalHttpServer`, `UploadCoordinator`, `assets/web/upload.js`)**:
  - Upgraded the primary iPhone Safari upload path from per-chunk HTTP XHR requests to a single persistent WebSocket binary stream (`GET /api/ws`) with 512 KB frames, `bufferedAmount <= 2 MB` backpressure control, 10-second `pingInterval` keepalive, screen Wake Lock (`navigator.wakeLock`), and automatic fallback to `fetch()` with `AbortController` timeouts + `/api/upload/stream`.
  - Fixed a self-referential `Future.whenComplete(() => _finalizingTasks.remove(taskKey))` deadlock in `UploadCoordinator` (where arrow return of `Future<void>?` caused `finalizeWsFile` to wait forever) by switching to block syntax so `ws` sends `{type: completed}` immediately upon SHA-256 verification and MediaStore save.
  - Added integration test `streams binary frames over WebSocket /api/ws and verifies SHA-256` in `test/local_server_upload_test.dart`.
- **Verification**:
  - `flutter analyze --no-pub`: `No issues found!`
  - `flutter test --no-pub`: `14/14` passed.
  - `flutter build apk --release`: Rebuilt `build/app/outputs/flutter-apk/app-release.apk` (`63,926,060` bytes / 61.0 MB).

## 2026-12-06 — Full Implementation, Verification & Release APK

### Completed
- **Environment**: Installed Flutter 3.50.1 (Dart 3.14.0) in `C:\flutter`, verified Android SDK (Platforms 33–37).
- **Android Native Layer (`android/`)**:
  - Added `NexdropForegroundService.kt` (`dataSync` foreground service with partial WakeLock & WifiLock).
  - Implemented `MainActivity.kt` MethodChannel (`com.nexdrop.nexdrop/platform`) for MediaStore (`Pictures/NEXDROP`, `Movies/NEXDROP`, `Downloads/NEXDROP`), optional Storage Access Framework (SAF) custom folder for Documents, `StatFs` storage queries, `FileProvider`/`ACTION_VIEW` file opening, Wi-Fi/hotspot IPv4 interface lookup, and Android 16/17 `ACCESS_LOCAL_NETWORK` permission check/request.
- **Dart Architecture (`lib/`)**:
  - Modular structure across `app`, `home`, `receiver`, `local_server`, `qr`, `upload`, `file_storage`, `security`, `history`, `settings`, `shared`.
  - Chunked streaming HTTP upload engine (`LocalHttpServer` + `UploadCoordinator`) bound strictly to the active Wi-Fi/hotspot interface, with 256-bit `Random.secure()` tokens, receiver approval gate, rate limiting, filename sanitization, path traversal guard, resumable chunk offset lookup, SHA-256 verification, and safe duplicate filename handling.
- **Safari Web UI (`assets/web/`)**:
  - Responsive mobile-first `upload.html`, `styles.css`, and `upload.js` with dark/light modes, Photo/Video & Document pickers, image previews, approval polling, 2 MB chunked XHR streaming, real-time progress/speed/ETA, and retry/cancel support.
- **Verification**:
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test --no-pub`: 13/13 passed (`test/security_test.dart`, `test/local_server_upload_test.dart`, `test/widget_test.dart`).
  - `flutter build apk --release`: Succeeded, generated `build/app/outputs/flutter-apk/app-release.apk` (60.7 MB / `63,646,712` bytes).
  - Fixed iOS Safari video 0%-stall bug by materializing 2 MB slices into `Uint8Array` (`arrayBuffer()` + `FileReader` fallback) and adding un-sliced `/api/upload/stream` fallback.
  - Added 512 KB buffered disk writes (`UploadCoordinator`) and 5 GHz Direct Hotspot preference (`BAND_5GHZ` with safe automatic fallback) in `MainActivity.kt`.
  - Fixed large-video upload timeouts by moving SHA-256 hashing to a background `Isolate.run`, switching chunk writes to backpressure `RandomAccessFile.writeFrom`, returning non-blocking `verifying` status while MediaStore/SHA-256 finalizes, increasing chunk XHR timeout to 180s with 3 automatic retries, and tuning chunk size to 4 MB.
  - Generated custom NEXDROP app launcher icons (adaptive + mipmap PNGs), obsidian launch screen, animated Flutter `SplashScreen`, and added developer branding ("Created by Neyro").
- **Pending Physical Hardware Check**:
  - No physical Android device was attached to ADB (`adb devices -l` returned empty), so real iPhone Camera + Safari physical Wi-Fi transfer testing must be run on actual devices.
