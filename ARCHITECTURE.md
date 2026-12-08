# NEXDROP — Architecture Document

## Overview

NEXDROP is an Android-only Flutter application that turns an Android device into a local Wi-Fi file receiver for iPhones. The iPhone uses only its built-in Camera and Safari browser—no iOS app is required.

## Module Structure

```
lib/
├── main.dart                  # Application entry point & dependency wiring
├── app/                       # MaterialApp, theme, navigation shell
├── home/                      # Home screen (Receive CTA, recent transfers, storage)
├── receiver/                  # Receive session controller, QR screen, incoming approval sheet
├── local_server/              # dart:io HttpServer, router, chunked streaming handler, web assets
├── qr/                        # Dynamic QR widget & PNG share exporter
├── upload/                    # Transfer batch models, chunk state, speed & progress tracking
├── file_storage/              # MediaStore (Photos/Videos/Downloads), SAF picker, StatFs storage info
├── security/                  # 256-bit session tokens, validation, path traversal guard, rate limiter
├── history/                   # Persistent JSON/SharedPreferences transfer history & file opener
├── settings/                  # Device name, theme, SAF folder, size limits, keep-screen-on, privacy
└── shared/                    # Constants, formatting extensions, network detection, Kotlin bridge
```

## Upload & Integrity Protocol

1. **Session Start**: Android binds `HttpServer` strictly to the active Wi-Fi/Hotspot IPv4 interface (`port: 0`), generates a 256-bit `Random.secure()` token, starts an Android Foreground Service (`dataSync`), and displays `http://<ip>:<port>/upload?token=<token>` as a QR code.
2. **Handshake**: Safari fetches `/api/status` (token in `Authorization: Bearer` / `X-Nexdrop-Token`), then submits `POST /api/transfer/request` with file metadata. Android displays the **Incoming Transfer** approval modal.
3. **Chunked Streaming**: Once approved, Safari slices files via `file.slice(offset, end)` (2 MB chunks) and uploads sequentially with `XMLHttpRequest` (`upload.onprogress` for real byte progress).
4. **Resumable & Disk-Backed**: Android streams each HTTP chunk directly to a `.part` file on disk (`IOSink` / `FileMode.append`) without buffering large videos in RAM. `GET /api/upload/status` enables resuming interrupted files from the last committed byte offset.
5. **Verification & Saving**: Upon receiving all expected bytes, Android computes the streaming SHA-256 digest (`sha256.bind(file.openRead())`), writes photos/videos to `Pictures/NEXDROP` and `Movies/NEXDROP` via Android MediaStore, writes documents to `Downloads/NEXDROP` (or user-selected SAF folder), handles duplicate filenames safely (`name (1).ext`), deletes temp `.part` files, and records the verified transfer in History.

## Security Controls

- **256-bit cryptographically random session tokens** validated with constant-time comparison.
- **Short-lived sessions** (configurable auto-expiry, default 15 minutes) + manual stop.
- **Interface-specific binding** (binds only to local Wi-Fi/hotspot IPv4, never `0.0.0.0`).
- **Receiver approval gate** before any chunk bytes are written.
- **Filename sanitization + canonical path-within-directory enforcement**.
- **Per-IP sliding-window rate limiting** and bounded request sizes/timeouts.
- **Explicit HTTP disclosure** in Settings & Privacy UI.
