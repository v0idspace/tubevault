import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';

class RawPlaylistItem {
  const RawPlaylistItem({
    required this.videoId,
    required this.position,
    required this.title,
    required this.description,
    required this.privacyStatus,
    this.channelTitle = '',
    this.channelId = '',
    this.addedAt,
    this.thumbnailUrls = const [],
  });

  final String videoId;
  final int position;
  final String title;
  final String description;
  final String privacyStatus;
  final String channelTitle;
  final String channelId;
  final DateTime? addedAt;
  final List<String> thumbnailUrls;
}

class RawVideoDetails {
  const RawVideoDetails({
    required this.videoId,
    required this.title,
    required this.description,
    required this.channelTitle,
    required this.channelId,
    this.publishedAt,
    this.durationIso = '',
    this.viewCount = 0,
    this.likeCount = 0,
    this.tags = const [],
    this.categoryId = '',
    this.license = '',
    this.privacyStatus = 'public',
    this.uploadStatus = '',
    this.regionBlocked = const [],
    this.regionAllowed = const [],
    this.thumbnailUrls = const [],
  });

  final String videoId;
  final String title;
  final String description;
  final String channelTitle;
  final String channelId;
  final DateTime? publishedAt;
  final String durationIso;
  final int viewCount;
  final int likeCount;
  final List<String> tags;
  final String categoryId;
  final String license;
  final String privacyStatus;
  final String uploadStatus;
  final List<String> regionBlocked;
  final List<String> regionAllowed;
  final List<String> thumbnailUrls;
}

/// YouTube Data API v3 client using the user's OAuth token (free 10,000 units/day!).
class YouTubeApiClient {
  YouTubeApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _base = 'https://www.googleapis.com/youtube/v3';
  static const _requestTimeout = Duration(seconds: 30);

  Future<List<PlaylistSnapshot>> fetchMyPlaylists(String accessToken) async {
    final out = <PlaylistSnapshot>[];
    String? pageToken;

    do {
      final qp = <String, String>{
        'part': 'snippet,contentDetails',
        'mine': 'true',
        'maxResults': '50',
        'pageToken': ?pageToken,
      };
      final uri = Uri.parse('$_base/playlists').replace(queryParameters: qp);
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
          .timeout(_requestTimeout);
      if (resp.statusCode >= 300) {
        throw StateError('YouTube playlists.list failed (${resp.statusCode}): ${resp.body}');
      }
      final body = jsonDecode(resp.body) as Map<String, Object?>;
      final items = (body['items'] as List<Object?>?) ?? const [];
      for (final raw in items) {
        final m = raw as Map<String, Object?>;
        final id = (m['id'] as String?) ?? '';
        final snippet = (m['snippet'] as Map<String, Object?>?) ?? const {};
        final details = (m['contentDetails'] as Map<String, Object?>?) ?? const {};
        out.add(PlaylistSnapshot(
          playlistId: id,
          title: (snippet['title'] as String?) ?? id,
          description: (snippet['description'] as String?) ?? '',
          channelTitle: (snippet['channelTitle'] as String?) ?? '',
          itemCount: (details['itemCount'] as int?) ?? 0,
        ));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    return out;
  }

  /// Fetches metadata for a single playlist by ID (e.g. a public playlist or `LL` Liked Videos).
  Future<PlaylistSnapshot> fetchPlaylistById(String accessToken, String playlistId) async {
    final uri = Uri.parse('$_base/playlists').replace(queryParameters: {
      'part': 'snippet,contentDetails',
      'id': playlistId,
    });
    final resp = await _client
        .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
        .timeout(_requestTimeout);
    if (resp.statusCode >= 300) {
      throw StateError('YouTube playlists.list failed (${resp.statusCode}): ${resp.body}');
    }
    final body = jsonDecode(resp.body) as Map<String, Object?>;
    final items = (body['items'] as List<Object?>?) ?? const [];
    if (items.isEmpty) {
      throw StateError('Playlist "$playlistId" not found or inaccessible.');
    }
    final m = items.first as Map<String, Object?>;
    final snippet = (m['snippet'] as Map<String, Object?>?) ?? const {};
    final details = (m['contentDetails'] as Map<String, Object?>?) ?? const {};
    return PlaylistSnapshot(
      playlistId: (m['id'] as String?) ?? playlistId,
      title: (snippet['title'] as String?) ?? playlistId,
      description: (snippet['description'] as String?) ?? '',
      channelTitle: (snippet['channelTitle'] as String?) ?? '',
      itemCount: (details['itemCount'] as int?) ?? 0,
    );
  }

  Future<List<RawPlaylistItem>> fetchPlaylistItems(
    String accessToken,
    String playlistId,
  ) async {
    final out = <RawPlaylistItem>[];
    String? pageToken;

    do {
      final qp = <String, String>{
        'part': 'snippet,contentDetails,status',
        'playlistId': playlistId,
        'maxResults': '50',
        'pageToken': ?pageToken,
      };
      final uri = Uri.parse('$_base/playlistItems').replace(queryParameters: qp);
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
          .timeout(_requestTimeout);
      if (resp.statusCode >= 300) {
        throw StateError('YouTube playlistItems.list failed (${resp.statusCode}): ${resp.body}');
      }
      final body = jsonDecode(resp.body) as Map<String, Object?>;
      final items = (body['items'] as List<Object?>?) ?? const [];
      for (final raw in items) {
        final m = raw as Map<String, Object?>;
        final snippet = (m['snippet'] as Map<String, Object?>?) ?? const {};
        final contentDetails = (m['contentDetails'] as Map<String, Object?>?) ?? const {};
        final status = (m['status'] as Map<String, Object?>?) ?? const {};
        final resource = (snippet['resourceId'] as Map<String, Object?>?) ?? const {};
        final videoId = (contentDetails['videoId'] as String?) ??
            (resource['videoId'] as String?) ??
            '';
        if (videoId.isEmpty) continue;

        out.add(RawPlaylistItem(
          videoId: videoId,
          position: (snippet['position'] as int?) ?? out.length,
          title: (snippet['title'] as String?) ?? '',
          description: (snippet['description'] as String?) ?? '',
          privacyStatus: (status['privacyStatus'] as String?) ?? 'public',
          channelTitle: (snippet['videoOwnerChannelTitle'] as String?) ?? '',
          channelId: (snippet['videoOwnerChannelId'] as String?) ?? '',
          addedAt: DateTime.tryParse((snippet['publishedAt'] as String?) ?? '')?.toUtc(),
          thumbnailUrls: _extractThumbUrls(snippet['thumbnails']),
        ));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    return out;
  }

  /// Batches up to 50 video IDs per call (only 1 quota unit per 50 videos!).
  Future<Map<String, RawVideoDetails>> fetchVideoDetailsBatch(
    String accessToken,
    List<String> videoIds,
  ) async {
    final result = <String, RawVideoDetails>{};
    final unique = videoIds.toSet().toList();

    for (var i = 0; i < unique.length; i += 50) {
      final chunk = unique.sublist(i, (i + 50 > unique.length) ? unique.length : i + 50);
      final uri = Uri.parse('$_base/videos').replace(queryParameters: {
        'part': 'snippet,contentDetails,statistics,status',
        'id': chunk.join(','),
        'maxResults': '50',
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
          .timeout(_requestTimeout);
      if (resp.statusCode >= 300) {
        throw StateError('YouTube videos.list failed (${resp.statusCode}): ${resp.body}');
      }
      final body = jsonDecode(resp.body) as Map<String, Object?>;
      final items = (body['items'] as List<Object?>?) ?? const [];
      for (final raw in items) {
        final m = raw as Map<String, Object?>;
        final id = (m['id'] as String?) ?? '';
        if (id.isEmpty) continue;
        final snippet = (m['snippet'] as Map<String, Object?>?) ?? const {};
        final contentDetails = (m['contentDetails'] as Map<String, Object?>?) ?? const {};
        final stats = (m['statistics'] as Map<String, Object?>?) ?? const {};
        final status = (m['status'] as Map<String, Object?>?) ?? const {};
        final restriction =
            (contentDetails['regionRestriction'] as Map<String, Object?>?) ?? const {};
        final blocked = (restriction['blocked'] as List<Object?>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [];
        final allowed = (restriction['allowed'] as List<Object?>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [];
        final tags = (snippet['tags'] as List<Object?>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [];

        result[id] = RawVideoDetails(
          videoId: id,
          title: (snippet['title'] as String?) ?? '',
          description: (snippet['description'] as String?) ?? '',
          channelTitle: (snippet['channelTitle'] as String?) ?? '',
          channelId: (snippet['channelId'] as String?) ?? '',
          publishedAt: DateTime.tryParse((snippet['publishedAt'] as String?) ?? '')?.toUtc(),
          durationIso: (contentDetails['duration'] as String?) ?? '',
          viewCount: int.tryParse((stats['viewCount'] as String?) ?? '') ?? 0,
          likeCount: int.tryParse((stats['likeCount'] as String?) ?? '') ?? 0,
          tags: tags,
          categoryId: (snippet['categoryId'] as String?) ?? '',
          license: (status['license'] as String?) ?? '',
          privacyStatus: (status['privacyStatus'] as String?) ?? 'public',
          uploadStatus: (status['uploadStatus'] as String?) ?? '',
          regionBlocked: blocked,
          regionAllowed: allowed,
          thumbnailUrls: _extractThumbUrls(snippet['thumbnails']),
        );
      }
    }

    return result;
  }

  /// Extracts URLs ordered best-for-640x480 first: standard (640x480) -> high (480x360) -> medium.
  static List<String> _extractThumbUrls(Object? thumbsObj) {
    if (thumbsObj is! Map) return const [];
    final order = ['standard', 'high', 'medium', 'maxres', 'default'];
    final urls = <String>[];
    for (final key in order) {
      final entry = thumbsObj[key];
      if (entry is Map && entry['url'] is String) {
        urls.add(entry['url'] as String);
      }
    }
    return urls;
  }

  /// Extracts a playlist ID from either a raw ID or a full YouTube playlist URL.
  static String parsePlaylistId(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.queryParameters.containsKey('list')) {
      return uri.queryParameters['list']!.trim();
    }
    return trimmed;
  }
}
