import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/models/models.dart';
import '../core/storage/archive_service.dart';
import '../core/storage/local_db.dart';
import '../core/storage/secure_store.dart';
import '../core/storage/thumb_cache.dart';
import '../core/utils/hash_utils.dart';
import '../features/archiver/drive_web_client.dart';
import '../features/archiver/innertube_playlist_client.dart';
import '../features/archiver/sync_engine.dart';
import '../features/archiver/thumbnail_processor.dart';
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

/// Removes any orphaned temp files left behind if the OS force-stopped the app mid-upload/export.
Future<void> cleanupOrphanedTempFiles() async {
  try {
    final tmp = await getTemporaryDirectory();
    if (!await tmp.exists()) return;
    await for (final entity in tmp.list()) {
      final base = p.basename(entity.path);
      if (entity is File &&
          (base.toLowerCase().endsWith('.m4a') || base.endsWith('.tvault.zip.tmp'))) {
        try {
          await entity.delete();
        } catch (_) {}
      } else if (entity is Directory &&
          (base.startsWith('conv_') || base.startsWith('tvault_import_'))) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
    final safStage = Directory(p.join(tmp.path, 'saf_stage'));
    if (await safStage.exists()) {
      await safStage.delete(recursive: true);
    }
    final altStage = Directory(p.join(tmp.parent.path, 'cache', 'saf_stage'));
    if (await altStage.exists()) {
      await altStage.delete(recursive: true);
    }
  } catch (_) {}
}

// Singletons
final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
final localDbProvider = Provider<LocalDb>((ref) => LocalDb());
final thumbCacheProvider = Provider<ThumbCache>((ref) => ThumbCache());
final innertubeClientProvider = Provider<InnertubePlaylistClient>((ref) => InnertubePlaylistClient());
final thumbnailProcessorProvider = Provider<ThumbnailProcessor>((ref) => ThumbnailProcessor());
final driveWebClientProvider = Provider<DriveWebClient>((ref) => DriveWebClient());
final ytmUploadClientProvider = Provider<YtmUploadClient>((ref) => YtmUploadClient());
final ytmLibraryClientProvider = Provider<YtmLibraryClient>((ref) => YtmLibraryClient());
final audioConverterProvider = Provider<AudioConverterService>((ref) => AudioConverterService());
final mediaScannerProvider = Provider<MediaScannerService>((ref) => MediaScannerService());

final archiveServiceProvider = Provider<ArchiveService>(
  (ref) => ArchiveService(
    localDb: ref.watch(localDbProvider),
    thumbCache: ref.watch(thumbCacheProvider),
  ),
);

final syncEngineProvider = Provider<SyncEngine>(
  (ref) => SyncEngine(
    innertube: ref.watch(innertubeClientProvider),
    thumbnails: ref.watch(thumbnailProcessorProvider),
    localDb: ref.watch(localDbProvider),
    thumbCache: ref.watch(thumbCacheProvider),
  ),
);

// Unified single-login account state
class AccountSnapshot {
  const AccountSnapshot({this.session});

  final GoogleBrowserSession? session;

  bool get hasMusic => session?.hasMusic ?? false;
  bool get hasYoutube => session?.hasYoutube ?? false;
  bool get hasDrive => session?.hasDrive ?? false;
  bool get isConnected => hasMusic || hasYoutube;
}

class AccountController extends AsyncNotifier<AccountSnapshot> {
  @override
  Future<AccountSnapshot> build() async {
    final store = ref.read(secureStoreProvider);
    return AccountSnapshot(session: await store.readBrowserSession());
  }

  Future<void> reload() async {
    state = const AsyncLoading();
    state = AsyncData(await build());
  }

  Future<void> saveSession(GoogleBrowserSession session) async {
    await ref.read(secureStoreProvider).writeBrowserSession(session);
    state = AsyncData(AccountSnapshot(session: session));
    ref.invalidate(cloudLibraryProvider);
  }

  /// Clears stored cookies only — never deletes local SQLite or `.tvault.zip` archives!
  Future<void> signOut() async {
    if (Platform.isAndroid) {
      try {
        const channel = MethodChannel('dev.voidspace.tubevault/cookies');
        await channel.invokeMethod<bool>('clearCookies');
      } catch (_) {}
    }
    await ref.read(secureStoreProvider).clearBrowserSession();
    state = const AsyncData(AccountSnapshot());
    ref.invalidate(cloudLibraryProvider);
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

// Archive & Google Drive sync state (serialized behind a FIFO async mutex)
class ArchiveState {
  const ArchiveState({
    this.config = const BackupConfig(),
    this.isBusy = false,
    this.progress = 0.0,
    this.statusMessage = '',
    this.error,
  });

  final BackupConfig config;
  final bool isBusy;
  final double progress;
  final String statusMessage;
  final String? error;

  ArchiveState copyWith({
    BackupConfig? config,
    bool? isBusy,
    double? progress,
    String? statusMessage,
    String? error,
    bool clearError = false,
  }) =>
      ArchiveState(
        config: config ?? this.config,
        isBusy: isBusy ?? this.isBusy,
        progress: progress ?? this.progress,
        statusMessage: statusMessage ?? this.statusMessage,
        error: clearError ? null : (error ?? this.error),
      );
}

class ArchiveController extends Notifier<ArchiveState> {
  Future<void> _mutexTail = Future<void>.value();
  static const int maxConflictRetries = 2;

  @override
  ArchiveState build() {
    unawaited(_loadConfig());
    return const ArchiveState();
  }

  Future<void> _loadConfig() async {
    final cfg = await ref.read(secureStoreProvider).readBackupConfig();
    state = state.copyWith(config: cfg);
  }

  Future<T> _runLocked<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _mutexTail = _mutexTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> setDriveSyncEnabled(bool enabled) async {
    final next = state.config.copyWith(driveSyncEnabled: enabled);
    await ref.read(secureStoreProvider).writeBackupConfig(next);
    state = state.copyWith(config: next, clearError: true);
  }

  /// Called by SyncController after SQLite changes; never blocks or breaks YT Music uploader.
  Future<void> handlePostSync({required String semanticHash, required bool changed}) async {
    final cfg = await ref.read(secureStoreProvider).readBackupConfig();
    if (!changed && cfg.localSemanticHash == semanticHash && cfg.localArchiveSizeBytes > 0) {
      state = state.copyWith(
        config: cfg,
        statusMessage: 'Archive already up to date (unchanged).',
        clearError: true,
      );
      return;
    }
    await rebuildLocalArchive();
    final afterCfg = await ref.read(secureStoreProvider).readBackupConfig();
    final session = await ref.read(secureStoreProvider).readBrowserSession();
    if (afterCfg.driveSyncEnabled && session != null && session.hasDrive) {
      await syncDriveNow();
    }
  }

  Future<void> rebuildLocalArchive({bool force = false}) => _runLocked(() async {
        final store = ref.read(secureStoreProvider);
        final cfg = await store.readBackupConfig();
        final currentHash = await ref.read(localDbProvider).computeSemanticHash();
        if (!force &&
            cfg.localSemanticHash == currentHash &&
            cfg.localArchivePath.isNotEmpty &&
            cfg.localArchiveSizeBytes > 0) {
          state = state.copyWith(
            config: cfg,
            statusMessage: 'Local .tvault.zip already matches current database.',
            clearError: true,
          );
          return;
        }

        state = state.copyWith(
          isBusy: true,
          progress: 0.0,
          statusMessage: 'Building tubevault-archive.tvault.zip...',
          clearError: true,
        );
        try {
          final res = await ref.read(archiveServiceProvider).exportRollingArchive();
          final updated = cfg.copyWith(
            localArchivePath: res.path,
            localArchiveUri: res.uri,
            localArchiveSizeBytes: res.sizeBytes,
            localSemanticHash: res.manifest.semanticHash,
            localUpdatedAt: DateTime.now().toUtc(),
          );
          await store.writeBackupConfig(updated);
          final missNote = res.manifest.missingThumbCount > 0
              ? ' (${res.manifest.missingThumbCount} missing thumb(s) skipped)'
              : '';
          state = state.copyWith(
            config: updated,
            isBusy: false,
            progress: 1.0,
            statusMessage:
                'Saved ${res.manifest.playlistCount} playlists, ${res.manifest.videoCount} videos$missNote.',
            clearError: true,
          );
        } catch (e) {
          state = state.copyWith(
            isBusy: false,
            statusMessage: 'Archive export failed.',
            error: e.toString(),
          );
        }
      });

  Future<void> importArchiveFile(String zipPath) => _runLocked(() async {
        state = state.copyWith(
          isBusy: true,
          progress: 0.0,
          statusMessage: 'Validating archive (pre-flight check)...',
          clearError: true,
        );
        try {
          final res = await ref.read(archiveServiceProvider).importAndMergeArchive(zipPath);
          ref.invalidate(playlistsProvider);
          ref.invalidate(allDownedVideosProvider);
          state = state.copyWith(
            isBusy: false,
            progress: 1.0,
            statusMessage:
                'Merged ${res.playlists} playlists, ${res.videos} videos, ${res.thumbsCopied} new thumbnails.',
            clearError: true,
          );
        } catch (e) {
          state = state.copyWith(
            isBusy: false,
            statusMessage: 'Archive import failed (local DB untouched).',
            error: e.toString(),
          );
          return;
        }
        // Rebuild local rolling zip to reflect merged state.
        unawaited(rebuildLocalArchive(force: true));
      });

  Future<void> shareArchive() async {
    final target = state.config.localArchiveUri.isNotEmpty
        ? state.config.localArchiveUri
        : state.config.localArchivePath;
    if (target.isEmpty) {
      await rebuildLocalArchive(force: true);
    }
    final cfg = await ref.read(secureStoreProvider).readBackupConfig();
    final finalTarget = cfg.localArchiveUri.isNotEmpty ? cfg.localArchiveUri : cfg.localArchivePath;
    if (finalTarget.isEmpty) return;
    try {
      await ref.read(archiveServiceProvider).shareArchive(pathOrUri: finalTarget);
    } catch (e) {
      state = state.copyWith(error: 'Share failed: $e');
    }
  }

  /// Conflict-safe bounded pull-merge-push (`maxConflictRetries = 2`).
  /// Drive errors never affect YT Music uploads or local playlist archiving.
  Future<void> syncDriveNow() => _runLocked(() async {
        final store = ref.read(secureStoreProvider);
        final session = await store.readBrowserSession();
        if (session == null || !session.hasDrive) {
          state = state.copyWith(
            error: 'Google Drive session not captured yet. Sign in once in Accounts.',
          );
          return;
        }

        final drive = ref.read(driveWebClientProvider);
        final archiveSvc = ref.read(archiveServiceProvider);
        var cfg = await store.readBackupConfig();

        state = state.copyWith(
          isBusy: true,
          progress: 0.0,
          statusMessage: 'Connecting to Google Drive...',
          clearError: true,
        );

        try {
          // Ensure staged local zip exists & reflects current SQLite state.
          final currentHash = await ref.read(localDbProvider).computeSemanticHash();
          final existingStaged = await archiveSvc.getStagedLocalZipFile();
          File stagedZip;
          if (existingStaged == null || cfg.localSemanticHash != currentHash) {
            state = state.copyWith(statusMessage: 'Updating local .tvault.zip before Drive sync...');
            final built = await archiveSvc.exportRollingArchive();
            stagedZip = built.localCopy;
            cfg = cfg.copyWith(
              localArchivePath: built.path,
              localArchiveUri: built.uri,
              localArchiveSizeBytes: built.sizeBytes,
              localSemanticHash: built.manifest.semanticHash,
              localUpdatedAt: DateTime.now().toUtc(),
            );
            await store.writeBackupConfig(cfg);
          } else {
            stagedZip = existingStaged;
          }

          final folderId = cfg.driveFolderId.isNotEmpty
              ? cfg.driveFolderId
              : await drive.findOrCreateFolder(session, folderName: 'TubeVault');

          final remote = await drive.findFileInFolder(
            session,
            folderId: folderId,
            fileName: archiveFileName,
          );

          // Fast skip when remote exists and nothing changed locally OR remotely.
          final remoteUnchanged = remote == null ||
              cfg.driveSyncedModifiedTime.isEmpty ||
              remote.modifiedTime == cfg.driveSyncedModifiedTime;
          if (remote != null &&
              remoteUnchanged &&
              cfg.driveSyncedSemanticHash == cfg.localSemanticHash) {
            state = state.copyWith(
              config: cfg.copyWith(driveFolderId: folderId, driveFileId: remote.fileId),
              isBusy: false,
              progress: 1.0,
              statusMessage: 'Google Drive backup is already up to date.',
              clearError: true,
            );
            return;
          }

          // Remote changed by another device -> pull, pre-flight validate, merge, rebuild, push!
          if (remote != null && !remoteUnchanged) {
            state = state.copyWith(
              statusMessage: 'Remote Drive backup changed — pulling & merging safely...',
            );
            final tmpBase = await getTemporaryDirectory();
            final tmpRemote = File(
              p.join(tmpBase.path, 'drive_pull_${DateTime.now().microsecondsSinceEpoch}.tvault.zip.tmp'),
            );
            try {
              await drive.downloadFile(session, fileId: remote.fileId, destFile: tmpRemote);
              await archiveSvc.importAndMergeArchive(tmpRemote.path);
              ref.invalidate(playlistsProvider);
              ref.invalidate(allDownedVideosProvider);
              final rebuilt = await archiveSvc.exportRollingArchive();
              stagedZip = rebuilt.localCopy;
              cfg = cfg.copyWith(
                localArchivePath: rebuilt.path,
                localArchiveUri: rebuilt.uri,
                localArchiveSizeBytes: rebuilt.sizeBytes,
                localSemanticHash: rebuilt.manifest.semanticHash,
                localUpdatedAt: DateTime.now().toUtc(),
              );
              await store.writeBackupConfig(cfg);
            } catch (e) {
              // Corrupt remote: abort push rather than overwriting or corrupting DB!
              state = state.copyWith(
                isBusy: false,
                statusMessage: 'Drive sync aborted: remote backup could not be validated.',
                error: '$e',
              );
              return;
            } finally {
              try {
                if (await tmpRemote.exists()) await tmpRemote.delete();
              } catch (_) {}
            }
          }

          // Upload / overwrite rolling zip on Drive.
          state = state.copyWith(statusMessage: 'Uploading tubevault-archive.tvault.zip to Drive...');
          final uploaded = await drive.uploadOrUpdateArchive(
            session,
            file: stagedZip,
            folderId: folderId,
            fileName: archiveFileName,
            existingFileId: remote?.fileId,
            onProgress: (p) => state = state.copyWith(progress: p),
          );

          final updatedCfg = cfg.copyWith(
            driveFolderId: folderId,
            driveFileId: uploaded.fileId,
            driveSyncedSemanticHash: cfg.localSemanticHash,
            driveSyncedModifiedTime: uploaded.modifiedTime,
            driveLastSyncedAt: DateTime.now().toUtc(),
          );
          await store.writeBackupConfig(updatedCfg);
          state = state.copyWith(
            config: updatedCfg,
            isBusy: false,
            progress: 1.0,
            statusMessage: 'Synced to Google Drive (TubeVault/$archiveFileName).',
            clearError: true,
          );
        } catch (e) {
          state = state.copyWith(
            isBusy: false,
            statusMessage: 'Google Drive sync failed (local backup is safe).',
            error: e.toString(),
          );
        }
      });

  Future<void> restoreFromDrive() => _runLocked(() async {
        final store = ref.read(secureStoreProvider);
        final session = await store.readBrowserSession();
        if (session == null || !session.hasDrive) {
          state = state.copyWith(error: 'Sign in with Google Drive session first.');
          return;
        }
        final drive = ref.read(driveWebClientProvider);
        final archiveSvc = ref.read(archiveServiceProvider);
        state = state.copyWith(
          isBusy: true,
          progress: 0.0,
          statusMessage: 'Looking up Drive backup...',
          clearError: true,
        );
        File? tmpRemote;
        try {
          final cfg = await store.readBackupConfig();
          final folderId = cfg.driveFolderId.isNotEmpty
              ? cfg.driveFolderId
              : await drive.findOrCreateFolder(session, folderName: 'TubeVault');
          final remote = await drive.findFileInFolder(
            session,
            folderId: folderId,
            fileName: archiveFileName,
          );
          if (remote == null) {
            state = state.copyWith(
              isBusy: false,
              statusMessage: 'No TubeVault backup found on Google Drive yet.',
            );
            return;
          }
          final tmpBase = await getTemporaryDirectory();
          tmpRemote = File(
            p.join(tmpBase.path, 'drive_restore_${DateTime.now().microsecondsSinceEpoch}.tvault.zip.tmp'),
          );
          state = state.copyWith(statusMessage: 'Downloading backup from Drive...');
          await drive.downloadFile(session, fileId: remote.fileId, destFile: tmpRemote);
          state = state.copyWith(statusMessage: 'Validating & merging backup...');
          final res = await archiveSvc.importAndMergeArchive(tmpRemote.path);
          ref.invalidate(playlistsProvider);
          ref.invalidate(allDownedVideosProvider);
          final rebuilt = await archiveSvc.exportRollingArchive();
          final updated = cfg.copyWith(
            driveFolderId: folderId,
            driveFileId: remote.fileId,
            driveSyncedModifiedTime: remote.modifiedTime,
            driveSyncedSemanticHash: rebuilt.manifest.semanticHash,
            driveLastSyncedAt: DateTime.now().toUtc(),
            localArchivePath: rebuilt.path,
            localArchiveUri: rebuilt.uri,
            localArchiveSizeBytes: rebuilt.sizeBytes,
            localSemanticHash: rebuilt.manifest.semanticHash,
            localUpdatedAt: DateTime.now().toUtc(),
          );
          await store.writeBackupConfig(updated);
          state = state.copyWith(
            config: updated,
            isBusy: false,
            progress: 1.0,
            statusMessage:
                'Restored ${res.playlists} playlists, ${res.videos} videos, ${res.thumbsCopied} thumbs.',
            clearError: true,
          );
        } catch (e) {
          state = state.copyWith(
            isBusy: false,
            statusMessage: 'Drive restore failed (local DB untouched).',
            error: e.toString(),
          );
        } finally {
          if (tmpRemote != null) {
            try {
              if (await tmpRemote.exists()) await tmpRemote.delete();
            } catch (_) {}
          }
        }
      });

  void clearError() => state = state.copyWith(clearError: true);
}

final archiveControllerProvider = NotifierProvider<ArchiveController, ArchiveState>(
  ArchiveController.new,
);

// Sync progress & runner (decoupled from archive/Drive side effects)
class SyncController extends Notifier<SyncProgress> {
  @override
  SyncProgress build() => const SyncProgress(stage: 'Idle');

  Future<SyncSummary?> syncOne(PlaylistSnapshot playlist, {bool deepRefresh = false}) async {
    if (state.isRunning) return null;
    state = SyncProgress(
      stage: 'Checking session...',
      playlistTitle: playlist.title,
      isRunning: true,
    );
    try {
      final session = await ref.read(secureStoreProvider).readBrowserSession();
      if (session == null || !session.hasYoutube) {
        throw StateError('Sign in once in Accounts to sync YouTube playlists.');
      }
      final summary = await ref.read(syncEngineProvider).syncPlaylist(
            session: session,
            playlist: playlist,
            deepRefresh: deepRefresh,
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
      unawaited(
        ref.read(archiveControllerProvider.notifier).handlePostSync(
              semanticHash: summary.semanticHash,
              changed: summary.changed,
            ),
      );
      return summary;
    } catch (e) {
      state = SyncProgress(stage: 'Sync failed', playlistTitle: playlist.title, error: e.toString());
      return null;
    }
  }

  Future<List<SyncSummary>> syncAll({bool deepRefresh = false}) async {
    if (state.isRunning) return const [];
    final playlists = await ref.read(localDbProvider).getPlaylists();
    if (playlists.isEmpty) return const [];

    final summaries = <SyncSummary>[];
    try {
      final session = await ref.read(secureStoreProvider).readBrowserSession();
      if (session == null || !session.hasYoutube) {
        throw StateError('Sign in once in Accounts to sync YouTube playlists.');
      }
      var anyChanged = false;
      var latestHash = '';
      for (final pl in playlists) {
        final s = await ref.read(syncEngineProvider).syncPlaylist(
              session: session,
              playlist: pl,
              deepRefresh: deepRefresh,
              onProgress: (p) => state = p,
            );
        summaries.add(s);
        if (s.changed) anyChanged = true;
        latestHash = s.semanticHash;
      }
      final totalDown = summaries.fold<int>(0, (acc, e) => acc + e.newlyDowned);
      state = SyncProgress(
        stage: 'Synced ${summaries.length} playlists ($totalDown newly down)',
        newDowned: totalDown,
      );
      ref.invalidate(playlistsProvider);
      ref.invalidate(allDownedVideosProvider);
      unawaited(
        ref.read(archiveControllerProvider.notifier).handlePostSync(
              semanticHash: latestHash,
              changed: anyChanged,
            ),
      );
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

// Thumbnail loader (100% local disk cache — zero cloud egress, value-equality record key!)
typedef ThumbnailCacheKey = ({String playlistId, String videoId, String sha256});

final thumbnailLoaderProvider =
    FutureProvider.family<Uint8List?, ThumbnailCacheKey>((ref, key) async {
  if (key.sha256.isEmpty) return null;
  return ref.read(thumbCacheProvider).read(key.videoId, key.sha256);
});

// Upload Queue Controller (completely independent of Google Drive sync health)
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

  int get selectedCount =>
      items.where((e) => e.selected && e.status != UploadStatus.unsupported).length;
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
  static const int minSongSizeBytes = 500 * 1024; // 500 KB
  static const int minSongDurationMs = 45 * 1000; // 45 s

  bool _cancelRequested = false;
  ({Map<String, Set<String>> artistsByTitle, Set<String> titles})? _cloudIndex;

  /// Skips ringtones, notifications, and game SFX during bulk library/folder scans.
  /// Size must be >= 500 KB, and when duration is known (> 0) it must be > 45 s.
  static bool passesMusicFilter({required int sizeBytes, int durationMs = 0}) {
    if (sizeBytes < minSongSizeBytes) return false;
    if (durationMs > 0 && durationMs <= minSongDurationMs) return false;
    return true;
  }

  void applyCloudTracks(List<CloudUploadedTrack> cloudTracks) {
    if (cloudTracks.isEmpty) return;
    _cloudIndex = YtmLibraryClient.buildMatchIndex(cloudTracks);
    var matched = 0;
    final updated = state.items.map((item) {
      if (YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!)) {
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

  void setConcurrency(int count) => state = state.copyWith(concurrency: count.clamp(1, 8));

  void setSkipCloudDuplicates(bool enabled) {
    final updated = state.items.map((item) {
      if (item.inCloudLibrary) return item.copyWith(selected: !enabled);
      return item;
    }).toList();
    state = state.copyWith(items: updated, skipCloudDuplicates: enabled);
  }

  void toggleItemSelected(String path) {
    final updated = state.items.map((item) {
      if (item.path == path) return item.copyWith(selected: !item.selected);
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

  Future<void> scanCloudLibraryAndMatch() async {
    if (state.isScanningCloud) return;
    final session = await ref.read(secureStoreProvider).readBrowserSession();
    if (session == null || !session.hasMusic) {
      state = state.copyWith(
        statusMessage: 'Sign in once in Accounts first.',
      );
      return;
    }

    state = state.copyWith(
      isScanningCloud: true,
      statusMessage: 'Scanning your YouTube Music cloud library...',
    );

    try {
      final cloudTracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(
            session,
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
        if (YtmLibraryClient.matchesCloudIndex(item, _cloudIndex!)) {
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
      state = state.copyWith(statusMessage: 'No songs added$filterNote.');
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
    final session = await ref.read(secureStoreProvider).readBrowserSession();
    if (session == null || !session.hasMusic) {
      state = state.copyWith(statusMessage: 'Sign in once in Accounts first.');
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

              await copyAudioTagsInBackground(
                srcPath: srcPath,
                outPath: uploadFile.path,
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
            auth: session,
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

// Cloud uploaded tracks from music.youtube.com (completely independent of Drive)
final cloudLibraryProvider = FutureProvider<List<CloudUploadedTrack>>((ref) async {
  final session = await ref.read(secureStoreProvider).readBrowserSession();
  if (session == null || !session.hasMusic) return const [];
  return ref.read(ytmLibraryClientProvider).fetchUploadedSongs(session, limit: null);
});
