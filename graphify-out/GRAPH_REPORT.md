# Graph Report - tubevault  (2026-12-27)

## Corpus Check
- Corpus is ~34,036 words - fits in a single context window. You may not need a graph.

## Summary
- 931 nodes · 1295 edges · 50 communities (41 shown, 9 thin omitted)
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
- Community 31
- Community 32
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
- Community 45

## God Nodes (most connected - your core abstractions)
1. `Win32Window` - 27 edges
2. `secureStoreProvider` - 17 edges
3. `dependencies` - 17 edges
4. `googleOAuthProvider` - 15 edges
5. `accountProvider` - 15 edges
6. `with` - 12 edges
7. `FlutterWindow` - 12 edges
8. `localDbProvider` - 11 edges
9. `YtmLoginActivity` - 10 edges
10. `UploadQueueController` - 10 edges

## Surprising Connections (you probably didn't know these)
- `wWinMain()` --calls--> `CreateAndAttachConsole()`  [INFERRED]
  windows/runner/main.cpp → windows/runner/utils.cpp
- `SyncController` --references--> `SyncProgress`  [EXTRACTED]
  lib/app/providers.dart → lib/core/models/models.dart
- `_AuthScreenState` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/auth/auth_screen.dart → lib/app/providers.dart
- `_importOAuthJson` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/auth/auth_screen.dart → lib/app/providers.dart
- `_prefill` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/auth/auth_screen.dart → lib/app/providers.dart

## Import Cycles
- None detected.

## Communities (50 total, 9 thin omitted)

### Community 0 - "Community 0"
Cohesion: 0.02
Nodes (99): accessToken, addedToPlaylistAt, album, artist, authUser, availableCount, bytes, categoryId (+91 more)

### Community 1 - "Community 1"
Cohesion: 0.03
Nodes (54): acquire, activeIndex, addPaths, applyCloudTracks, autoConvertToM4a, batchProcessed, batchTotal, _cancelRequested (+46 more)

### Community 2 - "Community 2"
Cohesion: 0.05
Nodes (5): AndroidMediaScanner, MainActivity, YtmLoginActivity, WebChromeClient, WebViewClient

### Community 3 - "Community 3"
Cohesion: 0.05
Nodes (47): name, runs-on, steps, name, needs, runs-on, steps, name (+39 more)

### Community 4 - "Community 4"
Cohesion: 0.06
Nodes (30): addedAt, _base, categoryId, channelId, channelTitle, _client, description, durationIso (+22 more)

### Community 5 - "Community 5"
Cohesion: 0.06
Nodes (30): dependencies, audio_metadata_reader, crypto, cupertino_icons, file_picker, flutter, flutter_riverpod, flutter_secure_storage (+22 more)

### Community 6 - "Community 6"
Cohesion: 0.07
Nodes (29): _authHeaders, _client, createTubeVaultProject, decodePlaylist, decodeVideo, _docsBase, enableFirebaseAndFirestore, encodePlaylistFields (+21 more)

### Community 7 - "Community 7"
Cohesion: 0.07
Nodes (22): clearUploadHistory, _db, deletePlaylist, getAllDownedVideos, getPlaylist, getPlaylists, getUploadedFileKeys, getVideosForPlaylist (+14 more)

### Community 8 - "Community 8"
Cohesion: 0.07
Nodes (27): _apiKey, _asList, _baseApi, buildMatchIndex, _client, _clientVersion, _colText, _context (+19 more)

### Community 9 - "Community 9"
Cohesion: 0.10
Nodes (18): mediaScannerProvider, uploadQueueProvider, build, createState, dispose, _followActive, _hideCompleted, _lastFollowedIndex (+10 more)

### Community 10 - "Community 10"
Cohesion: 0.08
Nodes (22): clearFirebaseProjectId, clearOAuthCredentials, clearYtmBrowserAuth, _envClientId, _envClientSecret, _envFirebaseProject, _kFirebaseProjectId, _kOAuthClientId (+14 more)

### Community 11 - "Community 11"
Cohesion: 0.09
Nodes (19): UploadStatus, _baseHeaders, baseRetryDelay, _client, _headerIgnoreCase, _isRetryable, isSupportedFile, maxFileSizeBytes (+11 more)

### Community 12 - "Community 12"
Cohesion: 0.10
Nodes (17): SecureStore, _awaitCallbackCode, _client, defaultScopes, _exchangeCode, _fetchUserEmail, getSavedCredentials, getValidAccessToken (+9 more)

### Community 13 - "Community 13"
Cohesion: 0.10
Nodes (18): _busyFirebase, _busyGoogle, _busyYtm, _clientIdCtrl, _clientSecretCtrl, createState, _discoveredProjects, dispose (+10 more)

### Community 14 - "Community 14"
Cohesion: 0.12
Nodes (8): _dir, _ensureDir, _fileFor, read, ThumbCache, totalSizeBytes, write, main

### Community 15 - "Community 15"
Cohesion: 0.13
Nodes (15): AccountController, AccountSnapshot, build, clearYtmAuth, saveYtmAuth, secureStoreProvider, setFirebaseProjectId, _SimpleStringNotifier (+7 more)

### Community 16 - "Community 16"
Cohesion: 0.12
Nodes (11): FirestoreRestClient, _classifyStatus, _firestore, _localDb, reconcileSnapshots, SyncEngine, syncPlaylist, _thumbCache (+3 more)

### Community 17 - "Community 17"
Cohesion: 0.20
Nodes (16): accountProvider, firestoreClientProvider, googleOAuthProvider, scanCloudLibraryAndMatch, signOutGoogle, ytmLibraryClientProvider, _AuthScreenState, _autoCreateFirebase (+8 more)

### Community 18 - "Community 18"
Cohesion: 0.13
Nodes (7): VideoDetailSheet, build, createState, _index, main, _openAccounts, TubeVaultApp

### Community 19 - "Community 19"
Cohesion: 0.15
Nodes (9): _AddPlaylistDialog, _AddPlaylistDialogState, _controller, createState, dispose, _importing, onOpenAccounts, _HomeShell (+1 more)

### Community 20 - "Community 20"
Cohesion: 0.13
Nodes (14): album, artist, _channel, copyUriToTemp, DiscoveredAudioItem, fileName, fromMap, MediaScannerService (+6 more)

### Community 21 - "Community 21"
Cohesion: 0.14
Nodes (7): Win32Window::Destroy(), Win32Window::GetClientArea(), Win32Window::Show(), Win32Window, child_content_, quit_on_close_, window_handle_

### Community 24 - "Community 24"
Cohesion: 0.18
Nodes (4): wWinMain(), CreateAndAttachConsole(), GetCommandLineArguments(), Utf8FromUtf16()

### Community 25 - "Community 25"
Cohesion: 0.14
Nodes (12): borderDark, cardDark, dark, downRed, light, okGreen, seed, statusOkColor (+4 more)

### Community 26 - "Community 26"
Cohesion: 0.15
Nodes (7): _client, fetchAndCompress, jpegQuality, _processInIsolate, targetHeight, targetWidth, ThumbnailProcessor

### Community 27 - "Community 27"
Cohesion: 0.19
Nodes (10): playlistsProvider, syncControllerProvider, build, PlaylistBrowserScreen, _PlaylistBrowserScreenState, _syncNow, build, PlaylistsScreen (+2 more)

### Community 28 - "Community 28"
Cohesion: 0.21
Nodes (13): addDiscoveredItems, audioConverterProvider, cloudLibraryProvider, localDbProvider, startQueue, UploadQueueController, UploadQueueState, youtubeApiProvider (+5 more)

### Community 29 - "Community 29"
Cohesion: 0.21
Nodes (6): VideoSnapshot, onOpenAccounts, borderRadius, height, video, width

### Community 30 - "Community 30"
Cohesion: 0.21
Nodes (4): build, show, _statChip, video

### Community 31 - "Community 31"
Cohesion: 0.17
Nodes (9): _compact, compactNumber, _date, durationFromSeconds, fileSize, Formatters, parseIsoDuration, relativeTime (+1 more)

### Community 34 - "Community 34"
Cohesion: 0.18
Nodes (7): AudioConverterService, _channel, convertibleExtensions, convertToM4a, defaultBitrateKbps, isAvailable, isConvertibleFile

### Community 35 - "Community 35"
Cohesion: 0.20
Nodes (5): FlutterWindow::OnDestroy(), FlutterWindow, flutter_controller_, project_, Win32Window::OnDestroy()

### Community 36 - "Community 36"
Cohesion: 0.27
Nodes (3): EnableNonClientDpiScaling, Scale(), Win32Window::Win32Window()

### Community 37 - "Community 37"
Cohesion: 0.20
Nodes (8): PlaylistSnapshot, createState, dispose, _downedOnly, initState, playlist, _searchController, _videosFuture

### Community 39 - "Community 39"
Cohesion: 0.25
Nodes (8): allDownedVideosProvider, downedQueryProvider, thumbnailLoaderProvider, build, DownedScreen, CloudLibraryScreen, ArchivedThumbnail, build

### Community 40 - "Community 40"
Cohesion: 0.25
Nodes (3): RegisterPlugins(), FlutterWindow::OnCreate(), Win32Window::OnCreate()

### Community 41 - "Community 41"
Cohesion: 0.25
Nodes (3): WindowClassRegistrar, class_registered_, instance_

### Community 42 - "Community 42"
Cohesion: 0.29
Nodes (5): buildSapisidHash, extractSapisidFromCookie, HashUtils, sha256File, sha256Hex

### Community 43 - "Community 43"
Cohesion: 0.33
Nodes (5): analyzer, exclude, include, linter, rules

### Community 44 - "Community 44"
Cohesion: 0.50
Nodes (3): Point, x, y

### Community 45 - "Community 45"
Cohesion: 0.50
Nodes (3): Size, height, width

## Knowledge Gaps
- **444 isolated node(s):** `_SimpleSemaphore`, `ThumbnailCacheKey`, `thumbCacheProvider`, `thumbnailProcessorProvider`, `googleCreds` (+439 more)
  These have ≤1 connection - possible missing edges. (Counts symbols only; 628 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **9 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Win32Window` connect `Community 21` to `Community 33`, `Community 35`, `Community 36`, `Community 38`, `Community 40`, `Community 44`, `Community 45`?**
  _High betweenness centrality (0.060) - this node is a cross-community bridge._
- **What connects `_SimpleSemaphore`, `ThumbnailCacheKey`, `thumbCacheProvider` to the rest of the system?**
  _444 weakly-connected nodes found - possible missing edges._
- **Should `Community 0` be split into smaller, more focused modules?**
  _Cohesion score 0.01904761904761905 - nodes in this community are weakly interconnected._
- **Why does `FlutterWindow` connect `Community 35` to `Community 21`, `Community 32`, `Community 33`, `Community 40`?**
  _High betweenness centrality (0.018) - this node is a cross-community bridge._
- **Should `Community 1` be split into smaller, more focused modules?**
  _Cohesion score 0.029850746268656716 - nodes in this community are weakly interconnected._
- **Why does `OAuthCredentials` connect `Community 1` to `Community 0`?**
  _High betweenness centrality (0.017) - this node is a cross-community bridge._
- **Should `Community 2` be split into smaller, more focused modules?**
  _Cohesion score 0.051203277009728626 - nodes in this community are weakly interconnected._