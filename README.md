# TubeVault

Native Flutter app for **Android** and **Windows** (Linux disabled) powered by **one single Google browser-session login** — no Google Cloud project, no OAuth client JSON, no Firebase/Firestore, no 100-user cap, no 7-day token expiry, and no YouTube Data API v3 quota.

> **Legacy v1.x (OAuth + Firestore + Data API v3):** Permanently preserved at Git tag `v1.0.0` and branch `release/v1.x`.

## Core Features

1. **YouTube Playlist Archiver & Downed-Video Detector (InnerTube + Local-First)**
   - Uses YouTube's internal **InnerTube API** (`www.youtube.com` `WEB` + `music.youtube.com` `WEB_REMIX` fallback) with the same browser cookie session — including non-music playlists and **Liked Videos (`LL`)**.
   - Archives full metadata (**title, channel, URL, publish date, duration, view/like counts, description, tags, category**) plus **640×480 JPEG thumbnails** stored locally in SQLite + `thumbs/` (never just URLs!).
   - **Tombstone Protection:** When a video becomes `"Deleted video"`, `"Private video"`, copyright-struck, region-blocked, or removed from a playlist, TubeVault never overwrites the archived title, description, or thumbnail — surfacing downed items in the **Downed** tab with one-tap search.
   - **Smart Fast Sync:** Calls `youtubei/v1/player` only for new or incomplete videos (or explicit **Deep refresh**).

2. **Portable `.tvault.zip` Archive + Optional Google Drive Web Sync**
   - Automatically publishes one single rolling **`tubevault-archive.tvault.zip`** (~130–230 MB, ~180 MB typical for 5,000 entries) to **`Downloads/TubeVault/tubevault-archive.tvault.zip`** (Android `MediaStore.Downloads` API 29+, `getExternalFilesDir` fallback API 24–28; Windows `Downloads\TubeVault\`).
   - Streaming ZIP builder (`archive` package, store level 0 for JPEGs) keeps RAM usage low and verifies integrity before atomic rename.
   - One-tap **Share**, **Show in Folder**, and non-destructive **Import & Merge** (with dry-run zip-slip/bomb/schema pre-flight checks).
   - **Optional Google Drive Web Backend Sync** (`clients6.google.com/drive/v2internal` + resumable upload, zero UI scraping) using cookies captured in the same single login. *Note: Drive internal endpoints require live verification against an active signed-in Drive session; see [docs/DRIVE_INTERNAL_API.md](docs/DRIVE_INTERNAL_API.md).*

3. **YouTube Music Local Library Uploader**
   - Pure-Dart streaming port of `sigma67/ytmusicapi`'s 2-step resumable upload (`https://upload.youtube.com/upload/usermusic/http`) with `409` dedup, exponential retry/backoff (`maxRetries = 6`), `429 Retry-After`, and `401/403` immediate pause.
   - **Independent of Drive:** If Google Drive sync fails or is skipped, YT Music uploads and cloud deduplication continue unaffected.
   - **Recursive SAF Folder Picker**, one-tap **`Scan Music Library`** (`MediaStore.Audio`, bulk filter `>= 500 KB` and `> 45 s`), **Cloud Library Dedup**, live-toggleable upload queue, Smart Auto-Follow scroll, screen WakeLock, native ARMv8 SHA-256, zero-copy `MediaStore.DATA` reads, and 4× parallel **`MediaCodec` → 320 kbps AAC-LC `.m4a`** conversion (temp files deleted right after each upload and cleaned on startup).

## Audio Format & Metadata FAQ
- **Native `.mp3`, `.m4a`, `.ogg`, `.wma`:** Streamed untouched. Title, artist, album, track #, year, and embedded album art are preserved 100%.
- **Native `.flac`:** Streamed untouched. Google archives the original FLAC (accessible via Google Takeout), **but transcodes playback streams to 256 kbps AAC**.
- **Embedded Lyrics (`USLT`/`SYLT`/`.lrc`):** Ignored by YouTube Music's servers for personal uploads.
- **Converted formats (`.wav`, `.aiff`, `.aac`, `.opus`, `.amr`):** Auto-converted to temp 320 kbps `.m4a` with best-effort tag & cover-art copying inside a background isolate. Original files are never modified.
- **Out of scope in v2.0:** `.dsf` and `.oga` files are intentionally skipped.

## Documentation
- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** — v2.0 system diagram, module map, `YtmLoginActivity` state machine, MethodChannels, and concurrency/performance rules.
- **[docs/ARCHIVE_FORMAT.md](docs/ARCHIVE_FORMAT.md)** — `.tvault.zip` layout, `manifest.json` + `data.json` schemas, `semanticHash`, merge rules, and zip safety limits.
- **[docs/DRIVE_INTERNAL_API.md](docs/DRIVE_INTERNAL_API.md)** — Drive `v2internal` backend API contract, live verification checklist, and troubleshooting.
- **[docs/AI_MAINTENANCE_GUIDE.md](docs/AI_MAINTENANCE_GUIDE.md)** — Diagnostic runbook for future maintainers and AI coding agents.

## Local Build & Test (Zero Secrets Required!)
```powershell
$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true" # avoids Java IPv6 Gradle hangs on Windows
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
No `--dart-define` flags or API keys are needed to fork, build, or release TubeVault v2.0.
