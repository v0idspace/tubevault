# Graph Report - tubevault  (2026-12-28)

## Corpus Check
- Corpus is ~34,743 words - fits in a single context window. You may not need a graph.

## Summary
- 940 nodes · 1306 edges · 46 communities (35 shown, 11 thin omitted)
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
- Community 30
- Community 31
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
- `_reload` --references--> `localDbProvider`  [EXTRACTED]
  lib/features/archiver/playlist_browser_screen.dart → lib/app/providers.dart
- `wWinMain()` --calls--> `CreateAndAttachConsole()`  [INFERRED]
  windows/runner/main.cpp → windows/runner/utils.cpp
- `SyncController` --references--> `SyncProgress`  [EXTRACTED]
  lib/app/providers.dart → lib/core/models/models.dart
- `_AuthScreenState` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/auth/auth_screen.dart → lib/app/providers.dart
- `_importOAuthJson` --references--> `secureStoreProvider`  [EXTRACTED]
  lib/features/auth/auth_screen.dart → lib/app/providers.dart

## Import Cycles
- None detected.

## Communities (46 total, 11 thin omitted)

### Community 0 - "Community 0"
Cohesion: 0.02
Nodes (100): accessToken, addedToPlaylistAt, album, artist, authUser, availableCount, bytes, categoryId (+92 more)

### Community 1 - "Community 1"
Cohesion: 0.03
Nodes (57): acquire, activeIndex, addPaths, applyCloudTracks, autoConvertToM4a, batchProcessed, batchTotal, _cancelRequested (+49 more)

### Community 2 - "Community 2"
Cohesion: 0.05
Nodes (5): AndroidMediaScanner, MainActivity, YtmLoginActivity, WebChromeClient, WebViewClient

### Community 3 - "Community 3"
Cohesion: 0.05
Nodes (47): name, runs-on, steps, name, needs, runs-on, steps, name (+39 more)

### Community 4 - "Community 4"
Cohesion: 0.05
Nodes (33): clearUploadHistory, _db, deletePlaylist, getAllDownedVideos, getPlaylist, getPlaylists, getUploadedFileKeys, getVideosForPlaylist (+25 more)

### Community 5 - "Community 5"
Cohesion: 0.05
Nodes (33): UploadStatus, _client, fetchAndCompress, jpegQuality, _processInIsolate, targetHeight, targetWidth, ThumbnailProcessor (+25 more)

### Community 6 - "Community 6"
Cohesion: 0.06
Nodes (29): clearFirebaseProjectId, clearOAuthCredentials, clearYtmBrowserAuth, _envClientId, _envClientSecret, _envFirebaseProject, _kFirebaseProjectId, _kOAuthClientId (+21 more)

### Community 7 - "Community 7"
Cohesion: 0.06
Nodes (30): addedAt, _base, categoryId, channelId, channelTitle, _client, description, durationIso (+22 more)

### Community 8 - "Community 8"
Cohesion: 0.06
Nodes (30): dependencies, audio_metadata_reader, crypto, cupertino_icons, file_picker, flutter, flutter_riverpod, flutter_secure_storage (+22 more)

### Community 9 - "Community 9"
Cohesion: 0.07
Nodes (29): _authHeaders, _client, createTubeVaultProject, decodePlaylist, decodeVideo, _docsBase, enableFirebaseAndFirestore, encodePlaylistFields (+21 more)

### Community 10 - "Community 10"
Cohesion: 0.07
Nodes (22): SecureStore, buildSapisidHash, extractSapisidFromCookie, HashUtils, sha256File, sha256Hex, _awaitCallbackCode, _client (+14 more)

### Community 11 - "Community 11"
Cohesion: 0.07
Nodes (27): _apiKey, _asList, _baseApi, buildMatchIndex, _client, _clientVersion, _colText, _context (+19 more)

### Community 12 - "Community 12"
Cohesion: 0.10
Nodes (16): mediaScannerProvider, uploadQueueProvider, createState, dispose, _followActive, _hideCompleted, _lastFollowedIndex, onOpenAccounts (+8 more)

### Community 13 - "Community 13"
Cohesion: 0.16
Nodes (19): accountProvider, firestoreClientProvider, googleOAuthProvider, localDbProvider, playlistsProvider, signOutGoogle, youtubeApiProvider, _addPlaylistByUrl (+11 more)

### Community 14 - "Community 14"
Cohesion: 0.10
Nodes (18): _busyFirebase, _busyGoogle, _busyYtm, _clientIdCtrl, _clientSecretCtrl, createState, _discoveredProjects, dispose (+10 more)

### Community 15 - "Community 15"
Cohesion: 0.10
Nodes (11): _AddPlaylistDialog, _AddPlaylistDialogState, VideoDetailSheet, build, createState, _HomeShell, _HomeShellState, _index (+3 more)

### Community 16 - "Community 16"
Cohesion: 0.11
Nodes (17): album, artist, _channel, copyUriToTemp, DiscoveredAudioItem, durationMs, fileName, filePath (+9 more)

### Community 17 - "Community 17"
Cohesion: 0.16
Nodes (9): thumbnailLoaderProvider, VideoSnapshot, onOpenAccounts, ArchivedThumbnail, borderRadius, build, height, video (+1 more)

### Community 18 - "Community 18"
Cohesion: 0.15
Nodes (14): AccountController, AccountSnapshot, build, clearYtmAuth, saveYtmAuth, secureStoreProvider, setFirebaseProjectId, syncAll (+6 more)

### Community 19 - "Community 19"
Cohesion: 0.16
Nodes (14): syncControllerProvider, PlaylistSnapshot, build, createState, dispose, _downedOnly, initState, playlist (+6 more)

### Community 20 - "Community 20"
Cohesion: 0.14
Nodes (7): Win32Window::Destroy(), Win32Window::GetClientArea(), Win32Window::Show(), Win32Window, child_content_, quit_on_close_, window_handle_

### Community 22 - "Community 22"
Cohesion: 0.15
Nodes (13): addDiscoveredItems, allDownedVideosProvider, cloudLibraryProvider, downedQueryProvider, scanCloudLibraryAndMatch, ytmLibraryClientProvider, build, DownedScreen (+5 more)

### Community 23 - "Community 23"
Cohesion: 0.18
Nodes (4): wWinMain(), CreateAndAttachConsole(), GetCommandLineArguments(), Utf8FromUtf16()

### Community 24 - "Community 24"
Cohesion: 0.14
Nodes (12): borderDark, cardDark, dark, downRed, light, okGreen, seed, statusOkColor (+4 more)

### Community 25 - "Community 25"
Cohesion: 0.19
Nodes (4): build, show, _statChip, video

### Community 26 - "Community 26"
Cohesion: 0.17
Nodes (8): _controller, createState, dispose, _importing, onOpenAccounts, PlaylistsScreen, AuthScreen, UploaderScreen

### Community 27 - "Community 27"
Cohesion: 0.17
Nodes (9): _compact, compactNumber, _date, durationFromSeconds, fileSize, Formatters, parseIsoDuration, relativeTime (+1 more)

### Community 30 - "Community 30"
Cohesion: 0.20
Nodes (5): FlutterWindow::OnDestroy(), FlutterWindow, flutter_controller_, project_, Win32Window::OnDestroy()

### Community 32 - "Community 32"
Cohesion: 0.27
Nodes (3): EnableNonClientDpiScaling, Scale(), Win32Window::Win32Window()

### Community 34 - "Community 34"
Cohesion: 0.25
Nodes (3): RegisterPlugins(), FlutterWindow::OnCreate(), Win32Window::OnCreate()

### Community 35 - "Community 35"
Cohesion: 0.25
Nodes (3): WindowClassRegistrar, class_registered_, instance_

### Community 38 - "Community 38"
Cohesion: 0.33
Nodes (6): audioConverterProvider, _SimpleStringNotifier, startQueue, UploadQueueController, UploadQueueState, ytmUploadClientProvider

### Community 39 - "Community 39"
Cohesion: 0.33
Nodes (5): analyzer, exclude, include, linter, rules

### Community 40 - "Community 40"
Cohesion: 0.50
Nodes (3): Point, x, y

### Community 41 - "Community 41"
Cohesion: 0.50
Nodes (3): Size, height, width

## Knowledge Gaps
- **451 isolated node(s):** `_SimpleSemaphore`, `ThumbnailCacheKey`, `thumbCacheProvider`, `thumbnailProcessorProvider`, `googleCreds` (+446 more)
  These have ≤1 connection - possible missing edges. (Counts symbols only; 636 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **11 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Win32Window` connect `Community 20` to `Community 29`, `Community 30`, `Community 32`, `Community 33`, `Community 34`, `Community 40`, `Community 41`?**
  _High betweenness centrality (0.059) - this node is a cross-community bridge._
- **What connects `_SimpleSemaphore`, `ThumbnailCacheKey`, `thumbCacheProvider` to the rest of the system?**
  _451 weakly-connected nodes found - possible missing edges._
- **Should `Community 0` be split into smaller, more focused modules?**
  _Cohesion score 0.018867924528301886 - nodes in this community are weakly interconnected._
- **Why does `FlutterWindow` connect `Community 30` to `Community 20`, `Community 28`, `Community 29`, `Community 34`?**
  _High betweenness centrality (0.018) - this node is a cross-community bridge._
- **Should `Community 1` be split into smaller, more focused modules?**
  _Cohesion score 0.02857142857142857 - nodes in this community are weakly interconnected._
- **Why does `OAuthCredentials` connect `Community 1` to `Community 0`?**
  _High betweenness centrality (0.018) - this node is a cross-community bridge._
- **Should `Community 2` be split into smaller, more focused modules?**
  _Cohesion score 0.050595238095238096 - nodes in this community are weakly interconnected._