import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/models/models.dart';
import '../core/storage/local_db.dart';
import '../core/storage/secure_store.dart';
import '../core/storage/thumb_cache.dart';
import '../core/utils/hash_utils.dart';
import '../features/archiver/firestore_rest_client.dart';
import '../features/archiver/sync_engine.dart';
import '../features/archiver/thumbnail_processor.dart';
import '../features/archiver/youtube_api_client.dart';
import '../features/auth/google_oauth_service.dart';
import '../features/uploader/audio_converter.dart';
import '../features/uploader/media_scanner_service.dart';
import '../features/uploader/ytm_library_client.dart';
import '../features/uploader/ytm_upload_client.dart';

/// Top-level helper so `Isolate.run` cannot capture `UploadQueueController` / `Ref`.
Future<void> copyAudioTagsInBackground({
  required String srcPath,
  required String outPath,
  required String fallbackTitle,
  required String fallbackArtist,
  required String fallbackAlbum,
}) =>
    Isolate.run(() {
      try {
        final sourceMeta = readMetadata(File(srcPath), getImage: true);
        final tTitle = sourceMeta.title ?? fallbackTitle;
        final tArtist = sourceMeta.artist ?? fallbackArtist;
        final tAlbum = sourceMeta.album ?? fallbackAlbum;
        final pics = sourceMeta.pictures;
        if (tTitle.isNotEmpty || tArtist.isNotEmpty || tAlbum.isNotEmpty || pics.isNotEmpty) {
          updateMetadata(File(outPath), (m) {
            if (tTitle.isNotEmpty) m.setTitle(tTitle);
            if (tArtist.isNotEmpty) m.setArtist(tArtist);
            if (tAlbum.isNotEmpty) m.setAlbum(tAlbum);
            if (pics.isNotEmpty) m.setPictures(pics);
          });
        }
      } catch (_) {}
    });

/// Top-level helper so `Isolate.run` cannot capture `UploadQueueController` / `Ref`.
Future<String> sha256FileInBackground(String path) =>
    Isolate.run(() => HashUtils.sha256File(File(path)));

/// Removes any orphaned temp files left behind if the OS force-stopped the app mid-upload.
Future<void> cleanupOrphanedTempFiles() async {
  try {
    final tmp = await getTemporaryDirectory();
    if (!await tmp.exists()) return;
    await for (final entity in tmp.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.m4a')) {
        try {
          await entity.delete();
        } catch (_) {}
      } else if (entity is Directory && p.basename(entity.path).startsWith('conv_')) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
    final safStage = Directory(p.join(tmp.path, 'saf_stage'));
    if (await safStage.exists()) {
      await safStage.delete(recursive: true);
    }
    // Also clean Android cacheDir/saf_stage if different from tmp
    final cacheBase = tmp.parent;
    final altStage = Directory(p.join(cacheBase.path, 'cache', 'saf_stage'));
    if (await altStage.exists()) {
      await altStage.delete(recursive: true);
    }
  } catch (_) {}
}

// Singletons
final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
final localDbProvider = Provider<LocalDb>((ref) => LocalDb());
final thumbCacheProvider = Provider<ThumbCache>((ref) => ThumbCache());
final youtubeApiProvider = Provider<YouTubeApiClient>((ref) => YouTubeApiClient());
final firestoreClientProvider = Provider<FirestoreRestClient>((ref) => FirestoreRestClient());
final thumbnailProcessorProvider = Provider<ThumbnailProcessor>((ref) => ThumbnailProcessor());
final ytmUploadClientProvider = Provider<YtmUploadClient>((ref) => YtmUploadClient());
final ytmLibraryClientProvider = Provider<YtmLibraryClient>((ref) => YtmLibraryClient());
final audioConverterProvider = Provider<AudioConverterService>((ref) => AudioConverterService());
final mediaScannerProvider = Provider<MediaScannerService>((ref) => MediaScannerService());

final googleOAuthProvider = Provider<GoogleOAuthService>(
  (ref) => GoogleOAuthService(store: ref.watch(secureStoreProvider)),
);

final syncEngineProvider = Provider<SyncEngine>(
  (ref) => SyncEngine(
    youtube: ref.watch(youtubeApiProvider),
    firestore: ref.watch(firestoreClientProvider),
    thumbnails: ref.watch(thumbnailProcessorProvider),
    localDb: ref.watch(localDbProvider),
    thumbCache: ref.watch(thumbCacheProvider),
  ),
);

// Auth state
class AccountSnapshot {
  const AccountSnapshot({
    this.googleCreds,
    this.firebaseProjectId = '',
    this.ytmAuth,
    this.oauthClientId = '',
  });

  final OAuthCredentials? googleCreds;
  final String firebaseProjectId;
  final YtmBrowserAuth? ytmAuth;
  final String oauthClientId;

  bool get isGoogleConnected => googleCreds != null && googleCreds!.accessToken.isNotEmpty;
  bool get isFirebaseConfigured => firebaseProjectId.trim().isNotEmpty;
  bool get isYtmConnected => ytmAuth != null && ytmAuth!.cookie.isNotEmpty;
}

class AccountController extends AsyncNotifier<AccountSnapshot> {
  @override
  Future<AccountSnapshot> build() async {
    final store = ref.read(secureStoreProvider);
    return AccountSnapshot(
      googleCreds: await store.readOAuthCredentials(),
      firebaseProjectId: await store.readFirebaseProjectId(),
      ytmAuth: await store.readYtmBrowserAuth(),
      oauthClientId: await store.readOAuthClientId(),
    );
  }

  Future<void> reload() async {
    state = const AsyncLoading();
    state = AsyncData(await build());
  }

  Future<void> setFirebaseProjectId(String id) async {
    final store = ref.read(secureStoreProvider);
    await store.writeFirebaseProjectId(id);
    await reload();
  }

  Future<void> saveYtmAuth(YtmBrowserAuth auth) async {
    final store = ref.read(secureStoreProvider);
    await store.writeYtmBrowserAuth(auth);
    await reload();
  }

  Future<void> clearYtmAuth() async {
    final store = ref.read(secureStoreProvider);
    await store.clearYtmBrowserAuth();
    await reload();
  }

  Future<void> signOutGoogle() async {
    await ref.read(googleOAuthProvider).signOut();
    await reload();
  }
}

final accountProvider = AsyncNotifierProvider<AccountController, AccountSnapshot>(
  AccountController.new,
);

// Playlists list (offline-first from SQLite)
final playlistsProvider = FutureProvider<List<PlaylistSnapshot>>(
  (ref) => ref.watch(localDbProvider).getPlaylists(),
);

// Downed videos across all playlists
final downedQueryProvider = NotifierProvider<_SimpleStringNotifier, String>(
  _SimpleStringNotifier.new,
);

class _SimpleStringNotifier extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

final allDownedVideosProvider = FutureProvider<List<VideoSnapshot>>((ref) {
  final q = ref.watch(downedQueryProvider);
  return ref.watch(localDbProvider).getAllDownedVideos(searchQuery: q);
});

// Sync progress & runner
class SyncController extends Notifier<SyncProgress> {
  @override
  SyncProgress build() => const SyncProgress(stage: 'Idle');

  Future<SyncSummary?> syncOne(PlaylistSnapshot playlist) async {
    if (state.isRunning) return null;
    state = SyncProgress(
      stage: 'Authenticating...',
      playlistTitle: playlist.title,
      isRunning: true,
    );
    try {
      final oauth = ref.read(googleOAuthProvider);
      final token = await oauth.getValidAccessToken();
      final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
      final summary = await ref.read(syncEngineProvider).syncPlaylist(
            accessToken: token,
            tokenProvider: oauth.getValidAccessToken,
            playlist: playlist,
            firebaseProjectId: projectId.isEmpty ? null : projectId,
            onProgress: (p) => state = p,
          );
      state = SyncProgress(
        stage: 'Done — ${summary.totalVideos} videos (${summary.newlyDowned} newly down)',
        playlistTitle: playlist.title,
        current: summary.totalVideos,
        total: summary.totalVideos,
        newDowned: summary.newlyDowned,
      );
      ref.invalidate(playlistsProvider);
      ref.invalidate(allDownedVideosProvider);
      return summary;
    } catch (e) {
      state = SyncProgress(stage: 'Sync failed', playlistTitle: playlist.title, error: e.toString());
      return null;
    }
  }

  Future<List<SyncSummary>> syncAll() async {
    if (state.isRunning) return const [];
    final playlists = await ref.read(localDbProvider).getPlaylists();
    if (playlists.isEmpty) return const [];

    final summaries = <SyncSummary>[];
    try {
      final oauth = ref.read(googleOAuthProvider);
      final token = await oauth.getValidAccessToken();
      final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
      for (final pl in playlists) {
        final s = await ref.read(syncEngineProvider).syncPlaylist(
              accessToken: token,
              tokenProvider: oauth.getValidAccessToken,
              playlist: pl,
              firebaseProjectId: projectId.isEmpty ? null : projectId,
              onProgress: (p) => state = p,
            );
        summaries.add(s);
      }
      final totalDown = summaries.fold<int>(0, (acc, e) => acc + e.newlyDowned);
      state = SyncProgress(
        stage: 'Synced ${summaries.length} playlists ($totalDown newly down)',
        newDowned: totalDown,
      );
      ref.invalidate(playlistsProvider);
      ref.invalidate(allDownedVideosProvider);
    } catch (e) {
      state = SyncProgress(stage: 'Sync failed', error: e.toString());
    }
    return summaries;
  }

  void clearError() => state = const SyncProgress(stage: 'Idle');
}

final syncControllerProvider = NotifierProvider<SyncController, SyncProgress>(
  SyncController.new,
);

// Thumbnail loader keyed by value-equality record (avoids redundant disk/network reads on rebuild)
typedef ThumbnailCacheKey = ({String playlistId, String videoId, String sha256});

final thumbnailLoaderProvider =
    FutureProvider.family<Uint8List?, ThumbnailCacheKey>((ref, key) async {
  if (key.sha256.isEmpty) return null;
  final cache = ref.read(thumbCacheProvider);
  final cached = await cache.read(key.videoId, key.sha256);
  if (cached != null) return cached;

  final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
  if (projectId.isEmpty) return null;
  try {
    final token = await ref.read(googleOAuthProvider).getValidAccessToken();
    final bytes = await ref.read(firestoreClientProvider).fetchThumbnailBytes(
          projectId: projectId,
          accessToken: token,
          playlistId: key.playlistId,
          videoId: key.videoId,
        );
    if (bytes != null) {
      await cache.write(key.videoId, key.sha256, bytes);
    }
    return bytes;
  } catch (_) {
    return null;
  }
});

// Upload Queue Controller
class UploadQueueState {
  const UploadQueueState({
    this.items = const [],
    this.isRunning = false,
    this.isScanningCloud = false,
    this.autoConvertToM4a = true,
    this.skipCloudDuplicates = true,
    this.concurrency = 4,
    this.statusMessage = '',
    this.activeIndex = -1,
    this.batchProcessed = 0,
    this.batchTotal = 0,
    this.cloudMatchedCount = 0,
    this.cloudTotalCount = 0,
  });

  final List<UploadItem> items;
  final bool isRunning;
  final bool isScanningCloud;
  final bool autoConvertToM4a;
  final bool skipCloudDuplicates;
  final int concurrency;
  final String statusMessage;
  final int activeIndex;
  final int batchProcessed;
  final int batchTotal;
  final int cloudMatchedCount;
  final int cloudTotalCount;

  int get selectedCount => items.where((e) => e.selected && e.status != UploadStatus.unsupported).length;
  int get succeededCount => items.where((e) => e.status == UploadStatus.succeeded).length;
  int get duplicateCount => items.where((e) => e.status == UploadStatus.skippedDuplicate).length;
  int get failedCount => items.where((e) => e.status == UploadStatus.failed).length;
  int get doneOrSkippedCount => succeededCount + duplicateCount;

  UploadQueueState copyWith({
    List<UploadItem>? items,
    bool? isRunning,
    bool? isScanningCloud,
    bool? autoConvertToM4a,
    bool? skipCloudDuplicates,
    int? concurrency,
    String? statusMessage,
    int? activeIndex,
    int? batchProcessed,
    int? batchTotal,
    int? cloudMatchedCount,
    int? cloudTotalCount,
  }) =>
      UploadQueueState(
        items: items ?? this.items,
        isRunning: isRunning ?? this.isRunning,
        isScanningCloud: isScanningCloud ?? this.isScanningCloud,
        autoConvertToM4a: autoConvertToM4a ?? this.autoConvertToM4a,
        skipCloudDuplicates: skipCloudDuplicates ?? this.skipCloudDuplicates,
        concurrency: concurrency ?? this.concurrency,
        statusMessage: statusMessage ?? this.statusMessage,
        activeIndex: activeIndex ?? this.activeIndex,
        batchProcessed: batchProcessed ?? this.batchProcessed,
        batchTotal: batchTotal ?? this.batchTotal,
        cloudMatchedCount: cloudMatchedCount ?? this.cloudMatchedCount,
        cloudTotalCount: cloudTotalCount ?? this.cloudTotalCount,
      );
}

class _SimpleSemaphore {
  _SimpleSemaphore(this._permits);
  int _permits;
  final _waiters = <Completer<void>>[];

  Future<void> acquire() async {
    if (_permits > 0) {
      _permits--;
      return;
    }
    final c = Completer<void>();
    _waiters.add(c);
    return c.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else {
      _permits++;
    }
  }
}

class UploadQueueController extends Notifier<UploadQueueState> {
  static const _wakelockChannel = MethodChannel('dev.voidspace.tubevault/wakelock');
  bool _cancelRequested = false;
  ({Map<String, Set<String>> artistsByTitle, Set<String> titles})? _cloudIndex;

  /// Applies already-loaded cloud tracks (e.g. from the Library tab) so songs
  /// already in YouTube Music are auto-unchecked immediately without an extra scan!
  void applyCloudTracks(List<CloudUploadedTrack> cloudTracks) {
    if (cloudTracks.isEmpty) return;
    _cloudIndex = YtmLibraryClient.buildMatchIndex(cloudTracks);
    var matched = 0;
    final updated = state.items.map((item) {
      final isMatch = YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!);
      if (isMatch) {
        matched++;
        return item.copyWith(
          inCloudLibrary: true,
          selected: state.skipCloudDuplicates ? false : item.selected,
        );
      }
      return item;
    }).toList();
    state = state.copyWith(
      items: updated,
      cloudTotalCount: cloudTracks.length,
      cloudMatchedCount: matched,
    );
  }

  @override
  UploadQueueState build() => const UploadQueueState();

  Future<void> _setWakeLock(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _wakelockChannel.invokeMethod<bool>(on ? 'enable' : 'disable');
    } catch (_) {}
  }

  void setAutoConvert(bool enabled) {
    final updated = state.items.map((item) {
      if (item.status == UploadStatus.unsupported &&
          enabled &&
          AudioConverterService.isConvertibleFile(item.fileName)) {
        return item.copyWith(
          status: UploadStatus.queued,
          errorMessage: 'Will auto-convert to 320 kbps M4A before upload.',
        );
      }
      if (item.status == UploadStatus.queued &&
          !enabled &&
          !YtmUploadClient.isSupportedFile(item.fileName)) {
        return item.copyWith(
          status: UploadStatus.unsupported,
          errorMessage: 'Enable Auto-convert to upload this format.',
        );
      }
      return item;
    }).toList();
    state = state.copyWith(items: updated, autoConvertToM4a: enabled);
  }

  void setConcurrency(int count) {
    final clamped = count.clamp(1, 8);
    state = state.copyWith(concurrency: clamped);
  }

  void setSkipCloudDuplicates(bool enabled) {
    final updated = state.items.map((item) {
      if (item.inCloudLibrary) {
        return item.copyWith(selected: !enabled);
      }
      return item;
    }).toList();
    state = state.copyWith(items: updated, skipCloudDuplicates: enabled);
  }

  void toggleItemSelected(String path) {
    final updated = state.items.map((item) {
      if (item.path == path) {
        return item.copyWith(selected: !item.selected);
      }
      return item;
    }).toList();
    state = state.copyWith(items: updated);
  }

  void setAllSelected(bool selected) {
    final updated = state.items.map((item) {
      if (item.status == UploadStatus.unsupported) return item;
      return item.copyWith(selected: selected);
    }).toList();
    state = state.copyWith(items: updated);
  }

  void selectOnlyUnuploaded() {
    final updated = state.items.map((item) {
      final shouldSelect = !item.inCloudLibrary &&
          item.status != UploadStatus.succeeded &&
          item.status != UploadStatus.skippedDuplicate &&
          item.status != UploadStatus.unsupported;
      return item.copyWith(selected: shouldSelect);
    }).toList();
    state = state.copyWith(
      items: updated,
      statusMessage: 'Selected ${updated.where((e) => e.selected).length} unuploaded track(s).',
    );
  }

  void retryFailed() {
    if (state.isRunning) return;
    final updated = state.items.map((item) {
      if (item.status == UploadStatus.failed || item.status == UploadStatus.pausedAuth) {
        return item.copyWith(status: UploadStatus.queued, selected: true, progress: 0.0, errorMessage: '');
      }
      return item;
    }).toList();
    state = state.copyWith(items: updated, statusMessage: 'Re-queued failed tracks.');
  }

  /// Cross-device scan: fetches ALL songs already uploaded to YouTube Music and
  /// unselects matching local tracks automatically when `skipCloudDuplicates` is ON.
  Future<void> scanCloudLibraryAndMatch() async {
    if (state.isScanningCloud) return;
    final auth = await ref.read(secureStoreProvider).readYtmBrowserAuth();
    if (auth == null || auth.cookie.isEmpty) {
      state = state.copyWith(
        statusMessage: 'Connect your YouTube Music session in Accounts first.',
      );
      return;
    }

    state = state.copyWith(
      isScanningCloud: true,
      statusMessage: 'Scanning your YouTube Music cloud library...',
    );

    try {
      final cloudTracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(
            auth,
            limit: null,
            onProgress: (count) {
              state = state.copyWith(
                statusMessage: 'Scanning cloud library... ($count songs found)',
              );
            },
          );
      _cloudIndex = YtmLibraryClient.buildMatchIndex(cloudTracks);

      var matched = 0;
      final updated = state.items.map((item) {
        final isMatch = YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!);
        if (isMatch) {
          matched++;
          return item.copyWith(
            inCloudLibrary: true,
            selected: state.skipCloudDuplicates ? false : item.selected,
          );
        }
        return item.copyWith(inCloudLibrary: false);
      }).toList();

      state = state.copyWith(
        items: updated,
        isScanningCloud: false,
        cloudTotalCount: cloudTracks.length,
        cloudMatchedCount: matched,
        statusMessage:
            'Cloud scan complete: ${cloudTracks.length} in cloud, $matched matched & '
            '${state.skipCloudDuplicates ? 'deselected' : 'flagged'}.',
      );
    } catch (e) {
      state = state.copyWith(
        isScanningCloud: false,
        statusMessage: 'Cloud scan failed: $e',
      );
    }
  }

  static const int minSongSizeBytes = 500 * 1024; // 500 KB
  static const int minSongDurationMs = 45 * 1000; // 45 s

  /// Skips ringtones, notifications, and game SFX during bulk library/folder scans.
  /// Size must be >= 500 KB, and when duration is known (> 0) it must be > 45 s.
  static bool passesMusicFilter({required int sizeBytes, int durationMs = 0}) {
    if (sizeBytes < minSongSizeBytes) return false;
    if (durationMs > 0 && durationMs <= minSongDurationMs) return false;
    return true;
  }

  Future<void> addDiscoveredItems(List<DiscoveredAudioItem> discovered) async {
    final existing = state.items.map((e) => e.path).toSet();
    final localKeys = await ref.read(localDbProvider).getUploadedFileKeys();
    final added = <UploadItem>[];
    var matched = 0;
    var filteredOut = 0;

    for (final d in discovered) {
      if (existing.contains(d.uri)) continue;
      final directlySupported = YtmUploadClient.isSupportedFile(d.fileName);
      final convertible = AudioConverterService.isConvertibleFile(d.fileName);
      if (!directlySupported && !convertible) continue;
      if (!passesMusicFilter(sizeBytes: d.sizeBytes, durationMs: d.durationMs)) {
        filteredOut++;
        continue;
      }
      existing.add(d.uri);
      final willConvert = !directlySupported && convertible && state.autoConvertToM4a;
      var item = UploadItem(
        path: d.uri,
        fileName: d.fileName,
        sizeBytes: d.sizeBytes,
        title: d.title,
        artist: d.artist,
        album: d.album.isNotEmpty ? d.album : d.relativeFolder,
        localPath: d.filePath,
        status: (directlySupported || willConvert) ? UploadStatus.queued : UploadStatus.unsupported,
        errorMessage: directlySupported
            ? ''
            : willConvert
                ? 'Will auto-convert to 320 kbps M4A before upload.'
                : 'Unsupported format. Enable Auto-convert to upload.',
      );
      final matchesLocal = localKeys.contains('${d.fileName.toLowerCase()}|${d.sizeBytes}');
      final matchesCloud =
          _cloudIndex != null && YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!);
      if (matchesLocal || matchesCloud) {
        matched++;
        item = item.copyWith(
          inCloudLibrary: true,
          selected: state.skipCloudDuplicates ? false : true,
          errorMessage: matchesCloud
              ? 'Already in YouTube Music cloud'
              : 'Previously uploaded on this device',
        );
      }
      added.add(item);
    }

    final filterNote = filteredOut > 0 ? ', skipped $filteredOut short/small (<500 KB or ≤45 s)' : '';
    if (added.isNotEmpty) {
      final all = [...state.items, ...added];
      state = state.copyWith(
        items: all,
        cloudMatchedCount: all.where((e) => e.inCloudLibrary).length,
        statusMessage:
            'Added ${added.length} track(s)${matched > 0 ? ' ($matched already in cloud & deselected)' : ''}$filterNote.',
      );
      // If cloud library wasn't indexed yet, apply cached Library data or scan automatically!
      if (_cloudIndex == null) {
        final cached = ref.read(cloudLibraryProvider).value;
        if (cached != null && cached.isNotEmpty) {
          applyCloudTracks(cached);
        } else {
          unawaited(scanCloudLibraryAndMatch());
        }
      }
    } else {
      state = state.copyWith(
        statusMessage: filteredOut > 0
            ? 'No new songs found (skipped $filteredOut short/small file(s) <500 KB or ≤45 s).'
            : 'No new audio files found.',
      );
    }
  }

  Future<void> addPaths(List<String> paths) async {
    final existing = state.items.map((e) => e.path).toSet();
    final added = <UploadItem>[];
    var filteredOut = 0;

    for (final rawPath in paths) {
      final entityType = await FileSystemEntity.type(rawPath);
      if (entityType == FileSystemEntityType.directory) {
        final dir = Directory(rawPath);
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File && !existing.contains(entity.path)) {
            if (YtmUploadClient.isSupportedFile(entity.path) ||
                AudioConverterService.isConvertibleFile(entity.path)) {
              existing.add(entity.path);
              final inspected = await _inspectFile(entity, applyFilter: true);
              if (inspected == null) {
                filteredOut++;
              } else {
                added.add(inspected);
              }
            }
          }
        }
      } else if (entityType == FileSystemEntityType.file && !existing.contains(rawPath)) {
        existing.add(rawPath);
        final inspected = await _inspectFile(File(rawPath), applyFilter: false);
        if (inspected != null) added.add(inspected);
      }
    }

    final filterNote = filteredOut > 0 ? ' (skipped $filteredOut short/small file(s) <500 KB or ≤45 s)' : '';
    if (added.isNotEmpty) {
      final all = [...state.items, ...added];
      state = state.copyWith(
        items: all,
        cloudMatchedCount: all.where((e) => e.inCloudLibrary).length,
        statusMessage: 'Added ${added.length} file(s) to queue$filterNote.',
      );
    } else if (filteredOut > 0) {
      state = state.copyWith(
        statusMessage: 'No songs added$filterNote.',
      );
    }
  }

  Future<UploadItem?> _inspectFile(File file, {bool applyFilter = false}) async {
    final size = await file.length();
    if (applyFilter && size < minSongSizeBytes) return null;
    final fileName = p.basename(file.path);
    var title = '';
    var artist = '';
    var album = '';
    var durationMs = 0;
    final directlySupported = YtmUploadClient.isSupportedFile(file.path);
    final convertible = AudioConverterService.isConvertibleFile(file.path);
    final willConvert = !directlySupported && convertible && state.autoConvertToM4a;

    if (directlySupported || convertible) {
      try {
        final meta = readMetadata(file, getImage: false);
        title = meta.title ?? '';
        artist = meta.artist ?? '';
        album = meta.album ?? '';
        durationMs = meta.duration?.inMilliseconds ?? 0;
      } catch (_) {}
    }

    if (applyFilter && !passesMusicFilter(sizeBytes: size, durationMs: durationMs)) {
      return null;
    }

    var item = UploadItem(
      path: file.path,
      fileName: fileName,
      sizeBytes: size,
      title: title,
      artist: artist,
      album: album,
      status: (directlySupported || willConvert) ? UploadStatus.queued : UploadStatus.unsupported,
      errorMessage: directlySupported
          ? ''
          : willConvert
              ? 'Will auto-convert to 320 kbps M4A before upload.'
              : 'Unsupported format. Supported: ${YtmUploadClient.supportedExtensions.join(', ')}.',
    );
    if (_cloudIndex != null && YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!)) {
      item = item.copyWith(
        inCloudLibrary: true,
        selected: state.skipCloudDuplicates ? false : true,
      );
    }
    return item;
  }

  void clearCompleted() {
    if (state.isRunning) return;
    final remaining = state.items
        .where((i) =>
            i.status == UploadStatus.queued ||
            i.status == UploadStatus.converting ||
            i.status == UploadStatus.uploading ||
            i.status == UploadStatus.failed ||
            i.status == UploadStatus.pausedAuth)
        .toList();
    state = state.copyWith(
      items: remaining,
      cloudMatchedCount: remaining.where((e) => e.inCloudLibrary).length,
    );
  }

  void clearAll() {
    if (state.isRunning) return;
    state = UploadQueueState(
      autoConvertToM4a: state.autoConvertToM4a,
      skipCloudDuplicates: state.skipCloudDuplicates,
      cloudTotalCount: state.cloudTotalCount,
    );
  }

  void stopAfterCurrent() {
    _cancelRequested = true;
    state = state.copyWith(statusMessage: 'Stopping after current track...');
  }

  Future<void> startQueue() async {
    if (state.isRunning) return;
    final auth = await ref.read(secureStoreProvider).readYtmBrowserAuth();
    if (auth == null || auth.cookie.isEmpty) {
      state = state.copyWith(
        statusMessage: 'Connect your YouTube Music browser session in Accounts first.',
      );
      return;
    }

    _cancelRequested = false;
    final initialTotal = state.items
        .where((e) =>
            e.selected &&
            (e.status == UploadStatus.queued ||
                e.status == UploadStatus.failed ||
                e.status == UploadStatus.pausedAuth))
        .length;
    if (initialTotal == 0) {
      state = state.copyWith(statusMessage: 'No selected songs to upload.');
      return;
    }

    await _setWakeLock(true);
    var processed = 0;
    var nextCursor = 0;
    var authExpired = false;
    final workers = state.concurrency.clamp(1, 8);
    // Software AAC-LC has no 2-instance cap; 4 concurrent slots keeps 8-core phones busy.
    final convertGate = _SimpleSemaphore(4);

    state = state.copyWith(
      isRunning: true,
      batchProcessed: 0,
      batchTotal: initialTotal,
      activeIndex: -1,
      statusMessage: 'Starting upload (0 / $initialTotal, ${workers}x parallel)...',
    );

    final uploader = ref.read(ytmUploadClientProvider);
    final converter = ref.read(audioConverterProvider);
    final scanner = ref.read(mediaScannerProvider);
    final localDb = ref.read(localDbProvider);

    Future<void> runWorker() async {
      while (true) {
        if (_cancelRequested || authExpired) return;
        final i = nextCursor++;
        if (i >= state.items.length) return;

        // Re-read live item state so toggling checkboxes DURING upload works immediately!
        final item = state.items[i];
        if (!item.selected) continue;
        if (item.status != UploadStatus.queued &&
            item.status != UploadStatus.failed &&
            item.status != UploadStatus.pausedAuth) {
          continue;
        }

        final autoConvert = state.autoConvertToM4a;
        File? tempStaged;
        File? tempConverted;

        void updateItem(UploadItem next, {String? message, bool setActive = false}) {
          final copy = [...state.items];
          if (i < copy.length) copy[i] = next;
          // Keep Follow Current strictly calm during parallel uploads: track the
          // LOWEST index currently uploading/converting so it never bounces back & forth!
          var nextActive = state.activeIndex;
          if (setActive) {
            final leading = copy.indexWhere(
              (e) => e.status == UploadStatus.uploading || e.status == UploadStatus.converting,
            );
            nextActive = leading >= 0 ? leading : i;
          }
          state = state.copyWith(
            items: copy,
            activeIndex: nextActive,
            batchProcessed: processed,
            statusMessage: message ?? state.statusMessage,
          );
        }

        try {
          File? sourceFile;
          if (item.path.startsWith('content://')) {
            // Fast path: read MediaStore.DATA directly when Android allows POSIX access
            // (eliminates ~47 GB of temp file copies & flash writes on large libraries!).
            if (item.localPath.isNotEmpty) {
              try {
                final direct = File(item.localPath);
                if (await direct.exists()) {
                  final raf = await direct.open();
                  await raf.close();
                  sourceFile = direct;
                }
              } catch (_) {
                sourceFile = null;
              }
            }
            if (sourceFile == null) {
              updateItem(
                item.copyWith(
                  status: UploadStatus.uploading,
                  progress: 0.0,
                  errorMessage: 'Reading file from Android storage...',
                ),
                setActive: true,
              );
              final stagedPath = await scanner.copyUriToTemp(item.path, item.fileName);
              tempStaged = File(stagedPath);
              sourceFile = tempStaged;
            }
          } else {
            sourceFile = File(item.path);
            if (!await sourceFile.exists()) {
              processed++;
              updateItem(item.copyWith(status: UploadStatus.failed, errorMessage: 'File missing.'));
              continue;
            }
          }

          // Hardware-accelerated SHA-256 on Android (background thread, never blocks UI isolate).
          final String sha;
          if (item.sha256.isNotEmpty) {
            sha = item.sha256;
          } else if (Platform.isAndroid) {
            sha = await scanner.sha256File(sourceFile.path);
          } else {
            sha = await sha256FileInBackground(sourceFile.path);
          }
          if (await localDb.isHashUploaded(sha)) {
            processed++;
            updateItem(
              item.copyWith(
                sha256: sha,
                status: UploadStatus.skippedDuplicate,
                progress: 1.0,
                inCloudLibrary: true,
                selected: false,
                errorMessage: 'Already uploaded (matched SHA-256).',
              ),
              message: 'Processed $processed / $initialTotal (${workers}x parallel)',
            );
            continue;
          }

          File uploadFile = sourceFile;

          if (!YtmUploadClient.isSupportedFile(item.fileName)) {
            if (!autoConvert || !AudioConverterService.isConvertibleFile(item.fileName)) {
              processed++;
              updateItem(
                item.copyWith(
                  status: UploadStatus.unsupported,
                  errorMessage: 'Unsupported format and auto-convert is disabled.',
                ),
              );
              continue;
            }

            await convertGate.acquire();
            try {
              updateItem(
                item.copyWith(
                  sha256: sha,
                  status: UploadStatus.converting,
                  progress: 0.0,
                  errorMessage: 'Transcoding to 320 kbps M4A...',
                ),
                message: 'Converting ${item.displayTitle} ($processed / $initialTotal)',
                setActive: true,
              );

              final srcPath = sourceFile.path;
              final fallbackTitle = item.title;
              final fallbackArtist = item.artist;
              final fallbackAlbum = item.album;

              tempConverted = await converter.convertToM4a(inputFile: sourceFile);
              uploadFile = tempConverted;
              final outPath = uploadFile.path;

              // Copy tags & album art via top-level isolate helper (no controller `this` capture).
              await copyAudioTagsInBackground(
                srcPath: srcPath,
                outPath: outPath,
                fallbackTitle: fallbackTitle,
                fallbackArtist: fallbackArtist,
                fallbackAlbum: fallbackAlbum,
              );
            } finally {
              convertGate.release();
            }
          }

          updateItem(
            item.copyWith(
              sha256: sha,
              status: UploadStatus.uploading,
              progress: 0.0,
              errorMessage: tempConverted != null ? 'Uploading converted 320k M4A...' : '',
            ),
            message: 'Uploading $processed / $initialTotal (${workers}x parallel)',
            setActive: true,
          );

          var lastProgressAt = 0;
          final result = await uploader.uploadSong(
            file: uploadFile,
            auth: auth,
            onProgress: (progress) {
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              if (progress < 1.0 && (nowMs - lastProgressAt) < 250) return;
              lastProgressAt = nowMs;
              updateItem(state.items[i].copyWith(progress: progress));
            },
          );

          processed++;
          final inCloud = result.status == UploadStatus.succeeded ||
              result.status == UploadStatus.skippedDuplicate;
          updateItem(
            state.items[i].copyWith(
              status: result.status,
              progress: result.status == UploadStatus.succeeded ? 1.0 : state.items[i].progress,
              inCloudLibrary: inCloud ? true : state.items[i].inCloudLibrary,
              selected: inCloud ? false : state.items[i].selected,
              errorMessage: result.message,
            ),
            message: 'Uploading $processed / $initialTotal (${workers}x parallel)',
          );

          if (inCloud) {
            await localDb.recordUpload(
              sha256: sha,
              fileName: item.fileName,
              filePath: item.path,
              sizeBytes: item.sizeBytes,
              status: result.status.name,
            );
          }

          if (result.status == UploadStatus.pausedAuth) {
            authExpired = true;
            return;
          }
        } catch (e) {
          processed++;
          updateItem(
            state.items[i].copyWith(
              status: UploadStatus.failed,
              errorMessage: 'Conversion/upload error: $e',
            ),
          );
        } finally {
          if (tempConverted != null) {
            try {
              if (await tempConverted.exists()) await tempConverted.delete();
              final parent = tempConverted.parent;
              if (p.basename(parent.path).startsWith('conv_') && await parent.exists()) {
                await parent.delete(recursive: true);
              }
            } catch (_) {}
          }
          if (tempStaged != null) {
            try {
              if (await tempStaged.exists()) await tempStaged.delete();
              final parent = tempStaged.parent;
              if (parent.parent.path.endsWith('saf_stage') && await parent.exists()) {
                await parent.delete(recursive: true);
              }
            } catch (_) {}
          }
        }
      }
    }

    try {
      await Future.wait(List.generate(workers, (_) => runWorker()));

      state = state.copyWith(
        isRunning: false,
        activeIndex: -1,
        batchProcessed: processed,
        cloudMatchedCount: state.items.where((e) => e.inCloudLibrary).length,
        statusMessage: authExpired
            ? 'Paused ($processed / $initialTotal): browser session expired.'
            : _cancelRequested
                ? 'Stopped at $processed / $initialTotal (${state.succeededCount} uploaded, ${state.duplicateCount} dup, ${state.failedCount} failed).'
                : 'Done! $processed / $initialTotal (${state.succeededCount} uploaded, ${state.duplicateCount} dup, ${state.failedCount} failed).',
      );
      ref.invalidate(cloudLibraryProvider);
    } finally {
      await _setWakeLock(false);
    }
  }
}

final uploadQueueProvider = NotifierProvider<UploadQueueController, UploadQueueState>(
  UploadQueueController.new,
);

// Cloud uploaded tracks from music.youtube.com (full paginated fetch)
final cloudLibraryProvider = FutureProvider<List<CloudUploadedTrack>>((ref) async {
  final auth = await ref.read(secureStoreProvider).readYtmBrowserAuth();
  if (auth == null || auth.cookie.isEmpty) return const [];
  return ref.read(ytmLibraryClientProvider).fetchUploadedSongs(auth, limit: null);
});
