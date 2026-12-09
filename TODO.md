# NEXDROP — TODO

## Phase 1: Environment & Initialization
- [x] Inspect development environment
- [x] Install Flutter SDK 3.50.1
- [x] Create Flutter project
- [x] Configure `pubspec.yaml` dependencies
- [x] Create documentation files

## Phase 2-8: Application Implementation
- [x] Configure AndroidManifest, FileProvider, ForegroundService, MediaStore & SAF Kotlin bridge
- [x] Implement `shared` & `security` modules
- [x] Implement `file_storage` & `history` & `settings` modules
- [x] Implement `upload` & `local_server` modules
- [x] Implement `qr` & `receiver` & `home` & `app` UI modules
- [x] Implement Safari mobile upload webpage (`assets/web/`)

## Phase 9: Testing & Verification
- [x] Run `flutter analyze` (0 issues)
- [x] Run automated unit, local HTTP server, WebSocket, sender, outbox, and widget tests (21/21 passed)
- [ ] Physical device test: real iPhone Camera + Safari in both directions, and Android → Android app-to-app

## Phase 10: Release APK
- [x] Build Android release APK (`flutter build apk --release`)
- [x] Verify APK output
- [ ] Replace debug release signing with production keystore before Play Store distribution

## Phase 11-12: Two-Way Send Upgrade
- [x] `SenderClient` implementing the receiver chunk protocol (resume, approval poll, SHA-256 ack)
- [x] Send UI with QR camera scan, manual link paste, and connection state
- [x] `OutboxServer` for Android → iPhone Safari downloads (token auth, Range, expiry, progress)
- [x] Outbox UI with QR display, per-file download progress, and auto-expiring session
- [x] 5-tab navigation (Home / Receive / Send / History / Settings) and Home Send card
- [x] Camera permission + `mobile_scanner` + `file_picker` integration
- [x] Tests for sender protocol and outbox server
- [ ] Physical Android → iPhone Safari download verification with real 4K video
- [ ] Optional future: iOS build of NEXDROP for iOS → iOS transfers
