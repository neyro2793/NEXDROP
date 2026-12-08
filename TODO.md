# NEXDROP — TODO

## Phase 1: Environment & Initialization
- [x] Inspect development environment
- [x] Install Flutter SDK 3.50.1
- [x] Create Android-only Flutter project (`flutter create --platforms=android`)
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
- [x] Run automated unit, local HTTP server, and widget tests (11/11 passed)
- [ ] Physical device test: install `app-release.apk` on Android, scan QR with real iPhone Camera, and verify Safari upload end-to-end

## Phase 10: Release APK
- [x] Build Android release APK (`flutter build apk --release`)
- [x] Verify APK output (`63,127,358` bytes)
- [ ] Replace debug release signing with production keystore before Play Store distribution
