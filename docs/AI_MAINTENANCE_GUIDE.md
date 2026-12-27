# AI & Future Maintainer Troubleshooting Guide

If YouTube, Google Auth, or Android changes something in 2–3 years, point your coding agent directly to this file alongside `docs/ARCHITECTURE.md` and the knowledge graph in `graphify-out/` (`GRAPH_REPORT.md` / `graph.json` — **1,037 nodes, 1,484 edges, 50 communities**).

---

## Quick Diagnostic Checklist

| Symptom | Most Likely Cause | Where to Look & Fix |
| :--- | :--- | :--- |
| **"This browser or app may not be secure"** during In-App YT Music Login | Google updated WebView / Client Hints checks or UA stripping rules | `android/.../YtmLoginActivity.kt`. Ensure `WebSettings.getDefaultUserAgent(this)` is used and only `; wv` / `Version/X.X ` are stripped. Check active forks of `Metrolist`, `Echo-Music`, or `LastWave-Native` for updated `LoginScreen.kt` patterns. |
| **Uploads fail with `401` / `403`** | Expired browser cookies OR `SAPISIDHASH` format changed (e.g., appended `_u`, `SAPISID1PHASH`, or `SAPISID3PHASH`) | Capture one live upload on `music.youtube.com` using Chrome DevTools HAR or `kalil0321/reverse-api-engineer`. Compare headers against `lib/core/utils/hash_utils.dart` and `lib/features/uploader/ytm_upload_client.dart`. |
| **Uploads fail with `400` or missing `X-Goog-Upload-URL`** | YouTube changed upload URL query params, `filename=` encoding, or `X-Goog-Upload-*` protocol headers | Inspect latest `sigma67/ytmusicapi` `ytmusicapi/mixins/uploads.py`. Update `uploadSong()` in `ytm_upload_client.dart`. |
| **Cloud Library tab is empty / Cloud Scan finds 0 songs** | YouTube rotated the InnerTube web API key (`AIzaSy...`), `clientVersion`, or `musicShelfRenderer` JSON path | `YtmLibraryClient.refreshClientConfig()` auto-heals rotated `INNERTUBE_API_KEY` / `INNERTUBE_CLIENT_VERSION` / `VISITOR_DATA` once per fetch from `music.youtube.com` HTML. If still broken, compare against `sigma67/ytmusicapi` `constants.py` (`YTM_PARAMS_KEY`), `mixins/uploads.py`, and `parsers/uploads.py`. Update `lib/features/uploader/ytm_library_client.dart`. |
| **Step 2 Firestore creation returns `403` / `404`** | New GCP project IAM / `serviceusage` propagation lag, OR Cloud Resource Manager ToS not accepted once | `lib/features/archiver/firestore_rest_client.dart` already polls `:enable` LRO and retries `createDatabase` 6×. Fallback: tap `Find My Projects` and pick an already-active Firebase project, or create Firestore once in Firebase Console. |
| **Google OAuth sign-in says "Access blocked" or expires after 7 days** | OAuth Consent Screen is in **Testing** mode (100 test-user cap + 7-day refresh token expiry) | Either add the user's Gmail under *Google Auth Platform → Audience → Test users*, submit the app for Google OAuth Verification (requires privacy policy + demo video), **or** have each user import their own free Desktop OAuth JSON (`Import OAuth JSON` under Advanced). |
| **Gradle download hangs on Windows** | Java tries IPv6 before IPv4 | Set `$env:JAVA_TOOL_OPTIONS = "-Djava.net.preferIPv4Stack=true"` before running `flutter build apk`. |
| **JDK 17 `lintVitalAnalyzeRelease` crashes with `List.removeLast()`** | Newer AndroidX/plugin Javadoc triggers an AGP lint bug on JDK 17 (missing JDK 21 `SequencedCollection`) | Upgrade JDK to 21, OR scope-disable `lintVitalAnalyzeRelease` only for the offending library subproject in `android/build.gradle.kts`. |
| **Folder scan misses a file on Android** | File extension not in whitelist, or MediaStore hasn't indexed newly copied files | Check `audioExtensions` in `android/.../AndroidMediaScanner.kt` and `AudioConverterService.convertibleExtensions` in `audio_converter.dart`. |
| **Converted `.m4a` fails on unusual `.wav`** | Exotic WAV codec (ADPCM, GSM, >48 kHz multi-channel) unsupported by device's `MediaExtractor`/`MediaCodec` | Inspect `android/.../AudioConverter.kt` (`normalizeToPcm16`). Test with `adb logcat -d *:E`. |

---

## Re-Verifying Private YouTube Music Endpoints

Whenever YouTube changes its private web API:
1. Log into `https://music.youtube.com` in Chrome on desktop.
2. Open **DevTools (`F12`) → Network**, enable **Preserve log**, and upload a single tiny `.mp3` (or browse `/library/uploaded_songs`).
   - *Automated alternative:* run [`kalil0321/reverse-api-engineer`](https://github.com/kalil0321/reverse-api-engineer) against `music.youtube.com` in agent/manual mode to produce a fresh typed client diff.
3. Also check [`sigma67/ytmusicapi`](https://github.com/sigma67/ytmusicapi) (`ytmusicapi/mixins/uploads.py`, `constants.py`, `helpers.py`, `parsers/uploads.py`).
4. Strip ALL personal cookies/tokens before committing any notes or test fixtures!

---

## Important Design Invariants (Do Not Break!)

1. **Tombstone Protection (`sync_engine.dart`):** Never overwrite archived video `title`, `description`, `channelTitle`, `publishedAt`, or `thumbnailSha256` when YouTube reports `"Deleted video"`, `"Private video"`, or drops the item from `videos.list` / `playlistItems.list`.
2. **Separated Firestore Thumbnails:** Always keep raw `bytesValue` images in `playlists/{playlistId}/thumbnails/{videoId}`, **never** embedded inside `videos/{videoId}`.
3. **Original File Safety (`providers.dart`):** Never modify or delete user audio files. Hash the **original** file before transcoding so SHA-256 deduplication prevents re-converting already-uploaded tracks. Clean up both `tempConverted` and `tempStaged` in `finally` blocks AND on app startup.
4. **Live Queue Toggling (`providers.dart`):** Inside `startQueue()`, always re-read `state.items[i]` before starting each track so unchecking a song mid-batch skips it immediately.
5. **No Secrets in Git:** Keep `client_secret_*.json` strictly in GitHub Actions Secrets (`GOOGLE_OAUTH_CLIENT_ID`, `GOOGLE_OAUTH_CLIENT_SECRET`) or local `--dart-define` flags.
