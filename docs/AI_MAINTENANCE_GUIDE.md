# AI & Future Maintainer Troubleshooting Guide (v2.0)

If YouTube, Google Drive, or Android changes something in 2–3 years, point your coding agent directly to this file alongside:
- [docs/ARCHITECTURE.md](ARCHITECTURE.md)
- [docs/ARCHIVE_FORMAT.md](ARCHIVE_FORMAT.md)
- [docs/DRIVE_INTERNAL_API.md](DRIVE_INTERNAL_API.md)
- `graphify-out/GRAPH_REPORT.md` & `graphify-out/graph.json`

> **Legacy v1.x:** OAuth/Firestore/Data API v3 code is preserved at tag `v1.0.0` / branch `release/v1.x` and completely removed from `main`.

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
