import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';

/// Pure-REST Cloud Firestore client + Firebase Management auto-provisioning.
///
/// Stores 640×480 thumbnail images directly as `bytesValue` inside a separate
/// `playlists/{playlistId}/thumbnails/{videoId}` subcollection so the entire
/// app stays 100% on Firebase's free Spark plan (no Blaze/Cloud Storage needed!).
class FirestoreRestClient {
  FirestoreRestClient({
    http.Client? client,
  }) : _client = client ?? http.Client();

  final http.Client _client;

  static const int maxBytesValueSafeLimit = 950000; // safely below 1 MiB doc limit
  static const Duration _requestTimeout = Duration(seconds: 30);

  String _docsBase(String projectId) =>
      'https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents';

  // ---------------------------------------------------------------------------
  // Firebase Project Discovery & Auto-Provisioning (User's Own Account)
  // ---------------------------------------------------------------------------

  Future<List<FirebaseProjectInfo>> listFirebaseProjects(String accessToken) async {
    final out = <FirebaseProjectInfo>[];

    // 1. Existing Firebase projects
    final fbResp = await _client
        .get(
          Uri.parse('https://firebase.googleapis.com/v1beta1/projects?pageSize=50'),
          headers: _authHeaders(accessToken),
        )
        .timeout(_requestTimeout);
    if (fbResp.statusCode == 200) {
      final body = jsonDecode(fbResp.body) as Map<String, Object?>;
      final list = (body['results'] as List<Object?>?) ?? const [];
      for (final raw in list) {
        final m = raw as Map<String, Object?>;
        final id = (m['projectId'] as String?) ?? '';
        if (id.isNotEmpty) {
          out.add(FirebaseProjectInfo(
            projectId: id,
            displayName: (m['displayName'] as String?) ?? id,
            isFirebaseEnabled: true,
          ));
        }
      }
    }

    // 2. GCP projects eligible to enable Firebase
    final availResp = await _client
        .get(
          Uri.parse('https://firebase.googleapis.com/v1beta1/availableProjects?pageSize=50'),
          headers: _authHeaders(accessToken),
        )
        .timeout(_requestTimeout);
    if (availResp.statusCode == 200) {
      final body = jsonDecode(availResp.body) as Map<String, Object?>;
      final list = (body['projectInfo'] as List<Object?>?) ?? const [];
      for (final raw in list) {
        final m = raw as Map<String, Object?>;
        final projectRef = (m['project'] as String?) ?? '';
        final id = projectRef.replaceFirst('projects/', '');
        if (id.isNotEmpty && out.every((e) => e.projectId != id)) {
          out.add(FirebaseProjectInfo(
            projectId: id,
            displayName: (m['displayName'] as String?) ?? id,
            isFirebaseEnabled: false,
          ));
        }
      }
    }

    return out;
  }

  /// Creates a new GCP project named `tubevault-<suffix>`, adds Firebase, and
  /// creates the `(default)` Native-mode Cloud Firestore database on the Spark tier.
  Future<String> createTubeVaultProject({
    required String accessToken,
    String displayName = 'TubeVault Archive',
    String locationId = 'us-central1',
    void Function(String status)? onStatus,
  }) async {
    final suffix = (DateTime.now().millisecondsSinceEpoch % 10000000)
        .toString()
        .padLeft(7, '0');
    final projectId = 'tubevault-$suffix';

    onStatus?.call('Creating Google Cloud project "$projectId"...');
    final createResp = await _client
        .post(
          Uri.parse('https://cloudresourcemanager.googleapis.com/v1/projects'),
          headers: _authHeaders(accessToken, json: true),
          body: jsonEncode({
            'projectId': projectId,
            'name': displayName,
          }),
        )
        .timeout(_requestTimeout);
    if (createResp.statusCode >= 300) {
      throw StateError(
        'Project creation failed (${createResp.statusCode}). '
        'You may need to accept Google Cloud terms once in Console, or select an existing project. '
        'Details: ${createResp.body}',
      );
    }

    final op = jsonDecode(createResp.body) as Map<String, Object?>;
    final opName = op['name'] as String?;
    if (opName != null) {
      await _pollOperation(
        'https://cloudresourcemanager.googleapis.com/v1/$opName',
        accessToken,
      );
    }

    await enableFirebaseAndFirestore(
      accessToken: accessToken,
      projectId: projectId,
      locationId: locationId,
      enableFirebaseFirst: true,
      onStatus: onStatus,
    );
    return projectId;
  }

  /// Ensures Firebase and the `(default)` Native-mode Firestore database exist.
  Future<void> enableFirebaseAndFirestore({
    required String accessToken,
    required String projectId,
    String locationId = 'us-central1',
    bool enableFirebaseFirst = true,
    void Function(String status)? onStatus,
  }) async {
    if (enableFirebaseFirst) {
      onStatus?.call('Enabling Firebase on "$projectId"...');
      final addFb = await _client
          .post(
            Uri.parse('https://firebase.googleapis.com/v1beta1/projects/$projectId:addFirebase'),
            headers: _authHeaders(accessToken, json: true),
            body: '{}',
          )
          .timeout(_requestTimeout);
      if (addFb.statusCode >= 300 && addFb.statusCode != 409) {
        final msg = addFb.body;
        if (!msg.contains('ALREADY_EXISTS')) {
          throw StateError('addFirebase failed (${addFb.statusCode}): $msg');
        }
      } else if (addFb.statusCode < 300) {
        final op = jsonDecode(addFb.body) as Map<String, Object?>;
        final opName = op['name'] as String?;
        if (opName != null && op['done'] != true) {
          await _pollOperation(
            'https://firebase.googleapis.com/v1beta1/$opName',
            accessToken,
          );
        }
      }
    }

    onStatus?.call('Checking Firestore database...');
    final dbCheck = await _client
        .get(
          Uri.parse('https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)'),
          headers: _authHeaders(accessToken),
        )
        .timeout(_requestTimeout);
    if (dbCheck.statusCode == 200) return;

    onStatus?.call('Enabling Firestore API on "$projectId"...');
    final enableResp = await _client
        .post(
          Uri.parse(
            'https://serviceusage.googleapis.com/v1/projects/$projectId/services/firestore.googleapis.com:enable',
          ),
          headers: _authHeaders(accessToken, json: true),
          body: '{}',
        )
        .timeout(_requestTimeout);
    if (enableResp.statusCode < 300) {
      final enableOp = jsonDecode(enableResp.body) as Map<String, Object?>;
      final opName = enableOp['name'] as String?;
      if (opName != null && enableOp['done'] != true) {
        await _pollOperation(
          'https://serviceusage.googleapis.com/v1/$opName',
          accessToken,
        );
      }
    }

    // Also make sure service is truly propagated before calling createDatabase
    // (brand-new GCP projects commonly return transient 403/404 for 5-20s).
    const maxAttempts = 6;
    String lastBody = '';
    int lastStatus = 0;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      onStatus?.call(
        attempt == 1
            ? 'Creating free-tier Firestore database ($locationId)...'
            : 'Waiting for Firestore API propagation ($attempt/$maxAttempts)...',
      );
      final createDb = await _client
          .post(
            Uri.parse(
              'https://firestore.googleapis.com/v1/projects/$projectId/databases?databaseId=(default)',
            ),
            headers: _authHeaders(accessToken, json: true),
            body: jsonEncode({
              'type': 'FIRESTORE_NATIVE',
              'locationId': locationId,
            }),
          )
          .timeout(_requestTimeout);
      lastStatus = createDb.statusCode;
      lastBody = createDb.body;
      if (createDb.statusCode < 300 ||
          createDb.body.contains('ALREADY_EXISTS') ||
          createDb.statusCode == 409) {
        // Wait for the database creation LRO if returned.
        if (createDb.statusCode < 300) {
          try {
            final op = jsonDecode(createDb.body) as Map<String, Object?>;
            final opName = op['name'] as String?;
            if (opName != null && op['done'] != true) {
              await _pollOperation(
                'https://firestore.googleapis.com/v1/$opName',
                accessToken,
              );
            }
          } catch (_) {}
        }
        return;
      }

      // Check if database already exists (sometimes reported as 404/403 during race)
      final recheck = await _client
          .get(
            Uri.parse('https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)'),
            headers: _authHeaders(accessToken),
          )
          .timeout(_requestTimeout);
      if (recheck.statusCode == 200) return;

      final retryable = createDb.statusCode == 404 ||
          createDb.statusCode == 403 ||
          createDb.statusCode == 503;
      if (!retryable || attempt == maxAttempts) break;
      await Future<void>.delayed(Duration(seconds: 4 * attempt));
    }
    throw StateError(
      'Firestore database creation failed ($lastStatus): $lastBody\n'
      'Tip: Tap "Find My Projects" and pick an existing project with Firebase active '
      '(or create Firestore once in Firebase Console, then tap "Find My Projects").',
    );
  }

  Future<void> _pollOperation(String url, String accessToken) async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final resp = await _client
          .get(Uri.parse(url), headers: _authHeaders(accessToken))
          .timeout(_requestTimeout);
      if (resp.statusCode != 200) continue;
      final json = jsonDecode(resp.body) as Map<String, Object?>;
      if (json['done'] == true) {
        if (json.containsKey('error')) {
          throw StateError('Cloud operation failed: ${json['error']}');
        }
        return;
      }
    }
    throw StateError('Timed out waiting for Firebase/Cloud project setup.');
  }

  // ---------------------------------------------------------------------------
  // Document Reads & Writes
  // ---------------------------------------------------------------------------

  Future<void> upsertPlaylist({
    required String projectId,
    required String accessToken,
    required PlaylistSnapshot playlist,
  }) async {
    final url = '${_docsBase(projectId)}/playlists/${Uri.encodeComponent(playlist.playlistId)}';
    final resp = await _client
        .patch(
          Uri.parse(url),
          headers: _authHeaders(accessToken, json: true),
          body: jsonEncode({'fields': encodePlaylistFields(playlist)}),
        )
        .timeout(_requestTimeout);
    if (resp.statusCode >= 300) {
      throw StateError('Firestore playlist write failed (${resp.statusCode}): ${resp.body}');
    }
  }

  Future<void> upsertVideo({
    required String projectId,
    required String accessToken,
    required VideoSnapshot video,
  }) async {
    final url =
        '${_docsBase(projectId)}/playlists/${Uri.encodeComponent(video.playlistId)}'
        '/videos/${Uri.encodeComponent(video.videoId)}';
    final resp = await _client
        .patch(
          Uri.parse(url),
          headers: _authHeaders(accessToken, json: true),
          body: jsonEncode({'fields': encodeVideoFields(video)}),
        )
        .timeout(_requestTimeout);
    if (resp.statusCode >= 300) {
      throw StateError('Firestore video write failed (${resp.statusCode}): ${resp.body}');
    }
  }

  Future<void> upsertThumbnail({
    required String projectId,
    required String accessToken,
    required String playlistId,
    required String videoId,
    required ThumbnailAsset asset,
  }) async {
    if (asset.bytes.length > maxBytesValueSafeLimit) {
      throw StateError(
        'Thumbnail (${asset.bytes.length} bytes) exceeds Firestore safe document size limit.',
      );
    }
    final url =
        '${_docsBase(projectId)}/playlists/${Uri.encodeComponent(playlistId)}'
        '/thumbnails/${Uri.encodeComponent(videoId)}';
    final resp = await _client
        .patch(
          Uri.parse(url),
          headers: _authHeaders(accessToken, json: true),
          body: jsonEncode({'fields': encodeThumbnailFields(asset)}),
        )
        .timeout(_requestTimeout);
    if (resp.statusCode >= 300) {
      throw StateError('Firestore thumbnail write failed (${resp.statusCode}): ${resp.body}');
    }
  }

  Future<Uint8List?> fetchThumbnailBytes({
    required String projectId,
    required String accessToken,
    required String playlistId,
    required String videoId,
  }) async {
    final url =
        '${_docsBase(projectId)}/playlists/${Uri.encodeComponent(playlistId)}'
        '/thumbnails/${Uri.encodeComponent(videoId)}';
    final resp = await _client
        .get(Uri.parse(url), headers: _authHeaders(accessToken))
        .timeout(_requestTimeout);
    if (resp.statusCode == 404) return null;
    if (resp.statusCode >= 300) {
      throw StateError('Firestore thumbnail read failed (${resp.statusCode}).');
    }
    final body = jsonDecode(resp.body) as Map<String, Object?>;
    final fields = (body['fields'] as Map<String, Object?>?) ?? const {};
    final dataField = fields['data'] as Map<String, Object?>?;
    final b64 = dataField?['bytesValue'] as String?;
    if (b64 == null || b64.isEmpty) return null;
    return base64Decode(b64);
  }

  Future<List<PlaylistSnapshot>> fetchPlaylists({
    required String projectId,
    required String accessToken,
  }) async {
    final out = <PlaylistSnapshot>[];
    String? pageToken;
    do {
      final qp = <String, String>{'pageSize': '100'};
      if (pageToken != null) qp['pageToken'] = pageToken;
      final uri = Uri.parse('${_docsBase(projectId)}/playlists').replace(queryParameters: qp);
      final resp = await _client
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_requestTimeout);
      if (resp.statusCode == 404) return out;
      if (resp.statusCode >= 300) {
        throw StateError('Firestore list playlists failed (${resp.statusCode}): ${resp.body}');
      }
      final body = jsonDecode(resp.body) as Map<String, Object?>;
      final docs = (body['documents'] as List<Object?>?) ?? const [];
      for (final raw in docs) {
        final doc = raw as Map<String, Object?>;
        final name = (doc['name'] as String?) ?? '';
        final id = name.split('/').last;
        final fields = (doc['fields'] as Map<String, Object?>?) ?? const {};
        out.add(decodePlaylist(id, fields));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);
    return out;
  }

  Future<List<VideoSnapshot>> fetchVideos({
    required String projectId,
    required String accessToken,
    required String playlistId,
  }) async {
    final out = <VideoSnapshot>[];
    String? pageToken;
    do {
      final qp = <String, String>{'pageSize': '300'};
      if (pageToken != null) qp['pageToken'] = pageToken;
      final uri = Uri.parse(
        '${_docsBase(projectId)}/playlists/${Uri.encodeComponent(playlistId)}/videos',
      ).replace(queryParameters: qp);
      final resp = await _client
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_requestTimeout);
      if (resp.statusCode == 404) return out;
      if (resp.statusCode >= 300) {
        throw StateError('Firestore list videos failed (${resp.statusCode}): ${resp.body}');
      }
      final body = jsonDecode(resp.body) as Map<String, Object?>;
      final docs = (body['documents'] as List<Object?>?) ?? const [];
      for (final raw in docs) {
        final doc = raw as Map<String, Object?>;
        final name = (doc['name'] as String?) ?? '';
        final id = name.split('/').last;
        final fields = (doc['fields'] as Map<String, Object?>?) ?? const {};
        out.add(decodeVideo(playlistId, id, fields));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);
    return out;
  }

  // ---------------------------------------------------------------------------
  // Pure Static Encoders / Decoders (easily unit-tested!)
  // ---------------------------------------------------------------------------

  static Map<String, Object?> encodePlaylistFields(PlaylistSnapshot p) => {
        'title': _str(p.title),
        'description': _str(p.description),
        'channelTitle': _str(p.channelTitle),
        'itemCount': _int(p.itemCount),
        'availableCount': _int(p.availableCount),
        'downedCount': _int(p.downedCount),
        if (p.lastSyncedAt != null) 'lastSyncedAt': _ts(p.lastSyncedAt!),
        'isPinned': {'booleanValue': p.isPinned},
      };

  static Map<String, Object?> encodeVideoFields(VideoSnapshot v) => {
        'videoId': _str(v.videoId),
        'videoUrl': _str(v.videoUrl),
        'position': _int(v.position),
        'title': _str(v.title),
        'description': _str(v.description),
        'channelTitle': _str(v.channelTitle),
        'channelId': _str(v.channelId),
        if (v.publishedAt != null) 'publishedAt': _ts(v.publishedAt!),
        if (v.addedToPlaylistAt != null) 'addedToPlaylistAt': _ts(v.addedToPlaylistAt!),
        'durationIso': _str(v.durationIso),
        'durationSeconds': _int(v.durationSeconds),
        'viewCount': _int(v.viewCount),
        'likeCount': _int(v.likeCount),
        'tags': _strList(v.tags),
        'categoryId': _str(v.categoryId),
        'license': _str(v.license),
        'regionBlocked': _strList(v.regionBlocked),
        'status': _str(v.status.wireValue),
        'statusReason': _str(v.statusReason),
        'firstSeenAt': _ts(v.firstSeenAt),
        if (v.lastSeenAvailableAt != null) 'lastSeenAvailableAt': _ts(v.lastSeenAvailableAt!),
        'lastCheckedAt': _ts(v.lastCheckedAt),
        if (v.downedAt != null) 'downedAt': _ts(v.downedAt!),
        'thumbnailWidth': _int(v.thumbnailWidth),
        'thumbnailHeight': _int(v.thumbnailHeight),
        'thumbnailBytes': _int(v.thumbnailBytes),
        'thumbnailMime': _str(v.thumbnailMime),
        'thumbnailSha256': _str(v.thumbnailSha256),
      };

  static Map<String, Object?> encodeThumbnailFields(ThumbnailAsset a) => {
        'contentType': _str(a.contentType),
        'width': _int(a.width),
        'height': _int(a.height),
        'sha256': _str(a.sha256),
        'byteLength': _int(a.bytes.length),
        'data': {'bytesValue': base64Encode(a.bytes)},
      };

  static PlaylistSnapshot decodePlaylist(String id, Map<String, Object?> f) => PlaylistSnapshot(
        playlistId: id,
        title: _readStr(f, 'title'),
        description: _readStr(f, 'description'),
        channelTitle: _readStr(f, 'channelTitle'),
        itemCount: _readInt(f, 'itemCount'),
        availableCount: _readInt(f, 'availableCount'),
        downedCount: _readInt(f, 'downedCount'),
        lastSyncedAt: _readTs(f, 'lastSyncedAt'),
        isPinned: _readBool(f, 'isPinned'),
      );

  static VideoSnapshot decodeVideo(
    String playlistId,
    String videoId,
    Map<String, Object?> f,
  ) =>
      VideoSnapshot(
        playlistId: playlistId,
        videoId: videoId,
        videoUrl: _readStr(f, 'videoUrl').isNotEmpty
            ? _readStr(f, 'videoUrl')
            : 'https://www.youtube.com/watch?v=$videoId',
        position: _readInt(f, 'position'),
        title: _readStr(f, 'title'),
        description: _readStr(f, 'description'),
        channelTitle: _readStr(f, 'channelTitle'),
        channelId: _readStr(f, 'channelId'),
        publishedAt: _readTs(f, 'publishedAt'),
        addedToPlaylistAt: _readTs(f, 'addedToPlaylistAt'),
        durationIso: _readStr(f, 'durationIso'),
        durationSeconds: _readInt(f, 'durationSeconds'),
        viewCount: _readInt(f, 'viewCount'),
        likeCount: _readInt(f, 'likeCount'),
        tags: _readStrList(f, 'tags'),
        categoryId: _readStr(f, 'categoryId'),
        license: _readStr(f, 'license'),
        regionBlocked: _readStrList(f, 'regionBlocked'),
        status: VideoStatus.fromWire(_readStr(f, 'status')),
        statusReason: _readStr(f, 'statusReason'),
        firstSeenAt: _readTs(f, 'firstSeenAt') ?? DateTime.now().toUtc(),
        lastSeenAvailableAt: _readTs(f, 'lastSeenAvailableAt'),
        lastCheckedAt: _readTs(f, 'lastCheckedAt') ?? DateTime.now().toUtc(),
        downedAt: _readTs(f, 'downedAt'),
        thumbnailWidth: _readInt(f, 'thumbnailWidth'),
        thumbnailHeight: _readInt(f, 'thumbnailHeight'),
        thumbnailBytes: _readInt(f, 'thumbnailBytes'),
        thumbnailMime: _readStr(f, 'thumbnailMime').isNotEmpty
            ? _readStr(f, 'thumbnailMime')
            : 'image/jpeg',
        thumbnailSha256: _readStr(f, 'thumbnailSha256'),
      );

  static Map<String, String> _authHeaders(String token, {bool json = false}) => {
        'Authorization': 'Bearer $token',
        if (json) 'Content-Type': 'application/json',
      };

  static Map<String, Object?> _str(String v) => {'stringValue': v};
  static Map<String, Object?> _int(int v) => {'integerValue': v.toString()};
  static Map<String, Object?> _ts(DateTime v) =>
      {'timestampValue': v.toUtc().toIso8601String()};
  static Map<String, Object?> _strList(List<String> list) => {
        'arrayValue': {
          'values': list.map((e) => {'stringValue': e}).toList(),
        }
      };

  static String _readStr(Map<String, Object?> f, String k) =>
      ((f[k] as Map<String, Object?>?)?['stringValue'] as String?) ?? '';

  static int _readInt(Map<String, Object?> f, String k) {
    final raw = (f[k] as Map<String, Object?>?)?['integerValue'];
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw) ?? 0;
    return 0;
  }

  static bool _readBool(Map<String, Object?> f, String k) =>
      ((f[k] as Map<String, Object?>?)?['booleanValue'] as bool?) ?? false;

  static DateTime? _readTs(Map<String, Object?> f, String k) {
    final raw = (f[k] as Map<String, Object?>?)?['timestampValue'] as String?;
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  static List<String> _readStrList(Map<String, Object?> f, String k) {
    final arr = (f[k] as Map<String, Object?>?)?['arrayValue'] as Map<String, Object?>?;
    final values = (arr?['values'] as List<Object?>?) ?? const [];
    return values
        .map((e) => ((e as Map<String, Object?>)['stringValue'] as String?) ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }
}
