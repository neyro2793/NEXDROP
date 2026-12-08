<p align="center">
  <img src="docs/images/hero_banner.jpg" alt="NEXDROP — iPhone to Android Direct Wi-Fi & QR Drop" width="100%" />
</p>

<h1 align="center">NEXDROP</h1>

<p align="center">
  <strong>Android-only QR local file receiver — transfer full-resolution photos, 4K videos, and documents straight from any iPhone using only Camera & Safari.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Android%20APK%20Only-10B981?style=for-the-badge&logo=android&logoColor=white" alt="Android Only" />
  <img src="https://img.shields.io/badge/Built%20With-Flutter%20%26%20Kotlin-5B54F1?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter & Kotlin" />
  <img src="https://img.shields.io/badge/Engine-WebSocket%20Binary%20Stream-4338CA?style=for-the-badge" alt="WebSocket Streaming" />
  <img src="https://img.shields.io/badge/Android%20Target-SDK%2037%20(Min%2029)-14141C?style=for-the-badge" alt="SDK 29 to 37" />
</p>

---

## Why NEXDROP?

Moving large 4K videos or photo batches from an iPhone to an Android phone usually means either compressing quality through chat apps, waiting on slow cloud uploads, or installing companion apps on both devices.

**NEXDROP requires zero app installation on the iPhone.** The Android device runs a temporary local server and optional **Direct Local-Only Hotspot** (no router or internet needed). Scanning the QR code with the built-in iPhone Camera opens a mobile-first Safari upload page that streams files directly to Android storage.

---

## How It Works

<p align="center">
  <img src="docs/images/workflow_poster.jpg" alt="NEXDROP 4-Step Workflow" width="460" />
</p>

1. **Tap Receive on Android** — Choose **Direct Hotspot** (SHAREit-style offline link, tries 5 GHz on API 33+ with automatic fallback) or **Same Wi-Fi**.
2. **Scan QR with iPhone Camera** — Step 1 QR joins the Android hotspot (`WIFI:` QR) if needed; Step 2 QR opens the temporary Safari upload URL.
3. **Select Photos, 4K Videos, or Documents** — Pick multiple files in Safari with live file list, previews, total size, and wake lock support.
4. **Approve & Stream to Storage** — Accept the incoming request on Android, monitor real-time speed/progress, verify **SHA-256**, and open files directly from **History**.

---

## Visual Preview

<p align="center">
  <img src="docs/images/app_showcase.jpg" alt="NEXDROP Android and iPhone Safari Showcase" width="100%" />
</p>

---

## Key Features

- **Android APK Only (Zero iOS App Needed):** Works out of the box with iPhone Camera + Safari.
- **Direct Hotspot & Same Wi-Fi Modes:** Uses Android `WifiManager.startLocalOnlyHotspot` (5 GHz preferred on supported devices) or your existing Wi-Fi / portable hotspot — **no internet required**.
- **High-Throughput WebSocket Transfer Engine:** Streams files in `512 KB` binary frames over a persistent `GET /api/ws` connection with `2 MB` backpressure throttling, `10s` keepalive pings, screen wake lock, and automatic fallback to chunked HTTP `fetch()` and `/api/upload/stream`.
- **Disk-Streaming & Integrity Verification:** Never buffers entire multi-gigabyte videos in RAM. Writes `512 KB` buffered flushes straight to temporary `.part` staging files and runs **SHA-256** verification in a background Dart `Isolate`.
- **Smart Android Storage (`MediaStore` & `SAF`):** Automatically saves photos to `Pictures/NEXDROP`, videos to `Movies/NEXDROP`, and documents to `Downloads/NEXDROP` (or a user-chosen Storage Access Framework folder) with safe duplicate renaming (`file (1).ext`).
- **Background Reliability:** Runs an Android `dataSync` foreground service (`NexdropForegroundService`) with `WakeLock` and low-latency `WifiLock`, plus Android 16/17 (`ACCESS_LOCAL_NETWORK`) permission handling.
- **Custom Branding & History:** Obsidian dark & light themes, animated launch splash, transfer history with open/delete controls, and configurable size limits/timeouts.

---

## Security & Privacy Model

- **256-bit Ephemeral Tokens:** Generated via `Random.secure()` per receiving session with configurable expiration.
- **Strict Interface Binding:** The `HttpServer` binds strictly to the active local Wi-Fi/hotspot IPv4 interface — never exposed to the public internet.
- **Explicit Receiver Approval:** Incoming transfer requests require manual approval on the Android screen before any file bytes are written.
- **Input & Abuse Protection:** Per-IP rate limiting, filename sanitization, path traversal blocking, size/count validation, and automatic cleanup of cancelled `.part` files.

> **Important Transport Disclosure:** Local transfers use unencrypted **HTTP / WS** over your local Wi-Fi or Direct Hotspot rather than TLS/HTTPS. Short-lived session tokens and explicit receiver approval protect each session, so use NEXDROP only on trusted local networks or your device's Direct Hotspot.

---

## Tech Stack

- **Framework & UI:** Flutter (`material_ui`), Dart (`3.14+`), Provider, `pretty_qr_code`
- **Local Server & Transfer:** `dart:io` `HttpServer` + `WebSocketTransformer`, custom `UploadCoordinator`, background `Isolate.run` SHA-256 (`crypto`)
- **Android Native Bridge (`MethodChannel`):** Kotlin (`MainActivity.kt`, `NexdropForegroundService.kt`), `MediaStore`, Storage Access Framework (`DocumentFile`), `StatFs`, `LocalOnlyHotspot`, `FileProvider`
- **iPhone Web Client:** Vanilla mobile-first HTML5 / CSS3 / JavaScript served directly from Android assets (`assets/web/`)

---

## Architecture & Project Docs

- [Architecture Overview](ARCHITECTURE.md)
- [Project Status](PROJECT_STATUS.md)
- [Development Log](DEVELOPMENT_LOG.md)
- [Roadmap / TODO](TODO.md)

---

## Build From Source

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release
```

The release APK is generated at `build/app/outputs/flutter-apk/app-release.apk`.

---

## Author

Engineered by **Neyro**
