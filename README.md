<p align="center">
  <img src="docs/images/hero_banner.jpg" alt="NEXDROP — Two-Way Android ⇄ iPhone Local Wi-Fi & QR Drop" width="100%" />
</p>

<h1 align="center">NEXDROP</h1>

<p align="center">
  <strong>Two-way Android ⇄ iPhone local Wi-Fi transfer — receive from iPhone Safari with zero install, send to Android app-to-app, or send straight to iPhone Safari.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Directions-iOS%20%E2%86%92%20Android%20%26%20Android%20%E2%86%92%20iOS%20%26%20Android%20%E2%86%92%20Android-10B981?style=for-the-badge&logo=android&logoColor=white" alt="Two-way transfers" />
  <img src="https://img.shields.io/badge/iOS%20App-Not%20Required-5B54F1?style=for-the-badge&logo=safari&logoColor=white" alt="No iOS app required" />
  <img src="https://img.shields.io/badge/Built%20With-Flutter%20%26%20Kotlin-5B54F1?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter & Kotlin" />
  <img src="https://img.shields.io/badge/Transfer-WebSocket%20%2B%20HTTP%20Streaming-4338CA?style=for-the-badge" alt="WebSocket + HTTP streaming" />
</p>

---

## Supported Transfer Matrix

| Direction | How it works | iOS app needed? |
|---|---|---|
| **iOS → Android** | iPhone scans the Receive QR with Camera → uploads in Safari | ❌ No |
| **Android → iOS** | Android picks files → shows QR → iPhone Safari downloads to the Files app | ❌ No |
| **Android → Android** | Scan one QR with the NEXDROP app → it joins the receiver's hotspot automatically → native chunked upload | Android app on both |
| **iOS → iOS** | Needs an iOS build of NEXDROP (not included in this Windows-buildable repo) | Yes (future) |

All transfers run directly over your local Wi-Fi or Android Direct Hotspot — no cloud, no accounts, no internet data.

---

## Why NEXDROP?

Moving large 4K videos or photo batches between an iPhone and an Android phone usually means compressing through chat apps, waiting on slow cloud uploads, or installing companion apps on both devices.

**NEXDROP never requires an iOS app.** Both directions work with tools already on the iPhone:

- **iPhone → Android:** Camera app scans the QR, Safari uploads straight to Android storage.
- **Android → iPhone:** iPhone Camera scans the QR, Safari downloads into the **Files app** (photos and videos can then be saved to Photos).

---

## How It Works

### Receive (iOS → Android, and Android app → Android)
1. **Tap Receive on Android** — choose **Direct Hotspot** (offline NEXDROP link, 5 GHz preferred on API 33+) or **Same Wi-Fi**.
2. **Scan the QR** — another Android phone scans it from the in-app **Send** tab: the QR carries the hotspot name/password, so NEXDROP joins the Wi-Fi by itself and connects instantly. iPhone users scan the same QR with Camera to open the Safari upload page.
3. **Select Photos, 4K Videos, or Documents** — live file list, previews, total size, wake lock.
4. **Approve & Stream** — accept on Android, watch live speed/progress, SHA-256 verified, open files from **History**.

### Send (Android → Android, Android → iPhone)
1. **Open Send → pick files** (photos, 4K videos, any document).
2. **Choose the target:**
   - **NEXDROP App** — scan another phone's receiver QR (or paste the link). NEXDROP joins the receiver's hotspot automatically when needed, verifies the token, connects, and opens the file picker; the receiver approves, then files stream over the resumable chunk protocol.
   - **iPhone Safari** — tap **Show QR Code for iPhone**. The iPhone Camera opens a download page; tapping **Download** saves straight to the Files app. Android shows live per-file download progress.
3. **Done** — filenames are collision-safe, and both directions stay entirely on your local network.

---

## Key Features

- **Zero-install iPhone support in both directions:** Safari upload for receiving, Safari download for sending.
- **Android app-to-app sending:** one QR scan → automatic hotspot join → instant auto-connect → pick files, manual link paste, approval gate, 2 MB resumable chunks, real-time speed/ETA.
- **Android → iPhone download server:** token-authenticated, read-only, HTTP Range support, per-file progress, auto-expiring session.
- **Direct Hotspot & Same Wi-Fi modes** for receiving: no router or internet required.
- **High-throughput receiver:** persistent WebSocket binary streaming with HTTP chunked fallback, 512 KB frames, backpressure control.
- **Disk-streaming & integrity:** never buffers multi-GB videos in RAM, SHA-256 verified in a background isolate.
- **Smart Android storage:** MediaStore (`Pictures/Movies/Downloads/NEXDROP`) or a user-picked SAF folder, with safe duplicate renaming.
- **Background reliability:** `dataSync` foreground service, WakeLock, WifiLock, Android 16/17 local-network permission handling.
- **Custom branding & history:** obsidian dark/light themes, animated splash, transfer history with open/delete controls.

---

## Security & Privacy Model

- **256-bit ephemeral tokens** (`Random.secure()`) for every receive session and every iPhone download session.
- **Strict interface binding:** servers bind only to the active local Wi-Fi/hotspot IPv4 — never `0.0.0.0`, never the public internet.
- **Receiver approval gate** before any bytes are written.
- **Outbox hardening:** token-in-URL only, constant-time comparison, per-IP rate limiting, no directory listing, fixed in-memory file list (no path traversal), session expiry.
- **Input & abuse protection:** filename sanitization, size/count validation, and cleanup of cancelled staging files.

> **Important Transport Disclosure:** Local transfers use unencrypted **HTTP / WS** over your local Wi-Fi or Direct Hotspot rather than TLS/HTTPS. Short-lived session tokens and explicit approval protect each session, so use NEXDROP only on trusted local networks.

---

## Tech Stack

- **Framework & UI:** Flutter, Dart (`3.14+`), Provider, `pretty_qr_code`, `file_picker`, `mobile_scanner`
- **Local servers:** `dart:io` `HttpServer` + `WebSocketTransformer`, `SenderClient` (`HttpClient`), custom outbox download server
- **Android native bridge (`MethodChannel`):** Kotlin (`MainActivity.kt`, `NexdropForegroundService.kt`), `MediaStore`, SAF, `StatFs`, `LocalOnlyHotspot`, `FileProvider`
- **iPhone web clients:** mobile-first HTML5/CSS3/JS served from Android assets (`assets/web/`) for uploads and an inline download page for the outbox

---

## Build From Source

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release
```

The release APK is generated at `build/app/outputs/flutter-apk/app-release.apk`.

> **iOS build note:** this repository is Android-only. An iOS build (for iOS → iOS transfers or native iOS receiving) requires macOS + Xcode and is not included.

---

## Author

Engineered by **Neyro**
