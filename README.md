# TubeVault

Native, zero-WebView Flutter app for **Android** and **Windows** (Linux support paused for now) with two core jobs:

1. **YouTube Playlist Archiver & Downed-Video Detector**
   - Uses **Google OAuth 2.0** (system browser + loopback PKCE, no WebView).
   - Fetches playlist items & video metadata (**title, channel, URL, publish date, duration, view/like counts, description, tags, region restrictions**) via YouTube Data API v3 (no comments).
   - Compresses and stores the **640×480 JPEG thumbnail image itself** (not the URL!) as binary `bytesValue` inside a separate `thumbnails/{videoId}` subcollection in your **own free-tier Firebase Cloud Firestore (Spark plan)**.
   - Never overwrites archived metadata with `"Deleted video"` / `"Private video"` tombstones — surfaces deleted, copyright-struck, private, region-blocked, and removed songs in the **Downed** tab with one-tap YouTube/Web re-search.

2. **YouTube Music Local Library Uploader**
   - Pure-Dart streaming port of `sigma67/ytmusicapi`'s 2-step resumable upload (`https://upload.youtube.com/upload/usermusic/http`) with `jaymoulin/youtube-music-uploader`'s retry/409-dedup/401-abort safeguards.
   - Accepts pasted **raw headers**, **Chrome multi-line headers**, **Copy as cURL**, or `ytmusicapi`-compatible **`browser.json`**.
   - Supported audio formats: `.mp3`, `.m4a`, `.flac`, `.ogg`, `.wma` (up to 300 MB each). Note: `.wav` is not supported by YouTube Music.
   - Streams SHA-256 hashes for instant duplicate skipping and lets you browse/delete uploaded tracks from `music.youtube.com`.

## Security
No API keys, OAuth secrets, or browser cookies are ever committed to this repository. Credentials are stored exclusively in OS-encrypted secure storage (`Android Keystore` / `Windows Credential Manager`).

## Local Development
```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```
