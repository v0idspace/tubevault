<div align="center">

<img src="docs/logo.svg" alt="TubeVault" width="96" height="96" />

# TubeVault

**Back up your YouTube playlists before videos disappear — and upload your local music library to YouTube Music.**

One native app for **Android** and **Windows**. One sign-in. No API keys, no Firebase, no cloud setup.

[![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows-121620?style=flat-square&logo=flutter&logoColor=54C5F8)](#build-from-source)
[![Setup](https://img.shields.io/badge/OAuth%20%2F%20Firebase-none%20needed-2EA043?style=flat-square)](#how-it-works)
[![Archive](https://img.shields.io/badge/backup-.tvault.zip-FF8A50?style=flat-square)](docs/ARCHIVE_FORMAT.md)

[Features](#what-it-does) · [How It Works](#how-it-works) · [Audio Formats](#audio-formats) · [Build](#build-from-source) · [Docs](#documentation)

</div>

---

## What It Does

TubeVault is a lightweight Flutter app with **two jobs**:

### 1. Archive YouTube Playlists & Catch Deleted Videos
Songs vanish from playlists all the time due to copyright claims or deletions — leaving behind only `"Deleted video"` with no clue what used to be there.

- Saves each video's **title, description, channel, publish date, duration, view/like counts, tags, and URL**.
- Stores the actual **640×480 JPEG thumbnail image** locally (not just a link that dies with the video).
- **Never overwrites saved info** when a video later turns deleted, private, region-blocked, or removed — and lists them together in the **Downed** tab so you can search for them again.
- Keeps everything in a single portable file: **`tubevault-archive.tvault.zip`** (~180 MB typical for 5,000 entries), saved in `Downloads/TubeVault/` for easy sharing, importing, or optional Google Drive sync.

### 2. Upload Local Music to YouTube Music
There is no official Android or Windows app for bulk-uploading personal music files to `music.youtube.com`.

- Scans your entire **Music Library** or **nested folders** automatically (filtering out short ringtones and sound effects on bulk scans).
- **Skips duplicates across devices** by scanning what is already in your YouTube Music cloud library and unchecking matches automatically.
- **Auto-converts unsupported formats** (`.wav`, `.aiff`, `.opus`, `.aac`, `.amr`) to **320 kbps AAC `.m4a`** using hardware acceleration on Android (`ffmpeg` on Windows) — originals are never touched, and temp files are deleted right after upload.
- Supports **parallel uploads**, live queue toggling, smart auto-follow scrolling, and screen wake-lock for large libraries.

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/playlists.png" alt="Playlists archive" width="19%" />
  <img src="docs/screenshots/downed.png" alt="Downed videos detector" width="19%" />
  <img src="docs/screenshots/upload.png" alt="YouTube Music uploader" width="19%" />
  <img src="docs/screenshots/library.png" alt="Cloud uploads library" width="19%" />
  <img src="docs/screenshots/accounts.png" alt="Account and Drive backup" width="19%" />
</p>

---

## How It Works

1. **Sign in once** (Android uses a built-in login screen; Windows uses pasted browser headers or `browser.json` — zero WebView overhead during daily use).
2. **Sync playlists** to save metadata + thumbnails locally into SQLite and `Downloads/TubeVault/tubevault-archive.tvault.zip`.
3. **Upload music** directly from your device to your private YouTube Music library.
4. **Move between devices** by sharing/importing the `.tvault.zip` file — or enable built-in **Google Drive sync** powered by the same single login *(verified live on Android; see [docs/DRIVE_INTERNAL_API.md](docs/DRIVE_INTERNAL_API.md))*.

> **No developer keys required:** Anyone can install, fork, or compile TubeVault with zero Google Cloud project, zero OAuth client JSON, zero Firebase setup, and no 100-user testing cap.

---

## Audio Formats

| Format | What Happens | Quality & Tags |
| :--- | :--- | :--- |
| `.mp3`, `.m4a`, `.ogg`, `.wma` | Uploaded untouched | Tags & cover art preserved 100% |
| `.flac` | Uploaded untouched | Original archived in Google Takeout; streams as 256 kbps AAC |
| `.wav`, `.aiff`, `.aac`, `.opus`, `.amr` | Auto-converted → temp 320 kbps `.m4a` | Best-effort tag & cover copy; original untouched |
| Embedded lyrics (`USLT`/`SYLT`) | — | Ignored by YouTube Music servers |

---

## Build From Source

No secrets or `--dart-define` flags are needed.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release        # Android
flutter build windows --release    # Windows
```

Pre-built Android APKs and Windows `.zip` packages are also produced automatically on every push/tag via GitHub Actions (`.github/workflows/build-release.yml`).

---

## Documentation

- **[Architecture](docs/ARCHITECTURE.md)** — system design, login state machine, MethodChannels, and concurrency rules
- **[Archive Format](docs/ARCHIVE_FORMAT.md)** — `.tvault.zip` layout, JSON schema, merge rules, and safety checks
- **[Drive Internal API](docs/DRIVE_INTERNAL_API.md)** — `v2internal` backend sync contract & live verification checklist
- **[Maintenance Guide](docs/AI_MAINTENANCE_GUIDE.md)** — troubleshooting runbook for maintainers and AI coding agents

> Legacy v1.x (which used OAuth + Data API v3 + Firestore) is kept as source only at tag `v1.0.0` / branch `release/v1.x`.

## Disclaimer

TubeVault uses undocumented YouTube Music, YouTube InnerTube, and Google Drive web endpoints with your own signed-in session. Upstream changes by Google may require periodic updates. Never commit cookies, `browser.json`, or `.har` captures.
