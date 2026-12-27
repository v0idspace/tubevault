import 'dart:io';
import 'dart:typed_data';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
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
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
      final summary = await ref.read(syncEngineProvider).syncPlaylist(
            accessToken: token,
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
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
      for (final pl in playlists) {
        final s = await ref.read(syncEngineProvider).syncPlaylist(
              accessToken: token,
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

// Thumbnail loader (disk cache -> Firestore REST bytesValue fallback -> cache)
final thumbnailLoaderProvider = FutureProvider.family<Uint8List?, VideoSnapshot>((ref, video) async {
  if (!video.hasThumbnail) return null;
  final cache = ref.read(thumbCacheProvider);
  final cached = await cache.read(video.videoId, video.thumbnailSha256);
  if (cached != null) return cached;

  // Fallback to Firestore REST if configured & signed in.
  final projectId = await ref.read(secureStoreProvider).readFirebaseProjectId();
  if (projectId.isEmpty) return null;
  try {
    final token = await ref.read(googleOAuthProvider).getValidAccessToken();
    final bytes = await ref.read(firestoreClientProvider).fetchThumbnailBytes(
          projectId: projectId,
          accessToken: token,
          playlistId: video.playlistId,
          videoId: video.videoId,
        );
    if (bytes != null) {
      await cache.write(video.videoId, video.thumbnailSha256, bytes);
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
    this.autoConvertToM4a = true,
    this.statusMessage = '',
  });

  final List<UploadItem> items;
  final bool isRunning;
  final bool autoConvertToM4a;
  final String statusMessage;

  int get succeededCount => items.where((e) => e.status == UploadStatus.succeeded).length;
  int get duplicateCount => items.where((e) => e.status == UploadStatus.skippedDuplicate).length;
  int get failedCount => items.where((e) => e.status == UploadStatus.failed).length;
}

class UploadQueueController extends Notifier<UploadQueueState> {
  bool _cancelRequested = false;

  @override
  UploadQueueState build() => const UploadQueueState();

  void setAutoConvert(bool enabled) {
    state = UploadQueueState(
      items: state.items
          .map((item) {
            if (item.status == UploadStatus.unsupported &&
                enabled &&
                AudioConverterService.isConvertibleFile(item.path)) {
              return item.copyWith(
                status: UploadStatus.queued,
                errorMessage: 'Will auto-convert to 320 kbps M4A before upload.',
              );
            }
            if (item.status == UploadStatus.queued &&
                !enabled &&
                !YtmUploadClient.isSupportedFile(item.path)) {
              return item.copyWith(
                status: UploadStatus.unsupported,
                errorMessage: 'Enable Auto-convert to upload this format.',
              );
            }
            return item;
          })
          .toList(),
      isRunning: state.isRunning,
      autoConvertToM4a: enabled,
      statusMessage: state.statusMessage,
    );
  }

  Future<void> addDiscoveredItems(List<DiscoveredAudioItem> discovered) async {
    final existing = state.items.map((e) => e.path).toSet();
    final added = <UploadItem>[];

    for (final d in discovered) {
      if (existing.contains(d.uri)) continue;
      final directlySupported = YtmUploadClient.isSupportedFile(d.fileName);
      final convertible = AudioConverterService.isConvertibleFile(d.fileName);
      if (!directlySupported && !convertible) continue;
      existing.add(d.uri);
      final willConvert = !directlySupported && convertible && state.autoConvertToM4a;
      added.add(UploadItem(
        path: d.uri,
        fileName: d.fileName,
        sizeBytes: d.sizeBytes,
        title: d.title,
        artist: d.artist,
        album: d.album.isNotEmpty ? d.album : d.relativeFolder,
        status: (directlySupported || willConvert) ? UploadStatus.queued : UploadStatus.unsupported,
        errorMessage: directlySupported
            ? ''
            : willConvert
                ? 'Will auto-convert to 320 kbps M4A before upload.'
                : 'Unsupported format. Enable Auto-convert to upload.',
      ));
    }

    if (added.isNotEmpty) {
      state = UploadQueueState(
        items: [...state.items, ...added],
        isRunning: state.isRunning,
        autoConvertToM4a: state.autoConvertToM4a,
        statusMessage: 'Added ${added.length} track(s) from nested folders.',
      );
    } else {
      state = UploadQueueState(
        items: state.items,
        isRunning: state.isRunning,
        autoConvertToM4a: state.autoConvertToM4a,
        statusMessage: 'No new audio files found.',
      );
    }
  }

  Future<void> addPaths(List<String> paths) async {
    final existing = state.items.map((e) => e.path).toSet();
    final added = <UploadItem>[];

    for (final rawPath in paths) {
      final entityType = await FileSystemEntity.type(rawPath);
      if (entityType == FileSystemEntityType.directory) {
        final dir = Directory(rawPath);
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File && !existing.contains(entity.path)) {
            if (YtmUploadClient.isSupportedFile(entity.path) ||
                AudioConverterService.isConvertibleFile(entity.path)) {
              existing.add(entity.path);
              added.add(await _inspectFile(entity));
            }
          }
        }
      } else if (entityType == FileSystemEntityType.file && !existing.contains(rawPath)) {
        existing.add(rawPath);
        added.add(await _inspectFile(File(rawPath)));
      }
    }

    if (added.isNotEmpty) {
      state = UploadQueueState(
        items: [...state.items, ...added],
        isRunning: state.isRunning,
        autoConvertToM4a: state.autoConvertToM4a,
        statusMessage: 'Added ${added.length} file(s) to queue.',
      );
    }
  }

  Future<UploadItem> _inspectFile(File file) async {
    final size = await file.length();
    final fileName = p.basename(file.path);
    var title = '';
    var artist = '';
    var album = '';
    final directlySupported = YtmUploadClient.isSupportedFile(file.path);
    final convertible = AudioConverterService.isConvertibleFile(file.path);
    final willConvert = !directlySupported && convertible && state.autoConvertToM4a;

    if (directlySupported || convertible) {
      try {
        final meta = readMetadata(file, getImage: false);
        title = meta.title ?? '';
        artist = meta.artist ?? '';
        album = meta.album ?? '';
      } catch (_) {
        // Fallback to filename if tags are absent or malformed.
      }
    }

    return UploadItem(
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
  }

  void clearCompleted() {
    state = UploadQueueState(
      items: state.items
          .where((i) =>
              i.status == UploadStatus.queued ||
              i.status == UploadStatus.converting ||
              i.status == UploadStatus.uploading ||
              i.status == UploadStatus.failed ||
              i.status == UploadStatus.pausedAuth)
          .toList(),
      isRunning: state.isRunning,
      autoConvertToM4a: state.autoConvertToM4a,
    );
  }

  void clearAll() {
    if (state.isRunning) return;
    state = UploadQueueState(autoConvertToM4a: state.autoConvertToM4a);
  }

  void stopAfterCurrent() {
    _cancelRequested = true;
  }

  Future<void> startQueue() async {
    if (state.isRunning) return;
    final auth = await ref.read(secureStoreProvider).readYtmBrowserAuth();
    if (auth == null || auth.cookie.isEmpty) {
      state = UploadQueueState(
        items: state.items,
        isRunning: false,
        autoConvertToM4a: state.autoConvertToM4a,
        statusMessage: 'Connect your YouTube Music browser session in Accounts first.',
      );
      return;
    }

    _cancelRequested = false;
    final autoConvert = state.autoConvertToM4a;
    state = UploadQueueState(
      items: state.items,
      isRunning: true,
      autoConvertToM4a: autoConvert,
      statusMessage: 'Starting upload queue...',
    );

    final uploader = ref.read(ytmUploadClientProvider);
    final converter = ref.read(audioConverterProvider);
    final scanner = ref.read(mediaScannerProvider);
    final localDb = ref.read(localDbProvider);
    final list = [...state.items];

    for (var i = 0; i < list.length; i++) {
      if (_cancelRequested) break;
      final item = list[i];
      if (item.status != UploadStatus.queued &&
          item.status != UploadStatus.failed &&
          item.status != UploadStatus.pausedAuth) {
        continue;
      }

      File? tempStaged;
      File? tempConverted;

      try {
        File sourceFile;
        if (item.path.startsWith('content://')) {
          list[i] = item.copyWith(
            status: UploadStatus.uploading,
            progress: 0.0,
            errorMessage: 'Reading file from Android storage...',
          );
          state = UploadQueueState(
            items: [...list],
            isRunning: true,
            autoConvertToM4a: autoConvert,
            statusMessage: 'Staging ${item.displayTitle}...',
          );
          final stagedPath = await scanner.copyUriToTemp(item.path, item.fileName);
          tempStaged = File(stagedPath);
          sourceFile = tempStaged;
        } else {
          sourceFile = File(item.path);
          if (!await sourceFile.exists()) {
            list[i] = item.copyWith(status: UploadStatus.failed, errorMessage: 'File missing.');
            state = UploadQueueState(
              items: [...list],
              isRunning: true,
              autoConvertToM4a: autoConvert,
            );
            continue;
          }
        }

        // Local SHA-256 deduplication on ORIGINAL file so re-scans skip conversion too!
        final sha = item.sha256.isNotEmpty ? item.sha256 : await HashUtils.sha256File(sourceFile);
        if (await localDb.isHashUploaded(sha)) {
          list[i] = item.copyWith(
            sha256: sha,
            status: UploadStatus.skippedDuplicate,
            progress: 1.0,
            errorMessage: 'Already uploaded earlier (matched SHA-256).',
          );
          state = UploadQueueState(
            items: [...list],
            isRunning: true,
            autoConvertToM4a: autoConvert,
            statusMessage: 'Skipped duplicate: ${item.displayTitle}',
          );
          continue;
        }

        File uploadFile = sourceFile;

        if (!YtmUploadClient.isSupportedFile(item.fileName)) {
          if (!autoConvert || !AudioConverterService.isConvertibleFile(item.fileName)) {
            list[i] = item.copyWith(
              status: UploadStatus.unsupported,
              errorMessage: 'Unsupported format and auto-convert is disabled.',
            );
            state = UploadQueueState(
              items: [...list],
              isRunning: true,
              autoConvertToM4a: autoConvert,
            );
            continue;
          }

          list[i] = item.copyWith(
            sha256: sha,
            status: UploadStatus.converting,
            progress: 0.0,
            errorMessage: 'Transcoding to 320 kbps M4A...',
          );
          state = UploadQueueState(
            items: [...list],
            isRunning: true,
            autoConvertToM4a: autoConvert,
            statusMessage: 'Converting ${item.displayTitle} → 320 kbps M4A...',
          );

          // Best-effort metadata read from original before transcoding
          AudioMetadata? sourceMeta;
          try {
            sourceMeta = readMetadata(sourceFile, getImage: true);
          } catch (_) {}

          tempConverted = await converter.convertToM4a(inputFile: sourceFile);
          uploadFile = tempConverted;

          // Best-effort copy of title/artist/album/cover art onto converted M4A
          try {
            final tTitle = sourceMeta?.title ?? item.title;
            final tArtist = sourceMeta?.artist ?? item.artist;
            final tAlbum = sourceMeta?.album ?? item.album;
            final pics = sourceMeta?.pictures ?? const [];
            if (tTitle.isNotEmpty || tArtist.isNotEmpty || tAlbum.isNotEmpty || pics.isNotEmpty) {
              updateMetadata(uploadFile, (m) {
                if (tTitle.isNotEmpty) m.setTitle(tTitle);
                if (tArtist.isNotEmpty) m.setArtist(tArtist);
                if (tAlbum.isNotEmpty) m.setAlbum(tAlbum);
                if (pics.isNotEmpty) m.setPictures(pics);
              });
            }
          } catch (_) {}
        }

        list[i] = item.copyWith(
          sha256: sha,
          status: UploadStatus.uploading,
          progress: 0.0,
          errorMessage: tempConverted != null ? 'Uploading converted 320k M4A...' : '',
        );
        state = UploadQueueState(
          items: [...list],
          isRunning: true,
          autoConvertToM4a: autoConvert,
          statusMessage: 'Uploading ${item.displayTitle}...',
        );

        final result = await uploader.uploadSong(
          file: uploadFile,
          auth: auth,
          onProgress: (progress) {
            list[i] = list[i].copyWith(progress: progress);
            state = UploadQueueState(
              items: [...list],
              isRunning: true,
              autoConvertToM4a: autoConvert,
              statusMessage: 'Uploading ${item.displayTitle} (${(progress * 100).round()}%)',
            );
          },
        );

        list[i] = list[i].copyWith(
          status: result.status,
          progress: result.status == UploadStatus.succeeded ? 1.0 : list[i].progress,
          errorMessage: result.message,
        );

        if (result.status == UploadStatus.succeeded ||
            result.status == UploadStatus.skippedDuplicate) {
          await localDb.recordUpload(
            sha256: sha,
            fileName: item.fileName,
            filePath: item.path,
            sizeBytes: item.sizeBytes,
            status: result.status.name,
          );
        }

        if (result.status == UploadStatus.pausedAuth) {
          state = UploadQueueState(
            items: [...list],
            isRunning: false,
            autoConvertToM4a: autoConvert,
            statusMessage: 'Upload paused: browser session expired. Update it in Accounts.',
          );
          return;
        }
      } catch (e) {
        list[i] = list[i].copyWith(
          status: UploadStatus.failed,
          errorMessage: 'Conversion/upload error: $e',
        );
      } finally {
        if (tempConverted != null && await tempConverted.exists()) {
          try {
            await tempConverted.delete();
          } catch (_) {}
        }
        if (tempStaged != null && await tempStaged.exists()) {
          try {
            await tempStaged.delete();
          } catch (_) {}
        }
      }

      state = UploadQueueState(
        items: [...list],
        isRunning: true,
        autoConvertToM4a: autoConvert,
      );
    }

    final ok = list.where((e) => e.status == UploadStatus.succeeded).length;
    final dup = list.where((e) => e.status == UploadStatus.skippedDuplicate).length;
    final fail = list.where((e) => e.status == UploadStatus.failed).length;
    state = UploadQueueState(
      items: [...list],
      isRunning: false,
      autoConvertToM4a: autoConvert,
      statusMessage: _cancelRequested
          ? 'Stopped. Uploaded $ok, duplicates $dup, failed $fail.'
          : 'Finished! Uploaded $ok, duplicates $dup, failed $fail.',
    );
    ref.invalidate(cloudLibraryProvider);
  }
}

final uploadQueueProvider = NotifierProvider<UploadQueueController, UploadQueueState>(
  UploadQueueController.new,
);

// Cloud uploaded tracks from music.youtube.com
final cloudLibraryProvider = FutureProvider<List<CloudUploadedTrack>>((ref) async {
  final auth = await ref.read(secureStoreProvider).readYtmBrowserAuth();
  if (auth == null || auth.cookie.isEmpty) return const [];
  return ref.read(ytmLibraryClientProvider).fetchUploadedSongs(auth, limit: 250);
});
