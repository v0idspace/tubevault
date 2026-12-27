import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/models.dart';
import '../utils/hash_utils.dart';

/// Offline SQLite database for playlists, video snapshots, and uploaded file dedup hashes.
///
/// v2.0 keeps schema version 1 so v1.0 upgrades retain all local data without loss.
/// `upload_history.file_path` stays strictly device-local (stripped on archive export
/// and preserved locally during cross-device `importMerge()`).
class LocalDb {
  LocalDb({this.overridePath});

  /// Optional explicit DB path for automated unit tests.
  final String? overridePath;

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database async {
    if (_db != null) return _db!;
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  Future<Database> _open() async {
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final String dbPath;
    if (overridePath != null) {
      dbPath = overridePath!;
      await Directory(p.dirname(dbPath)).create(recursive: true);
    } else {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      dbPath = p.join(dir.path, 'tubevault.db');
    }
    final db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE playlists (
            playlist_id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            description TEXT DEFAULT '',
            channel_title TEXT DEFAULT '',
            item_count INTEGER DEFAULT 0,
            available_count INTEGER DEFAULT 0,
            downed_count INTEGER DEFAULT 0,
            last_synced_at TEXT,
            is_pinned INTEGER DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE videos (
            playlist_id TEXT NOT NULL,
            video_id TEXT NOT NULL,
            video_url TEXT NOT NULL,
            position INTEGER DEFAULT 0,
            title TEXT NOT NULL,
            description TEXT DEFAULT '',
            channel_title TEXT DEFAULT '',
            channel_id TEXT DEFAULT '',
            published_at TEXT,
            added_to_playlist_at TEXT,
            duration_iso TEXT DEFAULT '',
            duration_seconds INTEGER DEFAULT 0,
            view_count INTEGER DEFAULT 0,
            like_count INTEGER DEFAULT 0,
            tags TEXT DEFAULT '',
            category_id TEXT DEFAULT '',
            license TEXT DEFAULT '',
            region_blocked TEXT DEFAULT '',
            status TEXT DEFAULT 'available',
            status_reason TEXT DEFAULT '',
            first_seen_at TEXT NOT NULL,
            last_seen_available_at TEXT,
            last_checked_at TEXT NOT NULL,
            downed_at TEXT,
            thumbnail_width INTEGER DEFAULT 0,
            thumbnail_height INTEGER DEFAULT 0,
            thumbnail_bytes INTEGER DEFAULT 0,
            thumbnail_mime TEXT DEFAULT 'image/jpeg',
            thumbnail_sha256 TEXT DEFAULT '',
            PRIMARY KEY (playlist_id, video_id)
          )
        ''');
        await db.execute('''
          CREATE INDEX idx_videos_status ON videos (status)
        ''');
        await db.execute('''
          CREATE TABLE upload_history (
            sha256 TEXT PRIMARY KEY,
            file_name TEXT NOT NULL,
            file_path TEXT DEFAULT '',
            size_bytes INTEGER DEFAULT 0,
            uploaded_at TEXT NOT NULL,
            status TEXT NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Explicit migration scaffold for future v2.x schema additions.
        // Keeping v2.0 at schema version 1 preserves all v1.0 local SQLite data as-is.
      },
    );
    _db = db;
    return db;
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    _opening = null;
    if (db != null) await db.close();
  }

  Future<void> upsertPlaylist(PlaylistSnapshot playlist) async {
    final db = await database;
    await db.insert(
      'playlists',
      playlist.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<PlaylistSnapshot>> getPlaylists() async {
    final db = await database;
    final rows = await db.query(
      'playlists',
      orderBy: 'is_pinned DESC, last_synced_at DESC, title COLLATE NOCASE ASC',
    );
    return rows.map(PlaylistSnapshot.fromDbMap).toList();
  }

  Future<PlaylistSnapshot?> getPlaylist(String playlistId) async {
    final db = await database;
    final rows = await db.query(
      'playlists',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      limit: 1,
    );
    return rows.isEmpty ? null : PlaylistSnapshot.fromDbMap(rows.first);
  }

  Future<void> deletePlaylist(String playlistId) async {
    final db = await database;
    final batch = db.batch();
    batch.delete('videos', where: 'playlist_id = ?', whereArgs: [playlistId]);
    batch.delete('playlists', where: 'playlist_id = ?', whereArgs: [playlistId]);
    await batch.commit(noResult: true);
  }

  Future<void> upsertVideos(List<VideoSnapshot> videos) async {
    if (videos.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < videos.length; i += 500) {
        final end = (i + 500 > videos.length) ? videos.length : i + 500;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          batch.insert(
            'videos',
            videos[j].toDbMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    });
  }

  Future<List<VideoSnapshot>> getAllVideos() async {
    final db = await database;
    final rows = await db.query(
      'videos',
      orderBy: 'playlist_id ASC, video_id ASC',
    );
    return rows.map(VideoSnapshot.fromDbMap).toList();
  }

  Future<List<VideoSnapshot>> getVideosForPlaylist(
    String playlistId, {
    String? searchQuery,
    bool downedOnly = false,
  }) async {
    final db = await database;
    final where = <String>['playlist_id = ?'];
    final args = <Object?>[playlistId];
    if (downedOnly) {
      where.add("status != 'available'");
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim()}%';
      where.add('(title LIKE ? OR channel_title LIKE ? OR description LIKE ?)');
      args.addAll([q, q, q]);
    }
    final rows = await db.query(
      'videos',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'position ASC, title COLLATE NOCASE ASC',
    );
    return rows.map(VideoSnapshot.fromDbMap).toList();
  }

  Future<List<VideoSnapshot>> getAllDownedVideos({String? searchQuery}) async {
    final db = await database;
    final where = <String>["status != 'available'"];
    final args = <Object?>[];
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim()}%';
      where.add('(title LIKE ? OR channel_title LIKE ? OR description LIKE ?)');
      args.addAll([q, q, q]);
    }
    final rows = await db.query(
      'videos',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'downed_at DESC, title COLLATE NOCASE ASC',
    );
    return rows.map(VideoSnapshot.fromDbMap).toList();
  }

  Future<bool> isHashUploaded(String sha256) async {
    final db = await database;
    final rows = await db.query(
      'upload_history',
      columns: ['sha256'],
      where: 'sha256 = ?',
      whereArgs: [sha256],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<Set<String>> getUploadedFileKeys() async {
    final db = await database;
    final rows = await db.query('upload_history', columns: ['file_name', 'size_bytes']);
    return {
      for (final r in rows)
        '${((r['file_name'] as String?) ?? '').toLowerCase()}|${r['size_bytes'] ?? 0}',
    };
  }

  /// Export-safe upload ledger: omits device-local `file_path` for privacy.
  Future<List<Map<String, Object?>>> getAllUploadHistoryForExport() async {
    final db = await database;
    final rows = await db.query(
      'upload_history',
      columns: ['sha256', 'file_name', 'size_bytes', 'uploaded_at', 'status'],
      orderBy: 'sha256 ASC',
    );
    return rows.map((r) => Map<String, Object?>.from(r)).toList();
  }

  Future<void> recordUpload({
    required String sha256,
    required String fileName,
    required String filePath,
    required int sizeBytes,
    required String status,
  }) async {
    final db = await database;
    await db.insert(
      'upload_history',
      {
        'sha256': sha256,
        'file_name': fileName,
        'file_path': filePath,
        'size_bytes': sizeBytes,
        'uploaded_at': DateTime.now().toUtc().toIso8601String(),
        'status': status,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearUploadHistory() async {
    final db = await database;
    await db.delete('upload_history');
  }

  /// Deterministic hash of canonical archive state **excluding** volatile `lastCheckedAt`
  /// and `lastSyncedAt` so no-op syncs skip rewriting/re-uploading ~180 MB archives.
  static String computeSemanticHashFromData({
    required List<PlaylistSnapshot> playlists,
    required List<VideoSnapshot> videos,
    required List<Map<String, Object?>> uploadHistory,
  }) {
    final sortedPlaylists = [...playlists]
      ..sort((a, b) => a.playlistId.compareTo(b.playlistId));
    final sortedVideos = [...videos]
      ..sort((a, b) {
        final c = a.playlistId.compareTo(b.playlistId);
        return c != 0 ? c : a.videoId.compareTo(b.videoId);
      });
    final sortedUploads = [...uploadHistory]
      ..sort((a, b) => ((a['sha256'] as String?) ?? '').compareTo((b['sha256'] as String?) ?? ''));

    final canonical = jsonEncode({
      'p': [
        for (final pl in sortedPlaylists)
          [pl.playlistId, pl.title, pl.description, pl.channelTitle, pl.itemCount, pl.downedCount, pl.isPinned],
      ],
      'v': [
        for (final v in sortedVideos)
          [
            v.playlistId,
            v.videoId,
            v.position,
            v.title,
            v.description,
            v.channelTitle,
            v.durationSeconds,
            v.viewCount,
            v.likeCount,
            v.status.wireValue,
            v.statusReason,
            v.downedAt?.toUtc().toIso8601String(),
            v.thumbnailSha256,
            v.tags,
          ],
      ],
      'u': [
        for (final u in sortedUploads)
          [u['sha256'], u['file_name'], u['size_bytes'], u['status']],
      ],
    });
    return HashUtils.sha256Hex(utf8.encode(canonical));
  }

  Future<String> computeSemanticHash() async => computeSemanticHashFromData(
        playlists: await getPlaylists(),
        videos: await getAllVideos(),
        uploadHistory: await getAllUploadHistoryForExport(),
      );

  /// Pure deterministic merge helper for two VideoSnapshots of the same `(playlistId, videoId)`.
  /// Never overwrites rich archived metadata with a tombstone stub!
  static VideoSnapshot mergeVideoSnapshots(VideoSnapshot local, VideoSnapshot incoming) {
    final localRich = local.hasRichMetadata;
    final incomingRich = incoming.hasRichMetadata;
    final pickIncomingMeta = incomingRich &&
        (!localRich ||
            (local.isDown && !incoming.isDown) ||
            (!incoming.isDown &&
                !local.isDown &&
                incoming.lastCheckedAt.isAfter(local.lastCheckedAt)) ||
            (incoming.isDown &&
                local.isDown &&
                incoming.description.length > local.description.length));

    final earliestFirstSeen =
        incoming.firstSeenAt.isBefore(local.firstSeenAt) ? incoming.firstSeenAt : local.firstSeenAt;
    final latestChecked =
        incoming.lastCheckedAt.isAfter(local.lastCheckedAt) ? incoming.lastCheckedAt : local.lastCheckedAt;
    DateTime? latestAvailable;
    if (local.lastSeenAvailableAt == null) {
      latestAvailable = incoming.lastSeenAvailableAt;
    } else if (incoming.lastSeenAvailableAt == null) {
      latestAvailable = local.lastSeenAvailableAt;
    } else {
      latestAvailable = incoming.lastSeenAvailableAt!.isAfter(local.lastSeenAvailableAt!)
          ? incoming.lastSeenAvailableAt
          : local.lastSeenAvailableAt;
    }

    // Status: newer check wins unless older check is actually downed while newer has nothing richer.
    final newer = incoming.lastCheckedAt.isAfter(local.lastCheckedAt) ? incoming : local;
    final DateTime? mergedDownedAt;
    if (!newer.isDown) {
      mergedDownedAt = null;
    } else if (local.downedAt == null) {
      mergedDownedAt = incoming.downedAt;
    } else if (incoming.downedAt == null) {
      mergedDownedAt = local.downedAt;
    } else {
      mergedDownedAt = incoming.downedAt!.isBefore(local.downedAt!) ? incoming.downedAt : local.downedAt;
    }

    final mergedTags = <String>{...local.tags, ...incoming.tags}.toList()..sort();
    final meta = pickIncomingMeta ? incoming : local;
    final thumbSrc = local.hasThumbnail ? local : incoming;

    return VideoSnapshot(
      playlistId: local.playlistId,
      videoId: local.videoId,
      videoUrl: meta.videoUrl.isNotEmpty ? meta.videoUrl : local.videoUrl,
      position: newer.position,
      title: meta.title.isNotEmpty ? meta.title : local.title,
      description: meta.description.isNotEmpty ? meta.description : local.description,
      channelTitle: meta.channelTitle.isNotEmpty ? meta.channelTitle : local.channelTitle,
      channelId: meta.channelId.isNotEmpty ? meta.channelId : local.channelId,
      publishedAt: meta.publishedAt ?? local.publishedAt ?? incoming.publishedAt,
      addedToPlaylistAt: local.addedToPlaylistAt ?? incoming.addedToPlaylistAt,
      durationIso: meta.durationIso.isNotEmpty ? meta.durationIso : local.durationIso,
      durationSeconds: meta.durationSeconds > 0 ? meta.durationSeconds : local.durationSeconds,
      viewCount: meta.viewCount >= local.viewCount ? meta.viewCount : local.viewCount,
      likeCount: meta.likeCount >= local.likeCount ? meta.likeCount : local.likeCount,
      tags: mergedTags,
      categoryId: meta.categoryId.isNotEmpty ? meta.categoryId : local.categoryId,
      license: meta.license.isNotEmpty ? meta.license : local.license,
      regionBlocked: <String>{...local.regionBlocked, ...incoming.regionBlocked}.toList()..sort(),
      status: newer.status,
      statusReason: newer.statusReason,
      firstSeenAt: earliestFirstSeen,
      lastSeenAvailableAt: latestAvailable,
      lastCheckedAt: latestChecked,
      downedAt: mergedDownedAt,
      thumbnailWidth: thumbSrc.thumbnailWidth,
      thumbnailHeight: thumbSrc.thumbnailHeight,
      thumbnailBytes: thumbSrc.thumbnailBytes,
      thumbnailMime: thumbSrc.thumbnailMime,
      thumbnailSha256: thumbSrc.thumbnailSha256,
    );
  }

  /// Non-destructive transactional merge of an imported/remote archive into local SQLite.
  /// Preserves any existing device-local `upload_history.file_path`.
  Future<({int mergedPlaylists, int mergedVideos, int mergedUploads})> importMerge({
    required List<PlaylistSnapshot> playlists,
    required List<VideoSnapshot> videos,
    required List<Map<String, Object?>> uploadHistory,
  }) async {
    final existingPlaylists = {for (final pl in await getPlaylists()) pl.playlistId: pl};
    final existingVideos = {
      for (final v in await getAllVideos()) '${v.playlistId}|${v.videoId}': v,
    };

    final mergedVideosList = <VideoSnapshot>[];
    for (final inc in videos) {
      final key = '${inc.playlistId}|${inc.videoId}';
      final prev = existingVideos[key];
      final merged = prev == null ? inc : mergeVideoSnapshots(prev, inc);
      existingVideos[key] = merged;
      mergedVideosList.add(merged);
    }

    // Recompute playlist counts from the merged videos map.
    final countsByPlaylist = <String, ({int total, int down})>{};
    for (final v in existingVideos.values) {
      final cur = countsByPlaylist[v.playlistId] ?? (total: 0, down: 0);
      countsByPlaylist[v.playlistId] = (
        total: cur.total + 1,
        down: cur.down + (v.isDown ? 1 : 0),
      );
    }

    final mergedPlaylistsList = <PlaylistSnapshot>[];
    for (final inc in playlists) {
      final prev = existingPlaylists[inc.playlistId];
      final base = (prev != null &&
              prev.lastSyncedAt != null &&
              (inc.lastSyncedAt == null || prev.lastSyncedAt!.isAfter(inc.lastSyncedAt!)))
          ? prev
          : inc;
      final counts = countsByPlaylist[inc.playlistId] ?? (total: base.itemCount, down: base.downedCount);
      mergedPlaylistsList.add(base.copyWith(
        itemCount: counts.total,
        availableCount: counts.total - counts.down,
        downedCount: counts.down,
        isPinned: (prev?.isPinned ?? false) || inc.isPinned,
      ));
    }

    final db = await database;
    await db.transaction((txn) async {
      final pBatch = txn.batch();
      for (final pl in mergedPlaylistsList) {
        pBatch.insert('playlists', pl.toDbMap(), conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await pBatch.commit(noResult: true);

      for (var i = 0; i < mergedVideosList.length; i += 500) {
        final end = (i + 500 > mergedVideosList.length) ? mergedVideosList.length : i + 500;
        final vBatch = txn.batch();
        for (var j = i; j < end; j++) {
          vBatch.insert('videos', mergedVideosList[j].toDbMap(),
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await vBatch.commit(noResult: true);
      }

      // Preserve any existing device-local file_path by inserting only missing sha256 rows.
      for (var i = 0; i < uploadHistory.length; i += 500) {
        final end = (i + 500 > uploadHistory.length) ? uploadHistory.length : i + 500;
        final uBatch = txn.batch();
        for (var j = i; j < end; j++) {
          final r = uploadHistory[j];
          final sha = (r['sha256'] as String?) ?? '';
          if (sha.isEmpty) continue;
          uBatch.insert(
            'upload_history',
            {
              'sha256': sha,
              'file_name': (r['file_name'] as String?) ?? '',
              'file_path': '', // never import foreign device paths
              'size_bytes': (r['size_bytes'] as num?)?.toInt() ?? 0,
              'uploaded_at': (r['uploaded_at'] as String?) ?? DateTime.now().toUtc().toIso8601String(),
              'status': (r['status'] as String?) ?? 'succeeded',
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await uBatch.commit(noResult: true);
      }
    });

    return (
      mergedPlaylists: mergedPlaylistsList.length,
      mergedVideos: mergedVideosList.length,
      mergedUploads: uploadHistory.length,
    );
  }
}
