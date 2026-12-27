# TubeVault Archive Format (`.tvault.zip`)

TubeVault stores all archived playlists, video metadata, upload dedup hashes, and raw 640×480 JPEG thumbnails inside a single portable rolling ZIP archive named:

```text
tubevault-archive.tvault.zip
```

- **Android (API 29+):** `Download/TubeVault/tubevault-archive.tvault.zip` (via `MediaStore.Downloads` with `IS_PENDING` atomic publishing)
- **Android (API 24–28):** `<externalFilesDir>/Download/TubeVault/tubevault-archive.tvault.zip`
- **Windows:** `<USER>\Downloads\TubeVault\tubevault-archive.tvault.zip`
- **Google Drive (optional):** `TubeVault/tubevault-archive.tvault.zip` (overwritten in place)

## Estimated Size (5,000 Combined Playlist Entries)

| Component | Typical Size | Notes |
| :--- | :--- | :--- |
| `thumbs/*.jpg` (640×480, q=78, `store` level 0) | ~125–225 MB (~175 MB typical) | Deduplicated when the same `videoId` appears across playlists |
| `data.json` (gzip) | ~2.5–4 MB | Full metadata, descriptions, tags, upload ledger |
| `manifest.json` (gzip) | < 1 KB | Counts, schema version, `semanticHash` |
| **Total** | **~130–230 MB (~180 MB typical)** | ~1.2% of a free 15 GB Google Drive account |

## Internal ZIP Layout

```text
tubevault-archive.tvault.zip
├── manifest.json            # gzip (level 1)
├── data.json                # gzip (level 1)
└── thumbs/                  # store (level 0 — already JPEG compressed, zero RAM buffering!)
    ├── dQw4w9WgXcQ_a1b2c3d4e5f6.jpg
    └── ...
```

Thumbnail entry names match `ThumbCache.entryFileName(videoId, thumbnailSha256)`: `<safeVideoId>_<first12Sha256>.jpg`.

## `manifest.json` Schema (`schemaVersion = 1`)

```json
{
  "schemaVersion": 1,
  "appVersion": "2.0.0",
  "semanticHash": "<64-char lowercase SHA-256 hex>",
  "exportedAt": "2026-12-28T00:00:00.000Z",
  "playlistCount": 12,
  "videoCount": 5000,
  "thumbCount": 4980,
  "missingThumbCount": 20
}
```

- `schemaVersion`: Must equal `ArchiveManifest.currentSchemaVersion` (`1`). Unknown versions are rejected cleanly before touching SQLite.
- `missingThumbCount`: Count of videos referencing a `thumbnailSha256` whose JPEG file was absent on disk during export. Exports succeed gracefully rather than failing.

## `data.json` Schema

```json
{
  "playlists": [
    {
      "playlist_id": "PL...",
      "title": "...",
      "description": "...",
      "channel_title": "...",
      "item_count": 100,
      "available_count": 97,
      "downed_count": 3,
      "last_synced_at": "2026-12-28T00:00:00.000Z",
      "is_pinned": 0
    }
  ],
  "videos": [
    {
      "playlist_id": "PL...",
      "video_id": "...",
      "video_url": "https://www.youtube.com/watch?v=...",
      "position": 0,
      "title": "...",
      "description": "...",
      "channel_title": "...",
      "channel_id": "UC...",
      "published_at": "2022-05-01T00:00:00.000Z",
      "added_to_playlist_at": null,
      "duration_iso": "",
      "duration_seconds": 215,
      "view_count": 123456,
      "like_count": 0,
      "tags": "tag1\u001ftag2",
      "category_id": "Music",
      "license": "",
      "region_blocked": "",
      "status": "available",
      "status_reason": "",
      "first_seen_at": "2026-01-01T00:00:00.000Z",
      "last_seen_available_at": "2026-12-28T00:00:00.000Z",
      "last_checked_at": "2026-12-28T00:00:00.000Z",
      "downed_at": null,
      "thumbnail_width": 640,
      "thumbnail_height": 480,
      "thumbnail_bytes": 36000,
      "thumbnail_mime": "image/jpeg",
      "thumbnail_sha256": "<64-char sha256>"
    }
  ],
  "uploadHistory": [
    {
      "sha256": "<64-char sha256>",
      "file_name": "track.mp3",
      "size_bytes": 4200000,
      "uploaded_at": "2026-12-28T00:00:00.000Z",
      "status": "succeeded"
    }
  ]
}
```

### Privacy Guarantee: `upload_history.file_path`
Device-local paths (e.g., `/storage/emulated/0/Music/...` or `D:\Music\...`) are:
1. **Stripped on export** (`LocalDb.getAllUploadHistoryForExport()` + `buildArchiveZipInBackground()`).
2. **Never imported** (`file_path` forced to `''` for new rows).
3. **Preserved locally** via `ConflictAlgorithm.ignore` when the same `sha256` already exists on the current device.

## `semanticHash` Formula

`LocalDb.computeSemanticHashFromData()` sorts `playlists` by `playlistId`, `videos` by `(playlistId, videoId)`, and `uploadHistory` by `sha256`, encodes a canonical JSON payload **excluding volatile timestamps** (`lastCheckedAt`, `lastSeenAvailableAt`, `lastSyncedAt`, `exportedAt`), and takes SHA-256 hex.

Result: running **Sync All** with no metadata/status/thumbnail/upload changes produces the **exact same `semanticHash`**, skipping rebuilding and re-uploading the ~180 MB archive.

## Deterministic Non-Destructive Merge Rules (`LocalDb.mergeVideoSnapshots`)

When merging `local` and `incoming` snapshots for `(playlistId, videoId)`:
1. **Rich Metadata Protection:** A snapshot with real metadata (`VideoSnapshot.hasRichMetadata == true`) is **never** overwritten by a tombstone stub (`"Deleted video"`, `"Private video"`, empty metadata).
2. **Two Rich Snapshots:**
   - If one is healthy and the other is downed, keep the healthy one's metadata.
   - If both are healthy, prefer the one with the newer `lastCheckedAt`.
   - If both are downed, prefer the longer `description`.
3. **Monotonic Fields:** `firstSeenAt = min`, `lastSeenAvailableAt = max`, `lastCheckedAt = max`, `viewCount = max`, `likeCount = max`, `tags = sorted union`, `regionBlocked = sorted union`.
4. **Thumbnail Retention:** Keeps local thumbnail if present; otherwise adopts incoming `thumbnailSha256` (and copies missing JPEG from `thumbs/`).
5. **Status & `downedAt`:** Newer `lastCheckedAt` determines current `status` / `statusReason`; `downedAt` is cleared if restored to `available`, otherwise earliest recorded `downedAt`.
6. **Playlist Counters:** Always recomputed from merged `videos` map.

## Safety & Atomic Write Guarantees (`ArchiveService`)

### Export
1. Writes `tubevault-archive.tvault.zip.tmp` using streaming `ZipFileEncoder`.
2. Re-opens `.tmp` via `_preflightValidateZip()` verifying counts and `semanticHash`.
3. Atomically replaces the staged archive, then publishes to `MediaStore.Downloads` (`IS_PENDING = 1 -> 0`) or Windows `Downloads\TubeVault\*.tmp -> rename`.

### Import Dry-Run Pre-Flight (Runs Before Touching SQLite or `thumbs/`)
- Rejects symbolic links (`entry.isSymbolicLink`).
- Rejects absolute paths, `~`, Windows drive letters (`C:`), and `..` segments (zip-slip protection).
- Hard caps: `100,000` entries max, `1 MB` `manifest.json`, `200 MB` `data.json`, `1 MB` per thumbnail, `2 GB` total uncompressed — enforced on **both** ZIP headers AND actual written byte counts during extraction.
- Validates `manifest.json` (`schemaVersion == 1`) and confirms `playlists.length` & `videos.length` match manifest counts before calling `LocalDb.importMerge()`.
