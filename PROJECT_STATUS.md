# NEXDROP — Project Status

## Current Status: Two-Way Transfer Upgrade Built & Automated Tests Passing

| Phase | Description | Status |
|-------|-------------|--------|
| Phase 1 | Environment inspection & Flutter project init | ✅ Done |
| Phase 2 | Premium Android UI | ✅ Done |
| Phase 3 | Local HTTP server (receiver) | ✅ Done |
| Phase 4 | Safari upload webpage | ✅ Done |
| Phase 5 | QR generation & dynamic URL | ✅ Done |
| Phase 6 | Authenticated file uploads | ✅ Done |
| Phase 7 | Storage, validation & history | ✅ Done |
| Phase 8 | Background reliability & permissions | ✅ Done |
| Phase 9 | Automated unit/HTTP/WebSocket/widget tests | ✅ Done |
| Phase 9b | Physical Android + iPhone Safari test | ⬜ Pending (no physical devices connected) |
| Phase 10 | Release APK build | ✅ Done |
| Phase 11 | **Send mode: Android → Android native sender (QR scan + manual link)** | ✅ Done |
| Phase 12 | **Send mode: Android → iPhone Safari download server (zero iOS app)** | ✅ Done |
| Phase 13 | Rebrand & docs for two-way transfers | ✅ Done |

## Transfer Matrix

| Direction | Mechanism | iOS app? |
|---|---|---|
| iOS → Android | Safari upload page served by receiver | ❌ |
| Android → Android | In-app `SenderClient` scanning receiver QR | Android app both sides |
| Android → iOS | In-app `OutboxServer` + Safari download to Files | ❌ |
| iOS → iOS | Requires an iOS build (not in this repo) | ✅ future |

## Build & Verification Summary (2026-12-09)

- **`flutter analyze --no-pub`**: `No issues found!`
- **`flutter test --no-pub`**: `21/21` tests passed
  - `security_test.dart`, `local_server_upload_test.dart`, `widget_test.dart` (existing)
  - `outbox_server_test.dart` — token auth, download page, full/range streaming, expiry
  - `sender_client_test.dart` — QR-link parsing, approval flow, chunked upload + SHA-256 against the real receiver
- **`flutter build apk --release`**: Built `build/app/outputs/flutter-apk/app-release.apk` (~82 MB; includes CameraX for QR scanning)
- **Primary transports**: WebSocket binary streaming + HTTP chunked fallback (receive); `HttpClient` chunked upload (send); HTTP streaming with Range (outbox)
- **Android target**: `minSdk = 29`, `compileSdk = 37`, `targetSdk = 37`

## Known Platform Limits

- iOS cannot create a hotspot programmatically; iPhone receivers (future iOS build) must join the same Wi-Fi or an Android hotspot.
- iOS background execution cannot keep a server alive; future iOS receiving requires the app in the foreground.
- Android → iPhone downloads land in the **Files app**; saving to Photos is a one-tap action there.
- Physical two-device verification is still pending.
