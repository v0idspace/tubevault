# TubeVault

Native Flutter app for **Android** and **Windows** (Linux disabled for now) with two core jobs:

1. **YouTube Playlist Archiver & Downed-Video Detector**
   - Uses **Google OAuth 2.0** (system browser + loopback PKCE, no WebView).
   - Fetches playlist items & full metadata (**title, channel, URL, publish date, duration, view/like counts, description, tags, region restrictions**) via YouTube Data API v3 (no comments).
   - Compresses and embeds the **640×480 JPEG thumbnail image itself** (not the URL!) as binary `bytesValue` inside a separate `thumbnails/{videoId}` subcollection in your **own free-tier Firebase Cloud Firestore (Spark plan — 1 GiB free, no credit card)**.
   - Preserves original snapshots forever when videos become `"Deleted video"`, `"Private video"`, copyright-struck, region-blocked, or removed from a playlist — surfacing them in the **Downed** tab with one-tap YouTube/Web search.

2. **YouTube Music Local Library Uploader**
   - Pure-Dart streaming port of `sigma67/ytmusicapi`'s 2-step resumable upload (`https://upload.youtube.com/upload/usermusic/http`) with `jaymoulin/youtube-music-uploader` retry/409-dedup/401-pause safeguards.
   - **One-tap Android In-App Login** (`YtmLoginActivity`, preserving the device's real Chrome User-Agent to avoid Google's WebView block and capturing `HttpOnly` cookies + `VISITOR_DATA` + `SESSION_INDEX`). Windows uses zero-WebView `Paste & Verify` / `Import browser.json`.
   - **Recursive Nested Folder Picker** (Android SAF `ACTION_OPEN_DOCUMENT_TREE`) + one-tap **`Scan Music Library`** (`MediaStore.Audio`).
   - **Cross-Device Cloud Deduplication:** Tap **`Scan Cloud Library`** to index ALL tracks already uploaded to YouTube Music and automatically uncheck duplicates (works across multiple devices!).
   - **Selectable Upload Queue** (toggle songs even while uploading!), live batch counter (`125 / 3500`), queue search filter, **Smart Auto-Follow scroll** (pauses automatically when you scroll away, with a `Follow Current` button), and **screen WakeLock** while uploading.
   - **Auto-convert unsupported audio → 320 kbps AAC-LC `.m4a`** using Android's built-in hardware `MediaCodec` + `MediaMuxer` (or `ffmpeg` on desktop). Original files are never modified; temp files are deleted right after each song AND cleaned up on startup.

## Audio Format & Metadata FAQ
- **Native `.mp3`, `.m4a`, `.ogg`, `.wma`:** Streamed byte-for-byte untouched. **Title, artist, album, track #, year, and embedded album art are preserved 100%.**
- **Native `.flac`:** Streamed untouched. Google archives the original FLAC (accessible via Google Takeout), **but transcodes playback streams to 256 kbps AAC**.
- **Embedded Lyrics (`USLT`/`SYLT`/`.lrc`):** **Ignored by YouTube Music's servers** for personal uploads.
- **Converted formats (`.wav`, `.aiff`, `.aac`, `.opus`, `.amr`):** Transcoded to 320 kbps `.m4a` with best-effort copying of title/artist/album/cover art.

## OAuth & the 100-User Cap
While a Google Cloud OAuth Consent Screen is in **Testing** mode, Google limits logins to **100 manually added test users** and expires refresh tokens every **7 days**.
- For open-source public use with **no user cap and no Google verification**, users simply import their own free Desktop OAuth JSON (`Accounts → Advanced → Import JSON`).
- For private personal builds, inject `GOOGLE_OAUTH_CLIENT_ID` and `GOOGLE_OAUTH_CLIENT_SECRET` via GitHub Actions Secrets or `--dart-define` (never commit plaintext secrets to Git).

## Documentation
- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** — Full architecture, Mermaid diagram, Firestore schema, MethodChannels, and reverse-engineered API specs.
- **[docs/AI_MAINTENANCE_GUIDE.md](docs/AI_MAINTENANCE_GUIDE.md)** — Troubleshooting runbook designed so anyone (or an AI coding agent) can diagnose and fix upstream API/OS breakage years from now.

## Local Build & Test
```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release \
  --dart-define="GOOGLE_OAUTH_CLIENT_ID=..." \
  --dart-define="GOOGLE_OAUTH_CLIENT_SECRET=..."
```
