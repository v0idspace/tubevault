import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tubevault/core/models/models.dart';
import 'package:tubevault/core/storage/archive_service.dart';
import 'package:tubevault/core/storage/local_db.dart';
import 'package:tubevault/core/storage/thumb_cache.dart';
import 'package:tubevault/core/utils/hash_utils.dart';
import 'package:tubevault/features/archiver/innertube_playlist_client.dart';
import 'package:tubevault/features/archiver/sync_engine.dart';
import 'package:tubevault/features/archiver/thumbnail_processor.dart';

void main() {
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('tubevault_archive_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('tombstone protection never overwrites archived metadata and detects removed videos', () {
    final t1 = DateTime.utc(2026, 1, 1);
    final t2 = DateTime.utc(2026, 6, 1);
    final existing = [
      VideoSnapshot(
        playlistId: 'PL1',
        videoId: 'v_del',
        videoUrl: 'https://www.youtube.com/watch?v=v_del',
        position: 0,
        title: 'Classic Song (Rare)',
        description: 'Full description saved before copyright takedown',
        channelTitle: 'Original Channel',
        publishedAt: DateTime.utc(2019, 4, 1),
        durationSeconds: 215,
        thumbnailSha256: 'abc123def456',
        firstSeenAt: t1,
        lastSeenAvailableAt: t1,
        lastCheckedAt: t1,
      ),
      VideoSnapshot(
        playlistId: 'PL1',
        videoId: 'v_rem',
        videoUrl: 'https://www.youtube.com/watch?v=v_rem',
        position: 1,
        title: 'Removed Track',
        description: 'Still recoverable',
        firstSeenAt: t1,
        lastSeenAvailableAt: t1,
        lastCheckedAt: t1,
      ),
    ];

    final res = SyncEngine.reconcileSnapshots(
      playlistId: 'PL1',
      existingVideos: existing,
      playlistItems: const [
        RawPlaylistItem(
          videoId: 'v_del',
          position: 0,
          title: 'Deleted video',
          description: '',
          privacyStatus: 'privacyStatusUnspecified',
          isUnplayable: true,
        ),
      ],
      detailsMap: const {},
      now: t2,
    );

    final del = res.videos.firstWhere((v) => v.videoId == 'v_del');
    expect(del.status, VideoStatus.deleted);
    expect(del.title, 'Classic Song (Rare)');
    expect(del.description, 'Full description saved before copyright takedown');
    expect(del.thumbnailSha256, 'abc123def456');
    expect(del.downedAt, t2);

    final rem = res.videos.firstWhere((v) => v.videoId == 'v_rem');
    expect(rem.status, VideoStatus.removedFromPlaylist);
    expect(rem.title, 'Removed Track');
    expect(res.newlyDowned, 2);
  });

  test('smart fast sync skips player endpoint for healthy already-archived videos', () async {
    final db = LocalDb(overridePath: p.join(tempDir.path, 'smart.db'));
    final thumbs = ThumbCache(overrideDirPath: p.join(tempDir.path, 'smart_thumbs'));
    final t1 = DateTime.utc(2026, 2, 1);

    await db.upsertPlaylist(PlaylistSnapshot(
      playlistId: 'PLs',
      title: 'Smart',
      itemCount: 1,
      availableCount: 1,
      lastSyncedAt: t1,
    ));
    await db.upsertVideos([
      VideoSnapshot(
        playlistId: 'PLs',
        videoId: 'v_healthy',
        videoUrl: 'https://www.youtube.com/watch?v=v_healthy',
        title: 'Healthy Track',
        description: 'Already archived',
        channelTitle: 'Chan',
        publishedAt: DateTime.utc(2021, 1, 1),
        durationSeconds: 180,
        thumbnailSha256: 'deadbeef0123',
        firstSeenAt: t1,
        lastSeenAvailableAt: t1,
        lastCheckedAt: t1,
      ),
    ]);

    var playerCalls = 0;
    final mock = MockClient((req) async {
      if (req.url.path.endsWith('/browse')) {
        return http.Response(
          jsonEncode({
            'contents': [
              {
                'playlistVideoRenderer': {
                  'videoId': 'v_healthy',
                  'title': {'simpleText': 'Healthy Track'},
                  'isPlayable': true,
                }
              },
              {
                'playlistVideoRenderer': {
                  'videoId': 'v_new',
                  'title': {'simpleText': 'Brand New'},
                  'isPlayable': true,
                }
              },
            ]
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/player')) {
        playerCalls++;
        final body = jsonDecode(req.body) as Map<String, Object?>;
        expect(body['videoId'], 'v_new');
        return http.Response(
          jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {
              'videoId': 'v_new',
              'title': 'Brand New',
              'shortDescription': 'New desc',
              'author': 'New Artist',
              'lengthSeconds': '200',
            },
            'microformat': {
              'playerMicroformatRenderer': {'publishDate': '2026-02-01'}
            },
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final engine = SyncEngine(
      innertube: InnertubePlaylistClient(client: mock, baseRetryDelay: const Duration(milliseconds: 5)),
      thumbnails: ThumbnailProcessor(client: mock),
      localDb: db,
      thumbCache: thumbs,
    );
    final summary = await engine.syncPlaylist(
      session: const GoogleBrowserSession(musicCookie: 'SID=1; __Secure-3PAPISID=abc'),
      playlist: const PlaylistSnapshot(playlistId: 'PLs', title: 'Smart'),
    );

    expect(playerCalls, 1); // Only v_new, skipped v_healthy!
    expect(summary.newVideos, 1);
    expect(summary.changed, isTrue);

    // Second identical sync: changed MUST be false because semanticHash ignores timestamps!
    final second = await engine.syncPlaylist(
      session: const GoogleBrowserSession(musicCookie: 'SID=1; __Secure-3PAPISID=abc'),
      playlist: const PlaylistSnapshot(playlistId: 'PLs', title: 'Smart'),
    );
    expect(playerCalls, 1);
    expect(second.changed, isFalse);
    expect(second.semanticHash, summary.semanticHash);

    await db.close();
  });

  test('streaming .tvault.zip round-trip strips file_path on export & preserves locally on merge',
      () async {
    final dbA = LocalDb(overridePath: p.join(tempDir.path, 'a.db'));
    final thumbsA = ThumbCache(overrideDirPath: p.join(tempDir.path, 'thumbs_a'));
    final fakeJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
    final thumbHash = HashUtils.sha256Hex(fakeJpeg);
    await thumbsA.write('v1', thumbHash, fakeJpeg);

    final t1 = DateTime.utc(2026, 3, 1);
    await dbA.upsertPlaylist(PlaylistSnapshot(
      playlistId: 'PLa',
      title: 'Archive Me',
      itemCount: 2,
      availableCount: 2,
      lastSyncedAt: t1,
    ));
    await dbA.upsertVideos([
      VideoSnapshot(
        playlistId: 'PLa',
        videoId: 'v1',
        videoUrl: 'https://www.youtube.com/watch?v=v1',
        title: 'Track With Thumb',
        description: 'Desc',
        channelTitle: 'Chan',
        publishedAt: t1,
        durationSeconds: 180,
        thumbnailSha256: thumbHash,
        thumbnailBytes: fakeJpeg.length,
        thumbnailWidth: 640,
        thumbnailHeight: 480,
        firstSeenAt: t1,
        lastSeenAvailableAt: t1,
        lastCheckedAt: t1,
      ),
      // Deliberately missing thumb file on disk to confirm missing-thumb tolerance.
      VideoSnapshot(
        playlistId: 'PLa',
        videoId: 'v2',
        videoUrl: 'https://www.youtube.com/watch?v=v2',
        title: 'Missing Thumb Tolerance',
        thumbnailSha256: 'nonexistenthash123',
        firstSeenAt: t1,
        lastSeenAvailableAt: t1,
        lastCheckedAt: t1,
      ),
    ]);
    await dbA.recordUpload(
      sha256: 'upload_sha_1',
      fileName: 'song.mp3',
      filePath: '/storage/emulated/0/Music/song.mp3',
      sizeBytes: 900000,
      status: 'succeeded',
    );

    final svcA = ArchiveService(localDb: dbA, thumbCache: thumbsA);
    final zipPath = p.join(tempDir.path, 'out.tvault.zip');
    final exported = await svcA.exportRollingArchive(explicitOutputPath: zipPath);
    expect(exported.manifest.playlistCount, 1);
    expect(exported.manifest.videoCount, 2);
    expect(exported.manifest.thumbCount, 1);
    expect(exported.manifest.missingThumbCount, 1);

    // Inspect raw zip to guarantee file_path never leaked into data.json.
    final rawInput = InputFileStream(zipPath);
    final decodedZip = ZipDecoder().decodeStream(rawInput, verify: true);
    final dataEntry = decodedZip.files.firstWhere((f) => f.name == 'data.json');
    final dataText = utf8.decode(dataEntry.content);
    await rawInput.close();
    expect(dataText.contains('/storage/emulated/0/Music/song.mp3'), isFalse);
    expect(dataText.contains('file_path'), isFalse);

    // Import into DB B which already has a DIFFERENT local file_path for upload_sha_1
    // plus a richer tombstone for v1!
    final dbB = LocalDb(overridePath: p.join(tempDir.path, 'b.db'));
    final thumbsB = ThumbCache(overrideDirPath: p.join(tempDir.path, 'thumbs_b'));
    await dbB.recordUpload(
      sha256: 'upload_sha_1',
      fileName: 'song.mp3',
      filePath: r'D:\LocalMusic\song.mp3',
      sizeBytes: 900000,
      status: 'succeeded',
    );
    final svcB = ArchiveService(localDb: dbB, thumbCache: thumbsB);
    final imported = await svcB.importAndMergeArchive(
      zipPath,
      overrideTempDirPath: tempDir.path,
    );
    expect(imported.playlists, 1);
    expect(imported.videos, 2);
    expect(imported.thumbsCopied, 1);
    expect(await thumbsB.read('v1', thumbHash), fakeJpeg);

    // Verify local file_path in DB B was strictly preserved!
    final rawDb = await dbB.database;
    final rows = await rawDb.query('upload_history', where: 'sha256 = ?', whereArgs: ['upload_sha_1']);
    expect(rows.single['file_path'], r'D:\LocalMusic\song.mp3');

    await dbA.close();
    await dbB.close();
  });

  test('dry-run pre-flight rejects zip-slip and corrupt archives without mutating SQLite',
      () async {
    final db = LocalDb(overridePath: p.join(tempDir.path, 'safe.db'));
    final thumbs = ThumbCache(overrideDirPath: p.join(tempDir.path, 'safe_thumbs'));
    final svc = ArchiveService(localDb: db, thumbCache: thumbs);

    // Build malicious zip with '../evil.jpg'
    final evilZipPath = p.join(tempDir.path, 'evil.tvault.zip');
    final arch = Archive()
      ..addFile(ArchiveFile.bytes(
        'manifest.json',
        utf8.encode(jsonEncode({
          'schemaVersion': 1,
          'appVersion': '2.0.0',
          'semanticHash': 'abc',
          'exportedAt': DateTime.now().toUtc().toIso8601String(),
          'playlistCount': 0,
          'videoCount': 0,
          'thumbCount': 0,
          'missingThumbCount': 0,
        })),
      ))
      ..addFile(ArchiveFile.bytes(
        'data.json',
        utf8.encode(jsonEncode({'playlists': [], 'videos': [], 'uploadHistory': []})),
      ))
      ..addFile(ArchiveFile.bytes('../evil.jpg', [1, 2, 3]));
    await File(evilZipPath).writeAsBytes(ZipEncoder().encode(arch));

    await expectLater(
      () => svc.importAndMergeArchive(evilZipPath, overrideTempDirPath: tempDir.path),
      throwsA(isA<FormatException>()),
    );
    expect(await db.getPlaylists(), isEmpty);

    // Missing manifest.json
    final badZipPath = p.join(tempDir.path, 'nomanifest.tvault.zip');
    final badArch = Archive()..addFile(ArchiveFile.bytes('data.json', utf8.encode('{}')));
    await File(badZipPath).writeAsBytes(ZipEncoder().encode(badArch));
    await expectLater(
      () => svc.importAndMergeArchive(badZipPath, overrideTempDirPath: tempDir.path),
      throwsA(isA<FormatException>()),
    );

    await db.close();
  });

  test('semanticHash ignores volatile timestamps and merge keeps newer rich metadata', () {
    final t1 = DateTime.utc(2026, 1, 1);
    final t2 = DateTime.utc(2026, 5, 1);
    final pl1 = PlaylistSnapshot(playlistId: 'PL1', title: 'List', lastSyncedAt: t1);
    final pl2 = PlaylistSnapshot(playlistId: 'PL1', title: 'List', lastSyncedAt: t2);
    final v1 = VideoSnapshot(
      playlistId: 'PL1',
      videoId: 'v1',
      videoUrl: 'https://www.youtube.com/watch?v=v1',
      title: 'Title',
      description: 'Newer detailed description',
      firstSeenAt: t1,
      lastCheckedAt: t2,
    );
    final v1DifferentCheck = v1.copyWith(lastCheckedAt: DateTime.utc(2026, 9, 9));
    final vOlder = v1.copyWith(
      description: 'Older short desc',
      lastCheckedAt: t1,
    );

    expect(
      LocalDb.computeSemanticHashFromData(playlists: [pl1], videos: [v1], uploadHistory: []),
      LocalDb.computeSemanticHashFromData(
        playlists: [pl2],
        videos: [v1DifferentCheck],
        uploadHistory: [],
      ),
    );

    // Merging older rich incoming snapshot into newer rich local snapshot keeps newer metadata.
    final merged = LocalDb.mergeVideoSnapshots(v1, vOlder);
    expect(merged.description, 'Newer detailed description');
  });
}
