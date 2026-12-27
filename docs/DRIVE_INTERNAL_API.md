# Google Drive Internal Web API (`v2internal`)

> **Verification Status — Verified Live on Android (2026-12-28):**
> Verified end-to-end on Xiaomi 12 (`Android 14`): one-login captured `Playlists`, `YT Music`, `Drive` cookies, **and** Drive's dynamic 39-char web API key via `YtmLoginActivity.shouldInterceptRequest()` (intercepting `drivefrontend-pa.clients6.google.com/v1/apps:list?key=...`).
> That exact key unlocked **`clients6.google.com/drive/v2internal/files`** and **`/upload/drive/v2internal/files?uploadType=resumable`** immediately — creating `TubeVault/` and uploading **`tubevault-archive.tvault.zip` (`39.5 MB`)** with zero OAuth and zero UI scraping.
>
> Key fixes discovered during live verification:
> 1. **`HashUtils.buildSapisidHash()`** must sign `SAPISIDHASH`, `SAPISID1PHASH`, and `SAPISID3PHASH` with their own distinct cookies (`SAPISID`, `__Secure-1PAPISID`, `__Secure-3PAPISID`).
> 2. **Drive's `v2internal` API key is loaded dynamically by JS**, not present in `my-drive` initial HTML (all 8 inline `AIzaSy...` keys in HTML returned `403 accessNotConfigured`). `YtmLoginActivity` now captures it silently during `HOP_DRIVE` and stores it in `GoogleBrowserSession.driveApiKey`.
> 3. **HTML scrape fallback (`DriveWebClient.refreshConfig`)** still runs for desktop sessions where `driveApiKey` is empty, using a Desktop UA and matching `AIzaSy...` before checking redirect host/sign-in title (signed-in `my-drive` HTML contains `"accounts.google.com/ServiceLogin"` in the account-switcher menu).

## Why Web Backend (`v2internal`) Instead of Drive App API or OAuth?
- **Official Drive REST API v3** requires Google Cloud OAuth consent verification (or 100-test-user cap + 7-day token expiry).
- **Android Google Drive app's private API** uses Play Services tokens cryptographically bound to Google's signing key — unusable by third-party apps.
- **Drive Web UI scraping** breaks on every CSS/DOM refactor.
- **Drive Web Backend (`clients6.google.com/drive/v2internal`)** speaks structured JSON REST + standard Google resumable uploads using the **exact same browser cookie session** captured during TubeVault's one login.

## Authentication Headers

Generated via `HashUtils.buildGoogleAuthHeaders(..., include1P3P: true)` in `lib/core/utils/hash_utils.dart`:

```text
Origin: https://drive.google.com
Referer: https://drive.google.com/
Cookie: <driveCookie captured from drive.google.com (includes host-only OSID)>
Authorization: SAPISIDHASH <ts>_<sha1> SAPISID1PHASH <ts>_<sha1> SAPISID3PHASH <ts>_<sha1>
X-Goog-AuthUser: <driveAuthUser parsed from /drive/u/<idx>/, default "0">
X-Drive-First-Party: DriveWebUi
User-Agent: <exact WebView/browser UA captured at login>
```

The public web API key (`AIzaSy...`, 39 chars) is scraped dynamically on demand by `DriveWebClient.refreshConfig()` from `GET https://drive.google.com/drive/u/{authUser}/my-drive` — no static key hardcoded.

## Endpoints Used

| Operation | Method & URL | Notes |
| :--- | :--- | :--- |
| Config / API key | `GET https://drive.google.com/drive/u/{u}/my-drive` | Scrapes `"AIzaSy[0-9A-Za-z_-]{33}"`; rejects ServiceLogin / `/challenge/` redirects |
| Session probe | `GET https://clients6.google.com/drive/v2internal/about?fields=user(emailAddress),quotaBytesTotal&key=...` | Checks HTTP 200 and non-HTML JSON |
| Find folder | `GET /drive/v2internal/files?q=mimeType = 'application/vnd.google-apps.folder' and title = 'TubeVault' and trashed = false` | Single-quote escaped |
| Create folder | `POST /drive/v2internal/files?fields=id,title&key=...` | Body: `{"title":"TubeVault","mimeType":"application/vnd.google-apps.folder"}` |
| Find archive | `GET /drive/v2internal/files?q='<folderId>' in parents and title = 'tubevault-archive.tvault.zip' and trashed = false` | Reads `id,title,fileSize,modifiedDate,md5Checksum` |
| Start create upload | `POST https://clients6.google.com/upload/drive/v2internal/files?uploadType=resumable&fields=...&key=...` | Headers: `x-upload-content-type: application/zip`, `x-upload-content-length: <bytes>`; reads `Location` header |
| Start overwrite upload | `PUT https://clients6.google.com/upload/drive/v2internal/files/{fileId}?uploadType=resumable&fields=...&key=...` | Overwrites single rolling zip in place |
| Stream upload body | `PUT {Location}` | Streams `256 KB` `RandomAccessFile` chunks (`content-type: application/zip`, `content-length: <bytes>`) |
| Stream download | `GET /drive/v2internal/files/{fileId}?alt=media&key=...` | Streams straight to `*.tvault.zip.tmp` before pre-flight validation |
| Trash file | `POST /drive/v2internal/files/{fileId}/trash?key=...` | Ignores `404` |

## Conflict Handling & Failure Isolation

1. **Serialized in `ArchiveController`:** All local rebuilds, imports, Drive syncs, and restores run inside a FIFO async mutex (`_mutexTail`).
2. **Pull-Merge-Push:** If Drive's `modifiedDate` differs from `BackupConfig.driveSyncedModifiedTime`, TubeVault downloads the remote zip to `*.tmp`, runs full dry-run zip-slip/bomb/schema validation, merges non-destructively into SQLite + `thumbs/`, rebuilds the local rolling zip, and only then pushes back. If validation fails, push aborts without overwriting Drive or mutating SQLite.
3. **Hard Fallback:** Drive errors **never** stop YT Music uploads, cloud library scanning, playlist syncing, or local `Downloads/TubeVault/tubevault-archive.tvault.zip` export/share/import.

## Live Verification Checklist (Once Signed In)

1. Open Chrome DevTools (`F12`) → **Network** on `https://drive.google.com/drive/my-drive` (Preserve log enabled).
2. Create a folder and upload a small `.zip` file.
3. Verify:
   - Exact host (`clients6.google.com` vs `www.googleapis.com` / `content.googleapis.com`).
   - Whether `key=` query param or additional headers (e.g., `x-goog-ext-*`, `x-client-data`, `x-json-requested`, `x-drive-first-party`) or `openDrive` / `reason` query params are required.
   - Exact response JSON keys (`id`, `title`, `fileSize`, `modifiedDate`, `md5Checksum` — v2internal uses `title`/`modifiedDate`, v3 uses `name`/`modifiedTime`; `_parseFileInfo` accepts both).
   - Whether `PUT /upload/drive/v2internal/files/{id}?uploadType=resumable` succeeds or requires `PATCH`.
   - Whether `POST /files/{id}/trash` matches the current web delete/trash mutation.
4. Strip ALL cookies, session IDs, API keys tied to personal headers, and personal file IDs before committing updated fixtures.

## Troubleshooting Common Failures

| Symptom | Likely Cause | Fix |
| :--- | :--- | :--- |
| `401` / `403` on `/files` or `/about` | Expired `driveCookie`, missing host-only `OSID`, wrong `driveAuthUser`, or changed `SAPISIDHASH` format | Re-run **Accounts → Sign In** (or desktop **Attach Drive Cookies**). Verify `driveAuthUser` matches `/drive/u/<idx>/`. |
| HTTP `200` returning HTML (`<!DOCTYPE html>...`) | Redirect to `ServiceLogin`, consent wall, or bot/challenge check | Do **not** retry blindly; re-login once or fall back to local `Downloads/TubeVault/` export + Share. |
| `400` on upload init or missing `Location` header | `v2internal` changed upload parameter/method (`PUT` vs `PATCH`) or `x-upload-content-*` headers | Capture one live upload in DevTools HAR and update `uploadOrUpdateArchive()` in `drive_web_client.dart`. |
| `driveCookie` empty after Android login | 4 s Drive hop timed out, redirected to 2FA/challenge, or user pressed Back mid-hop | Normal by design — YT Music & Playlists stay logged in; retry Sign In later when network is fast. |
