# AI & Future Maintainer Troubleshooting Guide (v2.0)

If YouTube, Google Drive, or Android changes something in 2–3 years, point your coding agent directly to this file alongside:
- [docs/ARCHITECTURE.md](ARCHITECTURE.md)
- [docs/ARCHIVE_FORMAT.md](ARCHIVE_FORMAT.md)
- [docs/DRIVE_INTERNAL_API.md](DRIVE_INTERNAL_API.md)
- `graphify-out/GRAPH_REPORT.md` & `graphify-out/graph.json`

> **Legacy v1.x:** OAuth/Firestore/Data API v3 code is preserved at tag `v1.0.0` / branch `release/v1.x` and completely removed from `main`.

---

## Future Breakpoints — Risk Matrix & AI Repair Playbooks (2027–2029+)

When diagnosing a broken build years from now, start with the highest-risk layer below and read the linked source files before editing. **First verify cookie expiry is not the cause** (Google web sessions naturally expire every few weeks/months; tapping **`Accounts → Re-sign in`** refreshes them without code changes).

### 1. Google Drive Web Sync (`clients6.google.com/drive/v2internal`) — **Medium–High Risk (6–24 mo)**
- **Observed migration trend (2026-12-28):** Drive Web already routes calls like `POST /v1/apps:list` and `POST /v1/sharedDrives:list` to **`drivefrontend-pa.clients6.google.com`**, sending extra headers:
  `x-goog-drive-client-version`, `x-goog-ext-472780938-jspb`, `x-goog-fieldmask`, `x-server-token`.
  `clients6.google.com/drive/v2internal/files` and `/upload/drive/v2internal/files?uploadType=resumable` still work using the same dynamic 39-char `key=` captured from `drivefrontend-pa`.
- **Expected failure modes:**
  1. `403 accessNotConfigured` / `unregistered callers` → `session.driveApiKey` is empty or rotated; re-check `shouldInterceptRequest` in `YtmLoginActivity.kt` (currently matches `clients6.google.com` / `googleapis.com` with `key=AIzaSy...`).
  2. `404` / `410` / `400` on `/drive/v2internal/files` → Google retired `v2internal`; migrate `DriveWebClient` (`lib/features/archiver/drive_web_client.dart`) to `drivefrontend-pa.clients6.google.com/v1/*` (or whichever host Drive Web calls).
  3. `403` even with valid key & cookies → Google began enforcing `x-server-token`, `x-goog-drive-client-version`, or `x-goog-ext-*-jspb`; capture them in `YtmLoginActivity.shouldInterceptRequest()` (or DevTools HAR) and pass through `DriveWebClient._headers()`.
  4. `403` / `400` on `Authorization` → verify `HashUtils.buildSapisidHash(..., include1P3P: true, rawCookie: cookie)` still signs `SAPISIDHASH`, `SAPISID1PHASH`, and `SAPISID3PHASH` with their own distinct cookies (`SAPISID`, `__Secure-1PAPISID`, `__Secure-3PAPISID`).
  5. HTTP `200` returning HTML (`<title>Google Drive: Sign-in</title>` or `/challenge/`) → session/bot check; re-login once or fall back to local `.tvault.zip`.
- **Fastest live re-discovery playbook:**
  - Add temporary `Log.i("TubeVaultDriveProbe", ...)` inside `YtmLoginActivity.shouldInterceptRequest()` logging **only** `method`, `host`, `path`, `queryParameterNames`, and `requestHeaders.keys` (lowercase header **names**, never values/cookies!).
  - Tap **`Accounts → Re-sign in`** (preserves existing WebView cookies while `account.isConnected` is true — no password re-entry needed!) and read `adb logcat -d -s TubeVaultDriveProbe`.
  - Remove the temporary `Log.i` lines once fixed.
- **Files:** `lib/features/archiver/drive_web_client.dart`, `android/app/src/main/kotlin/dev/voidspace/tubevault/YtmLoginActivity.kt`, `android/app/src/main/kotlin/dev/voidspace/tubevault/MainActivity.kt`, `lib/core/utils/hash_utils.dart`, `test/drive_web_client_test.dart`.
- **Reference:** [docs/DRIVE_INTERNAL_API.md](DRIVE_INTERNAL_API.md).

### 2. Android One-Login WebView (`YtmLoginActivity.kt`) — **Medium Risk (1–2 yr)**
- **Expected failure modes:**
  1. `"This browser or app may not be secure"` during Google email/password entry → Google tightened WebView / Client Hints (`Sec-CH-UA`) detection. Compare `YtmLoginActivity.kt` UA cleaning (keeps `WebSettings.getDefaultUserAgent(this)`, strips only `; wv` and `Version/X.X `) against active open-source YouTube Music clients (`Metrolist`, `Echo-Music`, `InnerTune`).
  2. `HOP_YOUTUBE` or `HOP_DRIVE` times out without cookies → increase `HOP_TIMEOUT_MS` / `DRIVE_HOP_TIMEOUT_MS` or update `DRIVE_URL` / redirect URL detection.
  3. `drive.google.com` stops firing XHR requests with `key=AIzaSy...` on `/drive/mobile/my-drive` → switch `wv.settings.userAgentString` to Desktop UA *only* during `HOP_DRIVE` (after `musicCookie` & `youtubeCookie` are captured) or load `https://drive.google.com/drive/my-drive` with `Desktop` mode.
- **Files:** `android/app/src/main/kotlin/dev/voidspace/tubevault/YtmLoginActivity.kt`, `lib/features/auth/auth_screen.dart`.
- **Fallback:** Desktop/Android **`Paste & Verify`** & **`Import browser.json`** always work without WebView.

### 3. YouTube InnerTube Playlist Archiver (`InnertubePlaylistClient`) — **Low–Medium Risk (1–3+ yr)**
- **Expected failure modes:**
  1. `400` / `403` `API_KEY_INVALID` or client version error → check `refreshConfig()` regexes (`"INNERTUBE_API_KEY"`, `"INNERTUBE_CLIENT_VERSION"`, `"VISITOR_DATA"`).
  2. Empty playlist list or missing items → Google renamed `FEplaylist_aggregation` / `FEmusic_liked_playlists` or renderer keys (`playlistRenderer`, `gridPlaylistRenderer`, `musicTwoRowItemRenderer`, `playlistVideoRenderer`, `musicResponsiveListItemRenderer`).
  3. Stuck at page 1 (~100 items) → continuation token path changed (`_extractContinuationToken()`). Keep rule: page 2+ sends `continuation` **without** `browseId`.
  4. `/player` returns `LOGIN_REQUIRED` / bot check / missing description → compare live `POST https://www.youtube.com/youtubei/v1/player` against `parsePlayerResponse()` and `microformat.playerMicroformatRenderer`.
  5. Date off by 1 day in non-UTC timezones → keep date-only `YYYY-MM-DD` normalization to `T00:00:00Z`.
- **Files:** `lib/features/archiver/innertube_playlist_client.dart`, `lib/features/archiver/sync_engine.dart`, `test/innertube_playlist_client_test.dart`, `test/sync_and_archive_test.dart`.

### 4. YouTube Music Uploader & Cloud Library (`YtmUploadClient`, `YtmLibraryClient`) — **Low Risk (2–4+ yr)**
- **Expected failure modes:**
  1. `400` or missing `x-goog-upload-url` header → check latest `sigma67/ytmusicapi` (`ytmusicapi/mixins/uploads.py`, `constants.py`, `helpers.py`).
  2. Cloud Library scan returns `0` tracks → check `FEmusic_library_privately_owned_tracks` tab/shelf/continuation parsers in `ytm_library_client.dart` (compare against `ytmusicapi/parsers/uploads.py`).
  3. Transient `503` / `429` spikes → `YtmUploadClient` already uses `maxRetries = 6`, exponential backoff + jitter (`0–3 s`), and `Retry-After`.
- **Files:** `lib/features/uploader/ytm_upload_client.dart`, `lib/features/uploader/ytm_library_client.dart`, `test/ytm_upload_client_test.dart`.

### 5. Local Storage, `.tvault.zip`, `MediaCodec`, Android Scoped Storage — **Very Low Risk (5+ yr)**
- **Expected failure modes:**
  1. Future Android SDK blocks/changes `MediaStore.Downloads` or `READ_MEDIA_AUDIO` → update `MainActivity.kt` (`writeDownloadsArchive`, `scanMediaLibrary`) and `AndroidManifest.xml`.
  2. `archive` package major upgrade breaks `ZipFileEncoder` / `InputFileStream` / `OutputFileStream` → check `lib/core/storage/archive_service.dart` against `test/sync_and_archive_test.dart`.
  3. New audio codec fails conversion on newer Android → inspect `AudioConverter.kt` (note: `c2.qti.aac.hw.encoder` caps at 192 kbps on Snapdragon; software `c2.android.aac.encoder` handles 320 kbps AAC-LC).
  4. `Invalid argument(s): object is unsendable` → an inline closure inside a class/controller was passed to `Isolate.run`; extract it to a top-level function.
- **Files:** `lib/core/storage/archive_service.dart`, `lib/core/storage/local_db.dart`, `android/app/src/main/kotlin/dev/voidspace/tubevault/MainActivity.kt`, `android/app/src/main/kotlin/dev/voidspace/tubevault/AudioConverter.kt`, `android/app/src/main/kotlin/dev/voidspace/tubevault/AndroidMediaScanner.kt`.

### Agent Verification Loop After Any Fix
```bash
flutter analyze
flutter test
flutter build apk --release   # zero --dart-define secrets needed
```
*(On Windows, set `$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true"` if Gradle hangs on IPv6.)*
If you add/rename/delete files, refresh the knowledge graph via `graphify` (`graphify-out/GRAPH_REPORT.md` & `graph.json`) — never commit `graphify-out/.graphify_root` or any captured cookies/tokens/HAR files.

---

## Quick Diagnostic Checklist

| Symptom | Most Likely Cause | Where to Look & Fix |
| :--- | :--- | :--- |
| **"This browser or app may not be secure"** during Android login | Google changed WebView / Client Hints checks or UA stripping | `android/.../YtmLoginActivity.kt`. Ensure `WebSettings.getDefaultUserAgent(this)` is kept and only `; wv` and `Version/X.X ` are stripped. Check forks of `Metrolist` / `Echo-Music` for updated login patterns. |
| **Playlists sync empty or returns `400`/`403`** | YouTube rotated `INNERTUBE_API_KEY`, `clientVersion`, or `FEplaylist_aggregation` / `playlistVideoRenderer` JSON shape | `InnertubePlaylistClient.refreshConfig()` auto-heals keys once from `www.youtube.com` / `music.youtube.com` HTML. If parsers drift, compare live `/youtubei/v1/browse` & `/player` responses against `lib/features/archiver/innertube_playlist_client.dart`. |
| **Google Drive sync fails (`401`/`403`/HTML/`400`)** | Undocumented `v2internal` schema/header rotation, missing `OSID` cookie, or bot challenge | Read [docs/DRIVE_INTERNAL_API.md](DRIVE_INTERNAL_API.md), capture one live HAR from `drive.google.com`, and update `lib/features/archiver/drive_web_client.dart`. Local `Downloads/TubeVault/tubevault-archive.tvault.zip` remains unaffected. |
| **YT Music uploads fail with `401`/`403`** | Expired cookies or changed `SAPISIDHASH` format | Compare headers against `lib/core/utils/hash_utils.dart` and `lib/features/uploader/ytm_upload_client.dart`. |
| **YT Music uploads fail with `400` or missing `X-Goog-Upload-URL`** | Upstream upload protocol headers or `filename=` changed | Inspect latest `sigma67/ytmusicapi` `ytmusicapi/mixins/uploads.py`. |
| **Transient HTTP `503` upload spikes** | YouTube backend throttling/flakiness during bulk uploads | `YtmUploadClient` already retries `6×` with exponential backoff + jitter (`0–3 s`) and honors `429 Retry-After`. |
| **Cloud Library scan finds 0 songs** | Rotated InnerTube key or changed `FEmusic_library_privately_owned_tracks` continuation shape | Check `lib/features/uploader/ytm_library_client.dart` (note: continuations on page 2+ must NOT resend `browseId`!). |
| **`Invalid argument(s): object is unsendable` crash** | Someone added an inline `Isolate.run(() => ...)` inside a Riverpod controller/class method | Move it to a top-level function taking only plain strings/primitives/DTOs (see `copyAudioTagsInBackground`, `sha256FileInBackground`, `processThumbnailInBackground`, `buildArchiveZipInBackground`). |
| **Archive overwrite fails after app reinstall on Android 11+** | Scoped storage revoked ownership of existing `Download/TubeVault/tubevault-archive.tvault.zip` | `MainActivity.kt` catches `SecurityException` and launches `MediaStore.createWriteRequest()` (`RecoverableSecurityException` on API 29). |
| **Gradle download hangs on Windows** | Java tries IPv6 before IPv4 | Set `$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true"` before `flutter build apk`. |
| **Folder scan misses a track or includes ringtones** | Extension filter or bulk music threshold | Check `audioExtensions` in `AndroidMediaScanner.kt`, `convertibleExtensions` in `audio_converter.dart`, and `UploadQueueController.passesMusicFilter()` (`>= 500 KB` & `> 45 s`). |

---

## Re-Verifying Private Endpoints

1. Sign into `www.youtube.com`, `music.youtube.com`, or `drive.google.com` in desktop Chrome.
2. Open **DevTools (`F12`) → Network → Preserve log** and perform the action once.
   - *Automated option:* [`kalil0321/reverse-api-engineer`](https://github.com/kalil0321/reverse-api-engineer) generates typed diffs from captured sessions.
3. Also cross-check [`sigma67/ytmusicapi`](https://github.com/sigma67/ytmusicapi) for YT Music upload/library changes.
4. **Never commit** captured cookies, HAR files, personal tokens, or personal Drive file IDs.

---

## Critical Invariants (Do Not Break!)

1. **Tombstone Protection (`sync_engine.dart`, `local_db.dart`):** Never overwrite rich archived video metadata with `"Deleted video"`, `"Private video"`, unplayable stubs, or older empty backups.
2. **Privacy of `upload_history.file_path` (`local_db.dart`, `archive_service.dart`):** Always strip `file_path` on archive export, never import foreign `file_path` values, and preserve local `file_path` via `ConflictAlgorithm.ignore`.
3. **Pre-Flight Zip Validation (`archive_service.dart`):** Never extract into `thumbs/` or merge into SQLite until symlinks, zip-slip paths, header sizes, actual extracted sizes, `manifest.json` (`schemaVersion == 1`), and item counts all pass.
4. **Drive Isolation (`providers.dart`):** Drive sync failures must never block or cancel YT Music uploads, cloud dedup, or local SQLite/`Downloads/TubeVault/` archiving.
5. **Single Login Preservation (`YtmLoginActivity.kt`):** Once `musicCookie` + `SAPISID` are captured, timeouts/challenges/crashes/back-press during YouTube or Drive hops still return `RESULT_OK`.
6. **Original Audio Safety:** Never modify or delete user audio files; delete temp converted/staged files in `finally` blocks and on startup.
