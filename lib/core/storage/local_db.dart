import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/models.dart';

/// Offline SQLite cache for playlists, video snapshots, and uploaded file dedup hashes.
class LocalDb {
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
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final dbPath = p.join(dir.path, 'tubevault.db');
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
    );
    _db = db;
    return db;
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
    final batch = db.batch();
    for (final v in videos) {
      batch.insert(
        'videos',
        v.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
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

  /// Fast O(1) pre-scan lookup keys (`fileName|sizeBytes`) for songs previously
  /// uploaded on this device so they are immediately flagged & deselected before upload!
  Future<Set<String>> getUploadedFileKeys() async {
    final db = await database;
    final rows = await db.query('upload_history', columns: ['file_name', 'size_bytes']);
    return {
      for (final r in rows)
        '${((r['file_name'] as String?) ?? '').toLowerCase()}|${r['size_bytes'] ?? 0}',
    };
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
}
