# NEXDROP — Architecture Document

## Overview

NEXDROP is an Android-first Flutter application that transfers files in every direction that can be reached from an Android device:

- **iOS → Android:** iPhone uploads through Camera + Safari (no iOS app).
- **Android → Android:** the in-app Send tab scans the receiver QR and streams over the receiver API.
- **Android → iOS:** the in-app Send tab starts a temporary, token-authenticated download server; iPhone Safari downloads to the Files app (no iOS app).

An iOS build of the app (needed only for iOS → iOS) is not part of this repository.

## Module Structure

```
lib/
├── main.dart                  # Entry point & dependency wiring (receiver + sender)
├── app/                       # MaterialApp, theme, navigation shell (Home/Receive/Send/History/Settings)
├── home/                      # Home screen (Receive & Send CTAs, recent transfers, storage)
├── receiver/                  # Receive session controller, QR screen, approval sheet
├── local_server/              # Receiver: dart:io HttpServer, router, chunk/WS handlers, web assets
├── download_server/           # Outbox: token-authenticated Safari download server (Android → iPhone)
├── send/                      # Sender: file models, SenderClient (HttpClient), SendProvider, UI, QR scanner
├── qr/                        # Dynamic QR widget & PNG share exporter
├── upload/                    # Transfer batch models, chunk state, speed & progress tracking
├── file_storage/              # MediaStore, SAF picker, StatFs storage info
├── security/                  # 256-bit tokens, validation, path traversal guard, rate limiter
├── history/                   # Persistent transfer history & file opener
├── settings/                  # Device name, theme, SAF folder, size limits, keep-screen-on
└── shared/                    # Constants, formatting, network detection, Kotlin bridge
```

## Receive Protocol (iOS Safari → Android, and Android app → Android)

1. **Session Start:** Android binds `HttpServer` strictly to the active Wi-Fi/hotspot IPv4 (`port: 0`), creates a 256-bit token, starts a foreground `dataSync` service, and shows `http://<ip>:<port>/upload?token=<token>` as a QR code.
2. **Handshake:** the client fetches `/api/status`, then `POST /api/transfer/request` with file metadata. Android shows an **Incoming Transfer** approval modal.
3. **Chunked Streaming:** files are sliced into 2 MB chunks and uploaded sequentially (`/api/upload/chunk`) or over a persistent WebSocket (`/api/ws`, 512 KB frames).
4. **Resumable & Disk-Backed:** chunks stream directly to a `.part` staging file; `GET /api/upload/status` returns the last committed offset for resume.
5. **Verification & Saving:** SHA-256 is verified in a background isolate, then files are written via MediaStore (or SAF) with collision-safe names and recorded in History.

The in-app **SenderClient** implements exactly this protocol with `dart:io` `HttpClient`:

- `GET /api/status` → receiver limits (name, max size/count, chunk size)
- `POST /api/transfer/request` → `transferId`
- `GET /api/transfer/{id}/status` → approval polling
- `GET /api/upload/status` → resume offset
- `POST /api/upload/chunk` (with `X-Transfer-Id`, `X-File-Id`, `X-Chunk-Index`, `X-Total-Chunks`, `X-Offset`, `X-Total-Size`) → chunk acknowledgment / verifying / completed
- `POST /api/transfer/{id}/cancel`

Receiver QR links are only accepted when the host is on a private/link-local IPv4 range, so a scanned link can never point the sender at a public host.

## Outbox Protocol (Android → iPhone Safari)

1. The sender picks files and starts `OutboxServer` on the active local IPv4 interface with a fresh 256-bit token and an expiring session.
2. The QR encodes `http://<ip>:<port>/?token=<token>`. iPhone Camera opens the same-origin **download page** in Safari.
3. The page lists only the pre-registered in-memory file set; every row links to `GET /file?id=<id>&token=<token>`.
4. `OutboxServer` streams the file with `Content-Disposition: attachment`, `Content-Length`, MIME type, and HTTP **Range** support (206). Safari saves straight into the iPhone **Files app → Downloads**.
5. Bytes written are counted per file and pushed to `SendProvider`, which throttles UI updates for live download progress on Android. The session expires automatically.

## Security Controls

- **256-bit cryptographically random tokens** validated with constant-time comparison.
- **Short-lived sessions** (configurable expiry, default 15 minutes) + manual stop.
- **Interface-specific binding** (never `0.0.0.0`).
- **Receiver approval gate** before any chunk bytes are written.
- **Outbox hardening:** fixed in-memory file list (no path traversal or directory listing), token on every request, per-IP rate limiting, read-only server, session expiry (HTTP 410).
- **Filename sanitization + canonical path-within-directory enforcement** on receive.
- **Per-IP sliding-window rate limiting**, bounded request sizes and timeouts.
- **Explicit HTTP disclosure** in Settings & Privacy UI.
