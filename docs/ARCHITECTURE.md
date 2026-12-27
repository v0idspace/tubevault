# TubeVault v2.0 — Technical Architecture

> **Audience:** Developers and AI coding agents maintaining TubeVault years from now.
> **Legacy v1.x:** Frozen at Git tag `v1.0.0` / branch `release/v1.x` (OAuth + Data API v3 + Firestore).

TubeVault v2.0 ("One Login, Zero Limits") is a native Flutter application targeting **Android** and **Windows** (Linux disabled). It replaces mandatory OAuth client secrets, Firebase/Firestore, and YouTube Data API v3 quotas with **one single browser-session login** (`GoogleBrowserSession`) powering:

1. **YouTube Playlist Archiver & Downed-Video Detector** via YouTube's internal **InnerTube API** (`WEB` + `WEB_REMIX`), stored locally in **SQLite + `thumbs/`**.
2. **Portable Single Rolling Archive (`tubevault-archive.tvault.zip`)** exported atomically to `Downloads/TubeVault/`, with optional **Google Drive Web Backend Sync** (`clients6.google.com/drive/v2internal`, zero UI scraping).
3. **YouTube Music Local Library Uploader** — completely decoupled from Drive sync, preserving every v1.0.x performance optimization.

---

## System Diagram

```mermaid
flowchart TB
    subgraph UI["Flutter Material 3 UI (Adaptive Bar / Rail)"]
        P["PlaylistsScreen (Archive Strip)"]
        PB["PlaylistBrowserScreen (Deep Refresh)"]
        D["DownedScreen"]
        U["UploaderScreen (Queue, Cloud Match, WakeLock)"]
        CL["CloudLibraryScreen"]
        A["AuthScreen (One Login + Backup Card)"]
    end

    subgraph State["Riverpod 3 Controllers (lib/app/providers.dart)"]
        AC["AccountController"]
        SC["SyncController"]
        AR["ArchiveController (FIFO Mutex)"]
        UQ["UploadQueueController"]
    end

    subgraph Core["Pure-Dart Services"]
        IT["InnertubePlaylistClient (WEB + WEB_REMIX)"]
        TP["ThumbnailProcessor (Top-level Isolate 640x480)"]
        SE["SyncEngine (Pure SQLite + Tombstones)"]
        AS["ArchiveService (Streaming ZIP + Pre-flight)"]
        DV["DriveWebClient (v2internal Resumable)"]
        YUP["YtmUploadClient (2-Step Resumable, 6x Retry)"]
        YLIB["YtmLibraryClient (Browse + Delete + Match)"]
        HU["HashUtils (Shared SAPISIDHASH / 1P / 3P)"]
        HP["HeaderParser (Headers / cURL / browser.json)"]
        DB["LocalDb (SQLite v1 + importMerge)"]
        TC["ThumbCache (thumbs/<videoId>_<sha12>.jpg)"]
        SS["SecureStore (v1 -> v2 Auto-Migration)"]
    end

    subgraph Native["Android Native Bridges (Kotlin)"]
        YLA["YtmLoginActivity (State Machine)"]
        CONV["AudioConverter (4x Pool, Zero-Copy MediaCodec)"]
        MS["AndroidMediaScanner (6x IO, POSIX, BoringSSL SHA-256)"]
        ARC["MediaStore.Downloads + FileProvider"]
        WL["WindowManager FLAG_KEEP_SCREEN_ON"]
    end

    UI --> State
    AC --> SS
    AC --> YLA
    SC --> SE
    SC --> AR
    SE --> IT
    SE --> TP
    SE --> DB
    SE --> TC
    AR --> AS
    AR --> DV
    AS --> DB
    AS --> TC
    AS --> ARC
    UQ --> YUP
    UQ --> YLIB
    UQ --> CONV
    UQ --> MS
    UQ --> WL
    IT --> HU
    DV --> HU
    YUP --> HU
    YLIB --> HU
```

---

## Single-Login State Machine (`YtmLoginActivity.kt`)

`YtmLoginActivity` avoids Google's `"This browser or app may not be secure"` WebView block by preserving the device's real Chrome User-Agent (`WebSettings.getDefaultUserAgent(this)`) and stripping only `; wv` and `Version/X.X `.

```mermaid
stateDiagram-v2
    [*] --> IDLE_LOGIN
    IDLE_LOGIN --> CAPTURING_MUSIC : music.youtube.com + SAPISID cookie
    CAPTURING_MUSIC --> HOP_YOUTUBE : read VISITOR_DATA & SESSION_INDEX
    HOP_YOUTUBE --> HOP_DRIVE : www.youtube.com loaded OR 4s timeout
    HOP_DRIVE --> DONE : drive.google.com loaded OR 4s timeout OR challenge/accounts redirect
    CAPTURING_MUSIC --> DONE : back-press / render crash (keeps musicCookie!)
    HOP_YOUTUBE --> DONE : back-press / render crash (keeps musicCookie!)
    HOP_DRIVE --> DONE : back-press / render crash (keeps musicCookie!)
    DONE --> [*] : RESULT_OK with musicCookie, youtubeCookie, driveCookie
```

Key resilience rule: once `musicCookie` + `SAPISID` are captured, **no** timeout, redirect, CAPTCHA, WebView crash (`onRenderProcessGone`), or back-press during the YouTube/Drive hops can hang or cancel the login. `driveCookie` is left blank and YT Music + Playlists work immediately.

On Windows (zero WebView2), `AuthScreen` uses **Paste & Verify / Import `browser.json`** plus an optional **Attach Drive Cookies** action (`HeaderParser.attachDriveHeaders`).

---

## Directory & Module Map

| Path | Responsibility |
| :--- | :--- |
| `lib/main.dart` | Entrypoint, startup orphan temp cleanup (`.m4a`, `.tvault.zip.tmp`, `conv_*`, `tvault_import_*`, `saf_stage`), adaptive `NavigationBar` / `NavigationRail`. |
| `lib/app/theme.dart` | Light & Dark Material 3 themes (`ThemeMode.system`) + accessible contrast helpers. |
| `lib/app/providers.dart` | Riverpod 3 controllers (`AccountController`, `SyncController`, `ArchiveController` with FIFO mutex, `UploadQueueController`), top-level `Isolate.run` helpers (`copyAudioTagsInBackground`, `sha256FileInBackground`). |
| `lib/core/models/models.dart` | Immutable models (`GoogleBrowserSession`, `BackupConfig`, `ArchiveManifest`, `DriveFileInfo`, `PlaylistSnapshot`, `VideoSnapshot`, `RawPlaylistItem`, `RawVideoDetails`, `SyncSummary`, `UploadItem`, `CloudUploadedTrack`). |
| `lib/core/storage/secure_store.dart` | Encrypted storage (`Android Keystore` / `Windows Credential Manager`). Auto-migrates legacy v1 key `tubevault_ytm_browser_auth` → `tubevault_google_browser_session_v2`. |
| `lib/core/storage/local_db.dart` | SQLite (`schema version: 1` with `onUpgrade` scaffold preserving v1.0 data). Adds `getAllVideos()`, `getAllUploadHistoryForExport()` (strips `file_path`), `computeSemanticHashFromData()`, `mergeVideoSnapshots()`, and chunked 500-row `importMerge()`. |
| `lib/core/storage/thumb_cache.dart` | Disk JPEG cache (`<appSupport>/thumbs/<videoId>_<sha12>.jpg`) with `overrideDirPath` test seam. |
| `lib/core/storage/archive_service.dart` | Streaming `ZipFileEncoder` builder (`level: store` for JPEGs), post-write validation before atomic rename, dry-run pre-flight zip-slip/symlink/size guards, Android `MediaStore.Downloads` & Windows `Downloads\TubeVault\` publishing. |
| `lib/core/utils/hash_utils.dart` | Shared `buildSapisidHash`, `buildGoogleAuthHeaders` (optional `SAPISID1PHASH`/`SAPISID3PHASH`), `extractSapisidFromCookie` (`__Secure-3PAPISID` → `SAPISID` → `__Secure-1PAPISID`), streaming `sha256File`. |
| `lib/core/utils/header_parser.dart` | Parses raw headers, Chrome multi-line headers, cURL (bash/cmd/PowerShell), and `browser.json` into `GoogleBrowserSession`; adds `attachDriveHeaders()`. |
| `lib/features/archiver/innertube_playlist_client.dart` | Zero-OAuth `WEB` (`FEplaylist_aggregation`) + `WEB_REMIX` (`FEmusic_liked_playlists`) playlist client, `VL` normalization, both `playlistVideoRenderer` & `musicResponsiveListItemRenderer`, continuations without `browseId` on page 2+, 4× concurrent `player` with `microformat.playerMicroformatRenderer`, dynamic key auto-heal. |
| `lib/features/archiver/thumbnail_processor.dart` | Fetches best thumbnail candidate and resizes/compresses to max `640×480` JPEG (q=78) inside a top-level `Isolate.run` (`processThumbnailInBackground`). |
| `lib/features/archiver/sync_engine.dart` | Pure SQLite + local `thumbs/` reconciliation engine. Enforces tombstone protection and smart fast sync (skips `player` for healthy already-archived entries unless `deepRefresh: true`). Returns `semanticHash` + `changed`. |
| `lib/features/archiver/drive_web_client.dart` | Pure-Dart `clients6.google.com/drive/v2internal` backend client using `GoogleBrowserSession.driveApiKey` (captured silently by `YtmLoginActivity` from `drivefrontend-pa` traffic) with Desktop-UA HTML scrape fallback, `findOrCreateFolder`, `findFileInFolder`, streaming 256 KB resumable `uploadOrUpdateArchive`, streamed `downloadFile`, and `deleteFile` (trash). |
| `lib/features/uploader/ytm_upload_client.dart` | 2-step resumable YT Music uploader (`256 KB` `RandomAccessFile` chunks, `409` dedup, `maxRetries = 6` exponential backoff + jitter `0–3 s`, `429 Retry-After`, `401/403` immediate pause). |
| `lib/features/uploader/ytm_library_client.dart` | Paginated `FEmusic_library_privately_owned_tracks` reader, delete endpoint, and Unicode-safe local-vs-cloud matching index. |
| `lib/features/uploader/audio_converter.dart` | Dispatches transcoding to Android `MediaCodec` MethodChannel or desktop `ffmpeg` CLI (`320 kbps` AAC-LC `.m4a`). |
| `android/.../AudioConverter.kt` | Zero-copy `ByteBuffer` `MediaCodec` pump (non-blocking `0L` dequeue, `2 ms` idle-only wait, full decoder queue saturation, monotonic PTS, 320 kbps AAC-LC via `c2.android.aac.encoder`). |
| `android/.../AndroidMediaScanner.kt` | Iterative SAF tree scan, `MediaStore.Audio` scan (`>= 500 KB`, `> 45 s` filter applied in Dart queue for bulk scans), zero-copy `MediaStore.DATA` POSIX reads, native ARMv8 BoringSSL `MessageDigest("SHA-256")`. |
| `android/.../MainActivity.kt` | Thread pools (`ioExecutor = 6`, `convertExecutor = 4`), all 5 MethodChannels, `MediaStore.Downloads` `IS_PENDING` writer with reinstall `SecurityException` consent flow (`createWriteRequest` / `RecoverableSecurityException`). |

---

## Android MethodChannel Contracts

| Channel Name | Method | Args | Return |
| :--- | :--- | :--- | :--- |
| `dev.voidspace.tubevault/cookies` | `launchYtmLogin` | `{ clearCookies: bool }` | `{ cookie, youtubeCookie, driveCookie, visitorId, authUser, driveAuthUser, userAgent }` or `null` |
| `dev.voidspace.tubevault/cookies` | `clearCookies` | none | `bool` |
| `dev.voidspace.tubevault/audio_converter` | `isAvailable` | none | `bool` |
| `dev.voidspace.tubevault/audio_converter` | `convertToM4a` | `{ inputPath, outputPath, bitrateBps }` | `String` (output path) |
| `dev.voidspace.tubevault/media_scanner` | `pickAndScanFolder` | none | `List<{ uri, fileName, sizeBytes, durationMs, relativeFolder, title, artist, album, localPath }>` or `null` |
| `dev.voidspace.tubevault/media_scanner` | `scanMediaLibrary` | none | `List<...>` |
| `dev.voidspace.tubevault/media_scanner` | `copyUriToTemp` | `{ uri, fileName }` | `String` (staged cache path) |
| `dev.voidspace.tubevault/media_scanner` | `sha256File` | `{ path }` | `String` (lowercase hex SHA-256) |
| `dev.voidspace.tubevault/wakelock` | `enable` / `disable` | none | `bool` |
| `dev.voidspace.tubevault/archive` | `writeDownloadsArchive` | `{ sourcePath, fileName }` | `{ uri, path, sizeBytes }` |
| `dev.voidspace.tubevault/archive` | `getDownloadsArchiveInfo` | `{ fileName }` | `{ uri, path, sizeBytes, modifiedMs }` or `null` |
| `dev.voidspace.tubevault/archive` | `shareFile` | `{ pathOrUri, mimeType }` | `bool` |

---

## Performance & Concurrency Invariants

1. **Top-level `Isolate.run` only:** Never pass an inline closure inside a `Notifier`/`Controller` method to `Isolate.run` — Dart captures `this` (`Ref`/`ProviderContainer`) and crashes with `object is unsendable`. All isolate functions (`copyAudioTagsInBackground`, `sha256FileInBackground`, `processThumbnailInBackground`, `buildArchiveZipInBackground`, `preflightAndExtractArchiveInBackground`) are top-level functions accepting only plain strings/primitives/DTOs.
2. **Thread pool isolation (`MainActivity.kt`):** `ioExecutor` (6 threads) serves MediaStore scans, SAF staging, native SHA-256, and archive writes; `convertExecutor` (4 threads) serves `AudioConverter.kt` transcoding so slow converts never block I/O or uploads.
3. **Zero-copy reads & streaming I/O:** Direct `MediaStore.DATA` POSIX reads avoid double-copying ~47 GB on nearly-full flash storage; `YtmUploadClient` and `DriveWebClient` stream `256 KB` `RandomAccessFile` chunks; `ArchiveService` uses `ZipFileEncoder.store` (level 0) for JPEGs so ~180 MB archives build with minimal RAM.
4. **Decoupled sync side effects:** `SyncEngine` writes only SQLite + `thumbs/` and returns `semanticHash` + `changed`. `ArchiveController` reacts behind a FIFO async mutex (`_mutexTail`), so slow/failed Drive sync never blocks YT Music uploads or corrupts local archives.

---

## Zero-Secret CI/CD

`.github/workflows/build-release.yml` runs `flutter analyze`, `flutter test`, and builds Android APKs + Windows x64 `.zip` with **zero secrets, zero `--dart-define` flags, and zero required GitHub Actions variables**.
