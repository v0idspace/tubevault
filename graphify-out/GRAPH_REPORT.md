# Graph Report - tubevault  (2026-12-28)

## Corpus Check
- Corpus is ~43,889 words - fits in a single context window. You may not need a graph.

## Summary
- 1023 nodes · 1450 edges · 49 communities (41 shown, 8 thin omitted)
- Extraction: 99% EXTRACTED · 1% INFERRED · 0% AMBIGUOUS · INFERRED: 14 edges (avg confidence: 0.85)
- Token cost: 0 input · 0 output

## Community Hubs (Navigation)
- Community 0
- Community 1
- Community 2
- Community 3
- Community 4
- Community 5
- Community 6
- Community 7
- Community 8
- Community 9
- Community 10
- Community 11
- Community 12
- Community 13
- Community 14
- Community 15
- Community 16
- Community 17
- Community 18
- Community 19
- Community 20
- Community 21
- Community 22
- Community 23
- Community 24
- Community 25
- Community 26
- Community 27
- Community 28
- Community 29
- Community 30
- Community 32
- Community 33
- Community 34
- Community 35
- Community 36
- Community 37
- Community 38
- Community 39
- Community 40
- Community 41
- Community 42
- Community 43
- Community 44

## God Nodes (most connected - your core abstractions)
1. `Win32Window` - 27 edges
2. `YtmLoginActivity` - 19 edges
3. `secureStoreProvider` - 18 edges
4. `dependencies` - 18 edges
5. `with` - 12 edges
6. `MainActivity` - 12 edges
7. `accountProvider` - 12 edges
8. `FlutterWindow` - 12 edges
9. `localDbProvider` - 11 edges
10. `UploadQueueController` - 10 edges

## Surprising Connections (you probably didn't know these)
- `wWinMain()` --calls--> `CreateAndAttachConsole()`  [INFERRED]
  windows/runner/main.cpp → windows/runner/utils.cpp
- `SyncController` --references--> `SyncProgress`  [EXTRACTED]
  lib/app/providers.dart → lib/core/models/models.dart
- `_addPlaylistByUrl` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/archiver/playlists_screen.dart → lib/app/providers.dart
- `_fetchMyPlaylists` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/archiver/playlists_screen.dart → lib/app/providers.dart
- `_PlaylistsScreenState` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/archiver/playlists_screen.dart → lib/app/providers.dart

## Import Cycles
- None detected.

## Communities (49 total, 8 thin omitted)

### Community 0 - "Community 0"
Cohesion: 0.01
Nodes (133): addedAt, addedToPlaylistAt, album, appVersion, artist, availableCount, bytes, capturedAt (+125 more)

### Community 1 - "Community 1"
Cohesion: 0.02
Nodes (70): acquire, activeIndex, addPaths, applyCloudTracks, autoConvertToM4a, batchProcessed, batchTotal, _cancelRequested (+62 more)

### Community 2 - "Community 2"
Cohesion: 0.05
Nodes (3): AndroidMediaScanner, AudioConverter, MainActivity

### Community 3 - "Community 3"
Cohesion: 0.05
Nodes (44): name, runs-on, steps, name, needs, runs-on, steps, name (+36 more)

### Community 4 - "Community 4"
Cohesion: 0.09
Nodes (9): YtmLoginActivity, LoginStage, CAPTURING_MUSIC, DONE, HOP_DRIVE, HOP_YOUTUBE, IDLE_LOGIN, WebChromeClient (+1 more)

### Community 5 - "Community 5"
Cohesion: 0.05
Nodes (36): _asList, baseRetryDelay, _browsePlaylists, _client, _context, _decodeJson, _defaultWebApiKey, _defaultYtmApiKey (+28 more)

### Community 6 - "Community 6"
Cohesion: 0.06
Nodes (31): dependencies, archive, audio_metadata_reader, crypto, cupertino_icons, file_picker, flutter, flutter_riverpod (+23 more)

### Community 7 - "Community 7"
Cohesion: 0.07
Nodes (29): _apiBase, _apiKey, baseRetryDelay, _buildUri, _client, _decodeJson, deleteFile, downloadFile (+21 more)

### Community 8 - "Community 8"
Cohesion: 0.07
Nodes (23): ArchiveManifest, appVersion, archiveFileName, ArchiveService, buildArchiveZipInBackground, _channel, extractedThumbPaths, getStagedLocalZipFile (+15 more)

### Community 9 - "Community 9"
Cohesion: 0.07
Nodes (27): _apiKey, _asList, _baseApi, buildMatchIndex, _client, _clientVersion, _colText, _context (+19 more)

### Community 10 - "Community 10"
Cohesion: 0.12
Nodes (23): accountProvider, archiveControllerProvider, innertubeClientProvider, playlistsProvider, scanCloudLibraryAndMatch, syncControllerProvider, ytmLibraryClientProvider, build (+15 more)

### Community 11 - "Community 11"
Cohesion: 0.08
Nodes (19): clearBrowserSession, _kBackupConfig, _kLegacyYtmAuth, _kSession, readBackupConfig, readBrowserSession, SecureStore, _storage (+11 more)

### Community 12 - "Community 12"
Cohesion: 0.10
Nodes (18): mediaScannerProvider, uploadQueueProvider, build, createState, dispose, _followActive, _hideCompleted, _lastFollowedIndex (+10 more)

### Community 13 - "Community 13"
Cohesion: 0.13
Nodes (4): main, main, main, main

### Community 14 - "Community 14"
Cohesion: 0.08
Nodes (20): UploadStatus, _baseHeaders, baseRetryDelay, _client, _headerIgnoreCase, _isRetryable, isSupportedFile, _jitterRng (+12 more)

### Community 15 - "Community 15"
Cohesion: 0.08
Nodes (21): clearUploadHistory, close, computeSemanticHash, computeSemanticHashFromData, _db, deletePlaylist, getAllDownedVideos, getAllUploadHistoryForExport (+13 more)

### Community 16 - "Community 16"
Cohesion: 0.12
Nodes (13): PlaylistSnapshot, createState, dispose, _downedOnly, initState, playlist, _searchController, _syncNow (+5 more)

### Community 17 - "Community 17"
Cohesion: 0.10
Nodes (11): _AddPlaylistDialog, _AddPlaylistDialogState, VideoDetailSheet, build, createState, _HomeShell, _HomeShellState, _index (+3 more)

### Community 18 - "Community 18"
Cohesion: 0.11
Nodes (17): album, artist, _channel, copyUriToTemp, DiscoveredAudioItem, durationMs, fileName, filePath (+9 more)

### Community 19 - "Community 19"
Cohesion: 0.15
Nodes (10): thumbnailLoaderProvider, VideoSnapshot, CloudLibraryScreen, onOpenAccounts, ArchivedThumbnail, borderRadius, build, height (+2 more)

### Community 20 - "Community 20"
Cohesion: 0.13
Nodes (11): LocalDb, InnertubePlaylistClient, _classifyStatus, _innertube, _localDb, reconcileSnapshots, SyncEngine, syncPlaylist (+3 more)

### Community 21 - "Community 21"
Cohesion: 0.17
Nodes (14): addDiscoveredItems, audioConverterProvider, cloudLibraryProvider, localDbProvider, _SimpleStringNotifier, startQueue, SyncController, syncEngineProvider (+6 more)

### Community 22 - "Community 22"
Cohesion: 0.14
Nodes (7): Win32Window::Destroy(), Win32Window::GetClientArea(), Win32Window::Show(), Win32Window, child_content_, quit_on_close_, window_handle_

### Community 23 - "Community 23"
Cohesion: 0.15
Nodes (13): AccountController, AccountSnapshot, ArchiveController, archiveServiceProvider, ArchiveState, build, driveWebClientProvider, _loadConfig (+5 more)

### Community 24 - "Community 24"
Cohesion: 0.18
Nodes (4): wWinMain(), CreateAndAttachConsole(), GetCommandLineArguments(), Utf8FromUtf16()

### Community 25 - "Community 25"
Cohesion: 0.14
Nodes (12): borderDark, cardDark, dark, downRed, light, okGreen, seed, statusOkColor (+4 more)

### Community 26 - "Community 26"
Cohesion: 0.15
Nodes (7): _client, _decodeAndResizeThumbnail, fetchAndCompress, jpegQuality, processThumbnailInBackground, targetHeight, targetWidth

### Community 27 - "Community 27"
Cohesion: 0.15
Nodes (9): _busyLogin, createState, dispose, _driveHeadersCtrl, _headersCtrl, _importBrowserJson, _loginStatus, _pasteHeadersAndVerify (+1 more)

### Community 28 - "Community 28"
Cohesion: 0.17
Nodes (10): _dir, ensureDir, entryFileName, _fileFor, fileIfExists, overrideDirPath, read, ThumbCache (+2 more)

### Community 29 - "Community 29"
Cohesion: 0.17
Nodes (9): _compact, compactNumber, _date, durationFromSeconds, fileSize, Formatters, parseIsoDuration, relativeTime (+1 more)

### Community 32 - "Community 32"
Cohesion: 0.18
Nodes (7): AudioConverterService, _channel, convertibleExtensions, convertToM4a, defaultBitrateKbps, isAvailable, isConvertibleFile

### Community 33 - "Community 33"
Cohesion: 0.20
Nodes (5): FlutterWindow::OnDestroy(), FlutterWindow, flutter_controller_, project_, Win32Window::OnDestroy()

### Community 34 - "Community 34"
Cohesion: 0.27
Nodes (3): EnableNonClientDpiScaling, Scale(), Win32Window::Win32Window()

### Community 37 - "Community 37"
Cohesion: 0.25
Nodes (3): RegisterPlugins(), FlutterWindow::OnCreate(), Win32Window::OnCreate()

### Community 38 - "Community 38"
Cohesion: 0.22
Nodes (6): buildGoogleAuthHeaders, buildSapisidHash, extractSapisidFromCookie, HashUtils, sha256File, sha256Hex

### Community 39 - "Community 39"
Cohesion: 0.25
Nodes (5): _controller, createState, dispose, _importing, onOpenAccounts

### Community 40 - "Community 40"
Cohesion: 0.25
Nodes (3): WindowClassRegistrar, class_registered_, instance_

### Community 41 - "Community 41"
Cohesion: 0.33
Nodes (5): analyzer, exclude, include, linter, rules

### Community 42 - "Community 42"
Cohesion: 0.67
Nodes (4): allDownedVideosProvider, downedQueryProvider, build, DownedScreen

### Community 43 - "Community 43"
Cohesion: 0.50
Nodes (3): Point, x, y

### Community 44 - "Community 44"
Cohesion: 0.50
Nodes (3): Size, height, width

## Knowledge Gaps
- **508 isolated node(s):** `IDLE_LOGIN`, `CAPTURING_MUSIC`, `HOP_YOUTUBE`, `HOP_DRIVE`, `DONE` (+503 more)
  These have ≤1 connection - possible missing edges. (Counts symbols only; 697 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **8 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Win32Window` connect `Community 22` to `Community 31`, `Community 33`, `Community 34`, `Community 36`, `Community 37`, `Community 43`, `Community 44`?**
  _High betweenness centrality (0.040) - this node is a cross-community bridge._
- **What connects `IDLE_LOGIN`, `CAPTURING_MUSIC`, `HOP_YOUTUBE` to the rest of the system?**
  _508 weakly-connected nodes found - possible missing edges._
- **Should `Community 0` be split into smaller, more focused modules?**
  _Cohesion score 0.014285714285714285 - nodes in this community are weakly interconnected._
- **Why does `FlutterWindow` connect `Community 33` to `Community 22`, `Community 30`, `Community 31`, `Community 37`?**
  _High betweenness centrality (0.018) - this node is a cross-community bridge._
- **Should `Community 1` be split into smaller, more focused modules?**
  _Cohesion score 0.023809523809523808 - nodes in this community are weakly interconnected._
- **Why does `MediaScannerService` connect `Community 18` to `Community 1`?**
  _High betweenness centrality (0.012) - this node is a cross-community bridge._
- **Should `Community 2` be split into smaller, more focused modules?**
  _Cohesion score 0.05451127819548872 - nodes in this community are weakly interconnected._