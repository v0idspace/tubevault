# TubeVault — Technical Architecture

> **Audience:** Developers and AI coding agents maintaining or updating TubeVault years from now.

TubeVault is a native Flutter application targeting **Android** and **Windows** (Linux scaffolding is disabled in the default build config to minimize CI cost). It performs two jobs without embedding a WebView during normal app operation:

1. **YouTube Playlist Archiver & Downed-Video Detector** — archives playlist metadata and raw **640×480 JPEG thumbnail bytes** into the user's own free-tier **Firebase Cloud Firestore (Spark plan)** via REST API so copyright-struck, deleted, private, region-blocked, or removed songs remain searchable with intact descriptions, URLs, and thumbnails.
2. **YouTube Music Local Library Uploader** — streams local audio directly to `music.youtube.com`'s private upload endpoint, with native Android hardware transcoding (`MediaCodec` + `MediaMuxer`) and desktop `ffmpeg` fallback to convert unsupported formats (e.g., `.wav`, `.aiff`, `.opus`, `.aac`, `.amr`) into **320 kbps AAC-LC `.m4a`**.

---

## System Diagram

```mermaid
flowchart TB
    subgraph UI["Flutter Material 3 UI (Adaptive Bar / Rail)"]
        P["PlaylistsScreen"]
        PB["PlaylistBrowserScreen"]
        D["DownedScreen"]
        U["UploaderScreen (Queue, Cloud Match, Smart Scroll)"]
        CL["CloudLibraryScreen"]
        A["AuthScreen (1-2-3 Setup)"]
    end

    subgraph State["Riverpod 3 Controllers (lib/app/providers.dart)"]
        AC["AccountController"]
        SC["SyncController"]
        UQ["UploadQueueController"]
    end

    subgraph Core["Pure-Dart Services"]
        OA["GoogleOAuthService (PKCE Loopback)"]
        YT["YouTubeApiClient (Data API v3)"]
        FS["FirestoreRestClient (bytesValue + LRO Poll)"]
        TP["ThumbnailProcessor (Isolate 640x480 JPEG)"]
        SE["SyncEngine (Tombstone-Safe Reconciliation)"]
        YUP["YtmUploadClient (2-Step Resumable)"]
        YLIB["YtmLibraryClient (Browse + Delete)"]
        HP["HeaderParser (Headers / cURL / browser.json)"]
        DB["LocalDb (SQLite / sqflite_common_ffi)"]
        TC["ThumbCache (disk JPEG cache)"]
        SS["SecureStore (flutter_secure_storage)"]
    end

    subgraph Native["Android Native Bridges (Kotlin)"]
        YLA["YtmLoginActivity (Real UA WebView -> CookieManager)"]
        CONV["AudioConverter (MediaExtractor + MediaCodec + MediaMuxer)"]
        MS["AndroidMediaScanner (SAF Tree + MediaStore)"]
        WL["WindowManager FLAG_KEEP_SCREEN_ON"]
    end

    UI --> State
    State --> Core
    U --> Native
    A --> YLA
```

---

## Directory & Module Map

| Path | Responsibility |
| :--- | :--- |
| `lib/main.dart` | Entrypoint, startup orphan temp cleanup, adaptive `NavigationBar` (phone) / `NavigationRail` (desktop). |
| `lib/app/theme.dart` | Light & Dark Material 3 themes (`ThemeMode.system`), accessible contrast helpers `statusWarnColor`/`statusOkColor`. |
| `lib/app/providers.dart` | All Riverpod 3 providers, `AccountController`, `SyncController`, `UploadQueueController` (cloud matching, live checkbox toggling, batch counter, WakeLock, temp cleanup). |
| `lib/core/models/models.dart` | Immutable models (`PlaylistSnapshot`, `VideoSnapshot`, `VideoStatus`, `ThumbnailAsset`, `UploadItem`, `CloudUploadedTrack`, `OAuthCredentials`, `YtmBrowserAuth`). |
| `lib/core/storage/secure_store.dart` | Encrypted storage (`Android Keystore` / `Windows Credential Manager`). Reads optional `--dart-define` defaults `GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET`, `FIREBASE_PROJECT_ID`. |
| `lib/core/storage/local_db.dart` | Offline SQLite cache (`playlists`, `videos`, `upload_history` SHA-256 ledger). Uses `sqflite_common_ffi` on Windows/Linux. |
| `lib/core/storage/thumb_cache.dart` | Disk cache (`<appSupport>/thumbs/<videoId>_<sha12>.jpg`) preventing repeated Firestore egress. |
| `lib/core/utils/hash_utils.dart` | `SAPISIDHASH` header generation (SHA-1) & streaming file SHA-256. |
| `lib/core/utils/header_parser.dart` | Parses raw Firefox/Chrome headers, Chrome multi-line `Header:\nValue`, `Copy as cURL` (bash/cmd/PowerShell including `-b`), and `ytmusicapi` `browser.json`. |
| `lib/features/auth/google_oauth_service.dart` | System-browser **OAuth 2.0 + PKCE (`S256`)** via ephemeral `127.0.0.1:<port>/callback` server; auto-refreshes expired tokens; supports manual Bearer paste fallback. |
| `lib/features/archiver/youtube_api_client.dart` | `playlists.list`, `playlistItems.list`, batched `videos.list` (50 IDs/call — ~41 quota units per 1,000 videos; no comments). |
| `lib/features/archiver/firestore_rest_client.dart` | Firestore REST v1 client + GCP/Firebase project discovery & provisioning (`cloudresourcemanager` → `firebase:addFirebase` → `serviceusage:enable` LRO polling → `databases.create` with propagation retry). |
| `lib/features/archiver/thumbnail_processor.dart` | Downloads best candidate (`sddefault` → `hqdefault` → `mqdefault`) and resizes/compresses inside a Dart `Isolate.run` to max `640×480` JPEG (q=78), discarding 120×90 placeholders. |
| `lib/features/archiver/sync_engine.dart` | Pure reconciliation invariant: **NEVER overwrites** archived `title`, `description`, `channelTitle`, `publishedAt`, `viewCount`, or thumbnail when a video turns into `"Deleted video"`, `"Private video"`, missing from `videos.list`, region-blocked, or removed from playlist. |
| `lib/features/uploader/ytm_upload_client.dart` | Pure-Dart streaming port of `sigma67/ytmusicapi` `upload_song()`. Handles `409` dedup, `408/502/503/504` exponential retry, and `401/403` immediate pause. |
| `lib/features/uploader/ytm_library_client.dart` | Unlimited-pagination fetch of `FEmusic_library_privately_owned_tracks`, `music/delete_privately_owned_entity`, and normalized cross-device duplicate matching. |
| `lib/features/uploader/audio_converter.dart` | Dispatches transcoding to Android `MediaCodec` MethodChannel or desktop `ffmpeg` CLI (`-c:a aac -b:a 320k -movflags +faststart`). |
| `lib/features/uploader/media_scanner_service.dart` | Dart wrapper for Android SAF recursive tree scan, `MediaStore.Audio` scan, and on-demand `content://` staging. |
| `android/.../YtmLoginActivity.kt` | One-time Android login Activity preserving the device's real Chrome UA (stripping only `; wv` & `Version/X.X `), reading all cookies including `HttpOnly` from `CookieManager`, and extracting `VISITOR_DATA` & `SESSION_INDEX` from `window.yt.config_`. |
| `android/.../AudioConverter.kt` | Hardware-accelerated AAC-LC 320 kbps encoder (`MediaExtractor` → optional decoder → PCM16 normalizer → `MediaCodec` → `MediaMuxer`). Handles 8/16/24/32-bit and float PCM. |
| `android/.../AndroidMediaScanner.kt` | Iterative stack-based SAF tree traversal (unlimited subfolder depth), `MediaStore.Audio.Media` scan (filters ringtones/alarms/notifications), and temp staging helper. |

---

## Android MethodChannel Contracts

| Channel Name | Method | Args | Return |
| :--- | :--- | :--- | :--- |
| `dev.voidspace.tubevault/cookies` | `launchYtmLogin` | `{ clearCookies: bool }` | `{ cookie, visitorId, authUser, userAgent }` or `null` |
| `dev.voidspace.tubevault/cookies` | `clearCookies` | none | `bool` |
| `dev.voidspace.tubevault/audio_converter` | `isAvailable` | none | `bool` |
| `dev.voidspace.tubevault/audio_converter` | `convertToM4a` | `{ inputPath, outputPath, bitrateBps }` | `String` (output path) |
| `dev.voidspace.tubevault/media_scanner` | `pickAndScanFolder` | none | `List<{ uri, fileName, sizeBytes, relativeFolder, title, artist, album }>` or `null` |
| `dev.voidspace.tubevault/media_scanner` | `scanMediaLibrary` | none | `List<...>` |
| `dev.voidspace.tubevault/media_scanner` | `copyUriToTemp` | `{ uri, fileName }` | `String` (staged cache path) |
| `dev.voidspace.tubevault/wakelock` | `enable` / `disable` | none | `bool` |

---

## Firestore Schema (Spark Free Tier Optimized)

Root: `https://firestore.googleapis.com/v1/projects/{projectId}/databases/(default)/documents`

- `playlists/{playlistId}` — summary (`title`, `description`, `channelTitle`, `itemCount`, `availableCount`, `downedCount`, `lastSyncedAt`, `isPinned`)
- `playlists/{playlistId}/videos/{videoId}` — lightweight metadata (~1 KB/doc for fast browsing)
- `playlists/{playlistId}/thumbnails/{videoId}` — **separate subcollection** storing `{ contentType, width, height, sha256, byteLength, data: { bytesValue: "<base64>" } }`

> **Why separate?** Spark free tier allows **1 GiB storage** and **10 GiB/month egress**. Keeping thumbnails outside `videos/` ensures searching 1,000+ songs reads ~1 MB instead of ~40 MB. Max Firestore doc size is 1 MiB; `FirestoreRestClient.maxBytesValueSafeLimit` enforces `< 950,000` bytes.

---

## Undocumented YouTube Music API Contracts

*Reference upstream:* `sigma67/ytmusicapi` (`ytmusicapi/mixins/uploads.py`, `auth/browser.py`, `helpers.py`, `parsers/uploads.py`).

### Authorization (`SAPISIDHASH`)
```text
sapisid   = cookie["__Secure-3PAPISID"]  (fallback: cookie["SAPISID"])
timestamp = floor(unix_seconds)
digest    = sha1(utf8("$timestamp $sapisid https://music.youtube.com")).hex()
Header: Authorization: SAPISIDHASH ${timestamp}_${digest}
```
Required companion headers: `Cookie`, `Origin: https://music.youtube.com`, `X-Goog-AuthUser` (from `SESSION_INDEX`, default `"0"`), `User-Agent`, optional `X-Goog-Visitor-Id`.

### 1. Upload Song (2-Step Resumable)
- **Step 1:** `POST https://upload.youtube.com/upload/usermusic/http?authuser={authuser}`
  - Headers: `Content-Type: application/x-www-form-urlencoded;charset=utf-8`, `X-Goog-Upload-Command: start`, `X-Goog-Upload-Header-Content-Length: {bytes}`, `X-Goog-Upload-Protocol: resumable`
  - Body: `filename={basename}`
  - Read response header `x-goog-upload-url` (case-insensitive).
- **Step 2:** `POST {x-goog-upload-url}`
  - Headers: `X-Goog-Upload-Command: upload, finalize`, `X-Goog-Upload-Offset: 0`
  - Body: streamed file bytes (`< 314,572,800` bytes / 300 MB).
  - Status handling: `200` = succeeded, `409` = already uploaded (duplicate), `408/502/503/504` = retry with backoff, `401/403` = expired session (pause queue).

### 2. List Uploaded Library
- `POST https://music.youtube.com/youtubei/v1/browse?alt=json&key=AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30`
  - Pagination appends `&ctoken={token}&continuation={token}`
  - Body: `{ "browseId": "FEmusic_library_privately_owned_tracks", "context": { "client": { "clientName": "WEB_REMIX", "clientVersion": "1.<YYYYMMDD>.01.00" }, "user": {} } }`
  - Parses `musicShelfRenderer` (initial) or `continuationContents.musicShelfContinuation` (subsequent pages).

### 3. Delete Uploaded Track
- `POST https://music.youtube.com/youtubei/v1/music/delete_privately_owned_entity?alt=json&key=AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30`
  - Body: `{ "entityId": entityId, "context": ... }` (strip `FEmusic_library_privately_owned_release_detail` prefix if present).

---

## Audio Format & Metadata Behavior

| Format | Handling | Tags & Cover Art | Embedded Lyrics (`USLT`/`SYLT`) | Quality |
| :--- | :--- | :--- | :--- | :--- |
| `.mp3`, `.m4a`, `.ogg`, `.wma` | Streamed untouched | Preserved 100% | Ignored by YTM servers | Original stored; YTM streams at 256 kbps AAC |
| `.flac` | Streamed untouched | Preserved 100% | Ignored by YTM servers | Original FLAC archived in Google Takeout; **transcoded to 256 kbps AAC for streaming playback** |
| `.wav`, `.aiff`, `.aac`, `.opus`, `.amr`, `.3gp`, `.mka`, `.caf` | Auto-converted to temp **320 kbps AAC-LC `.m4a`** (deleted immediately after upload) | Best-effort copy of title/artist/album/pictures via `audio_metadata_reader` | Ignored by YTM servers | 320 kbps AAC-LC |

---

## Build, Secrets & CI/CD

GitHub Actions (`.github/workflows/build-release.yml`) runs `flutter analyze`, `flutter test`, builds **Android APKs** (universal + split-per-ABI) and **Windows x64 `.zip`**, and injects:
- `secrets.GOOGLE_OAUTH_CLIENT_ID`
- `secrets.GOOGLE_OAUTH_CLIENT_SECRET`

Never commit `client_secret_*.json`, `browser.json`, `.har`, or keys to Git (protected by `.gitignore`).

### Local Commands (Windows)
```powershell
$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true" # avoids Java IPv6 Gradle timeouts
flutter pub get
flutter analyze
flutter test
flutter build apk --release `
  --dart-define="GOOGLE_OAUTH_CLIENT_ID=..." `
  --dart-define="GOOGLE_OAUTH_CLIENT_SECRET=..."
```
