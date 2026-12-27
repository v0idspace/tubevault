import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Reads and manages uploaded songs in `music.youtube.com` using the internal
/// `youtubei/v1/browse` (`FEmusic_library_privately_owned_tracks`) and
/// `music/delete_privately_owned_entity` endpoints from `sigma67/ytmusicapi`.
class YtmLibraryClient {
  YtmLibraryClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _baseApi = 'https://music.youtube.com/youtubei/v1/';
  static const _apiKey = 'AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30';

  Future<List<CloudUploadedTrack>> fetchUploadedSongs(
    YtmBrowserAuth auth, {
    int? limit,
    void Function(int fetchedSoFar)? onProgress,
  }) async {
    final tracks = <CloudUploadedTrack>[];
    String? continuation;
    var first = true;
    final seenTokens = <String>{};

    while ((limit == null || tracks.length < limit) && (first || continuation != null)) {
      first = false;
      if (continuation != null && !seenTokens.add(continuation)) break;
      final params = continuation != null
          ? '&ctoken=${Uri.encodeQueryComponent(continuation)}&continuation=${Uri.encodeQueryComponent(continuation)}'
          : '';
      final url = '${_baseApi}browse?alt=json&key=$_apiKey$params';
      final resp = await _client.post(
        Uri.parse(url),
        headers: _headers(auth),
        body: jsonEncode({
          'browseId': 'FEmusic_library_privately_owned_tracks',
          'context': _context(),
        }),
      );

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw StateError('YouTube Music browser session is invalid or expired (${resp.statusCode}).');
      }
      if (resp.statusCode >= 300) {
        throw StateError('Failed to fetch uploaded library (${resp.statusCode}).');
      }

      final json = jsonDecode(resp.body) as Map<String, Object?>;
      final parsed = _parseShelf(json);
      tracks.addAll(parsed.tracks);
      onProgress?.call(tracks.length);
      continuation = parsed.continuation;
    }

    return limit == null ? tracks : tracks.take(limit).toList();
  }

  /// Normalizes a song title/artist/filename for cross-device duplicate matching
  /// against YouTube Music's cloud uploaded library.
  static String normalizeKey(String value) {
    final stripped = value
        .toLowerCase()
        .replaceAll(RegExp(r'\.(mp3|m4a|flac|ogg|wma|wav|aiff|aif|aac|opus|amr)$'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    return stripped;
  }

  /// Builds matching keys from a [CloudUploadedTrack] (title+artist AND title-only fallback).
  static ({Set<String> titleArtist, Set<String> titles}) buildMatchIndex(
    List<CloudUploadedTrack> cloudTracks,
  ) {
    final titleArtist = <String>{};
    final titles = <String>{};
    for (final t in cloudTracks) {
      final nt = normalizeKey(t.title);
      final na = normalizeKey(t.artist);
      if (nt.isNotEmpty) {
        titles.add(nt);
        if (na.isNotEmpty) {
          titleArtist.add('$nt|$na');
        }
      }
    }
    return (titleArtist: titleArtist, titles: titles);
  }

  /// Returns `true` when [item] matches a track already present in the cloud index.
  static bool matchesCloudIndex(
    UploadItem item,
    ({Set<String> titleArtist, Set<String> titles}) index,
  ) {
    final candidateTitles = <String>{
      if (item.title.isNotEmpty) normalizeKey(item.title),
      normalizeKey(item.fileName),
    }..remove('');
    final na = normalizeKey(item.artist);

    for (final nt in candidateTitles) {
      if (na.isNotEmpty && index.titleArtist.contains('$nt|$na')) return true;
      if (na.isEmpty && index.titles.contains(nt)) return true;
    }
    return false;
  }

  Future<void> deleteUploadedTrack(YtmBrowserAuth auth, String entityId) async {
    final cleanId = entityId.replaceFirst('FEmusic_library_privately_owned_release_detail', '');
    final url = '${_baseApi}music/delete_privately_owned_entity?alt=json&key=$_apiKey';
    final resp = await _client.post(
      Uri.parse(url),
      headers: _headers(auth),
      body: jsonEncode({
        'entityId': cleanId,
        'context': _context(),
      }),
    );
    if (resp.statusCode >= 300) {
      throw StateError('Failed to delete uploaded song (${resp.statusCode}): ${resp.body}');
    }
    final json = jsonDecode(resp.body) as Map<String, Object?>;
    if (json.containsKey('error')) {
      throw StateError('YouTube Music error: ${json['error']}');
    }
  }

  Map<String, String> _headers(YtmBrowserAuth auth) {
    final sapisid = HashUtils.extractSapisidFromCookie(auth.cookie);
    return {
      'authorization': HashUtils.buildSapisidHash(sapisid: sapisid, origin: auth.origin),
      'cookie': auth.cookie,
      'origin': auth.origin,
      'content-type': 'application/json',
      'user-agent': auth.userAgent,
      'x-goog-authuser': auth.authUser,
      if (auth.visitorId.isNotEmpty) 'x-goog-visitor-id': auth.visitorId,
    };
  }

  Map<String, Object?> _context() {
    final now = DateTime.now().toUtc();
    final date =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': '1.$date.01.00',
      },
      'user': {},
    };
  }

  ({List<CloudUploadedTrack> tracks, String? continuation}) _parseShelf(
    Map<String, Object?> root,
  ) {
    final tracks = <CloudUploadedTrack>[];
    String? nextToken;

    Map<String, Object?>? shelf;
    // Initial browse response
    final tabs = _asList(_nav(root, [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
    ]));
    if (tabs.isNotEmpty) {
      final sections = _asList(_nav(tabs.first, [
        'tabRenderer',
        'content',
        'sectionListRenderer',
        'contents',
      ]));
      for (final s in sections) {
        final maybeShelf = _nav(s, ['musicShelfRenderer']);
        if (maybeShelf is Map<String, Object?>) {
          shelf = maybeShelf;
          break;
        }
        final itemSections = _asList(_nav(s, ['itemSectionRenderer', 'contents']));
        for (final inner in itemSections) {
          final innerShelf = _nav(inner, ['musicShelfRenderer']);
          if (innerShelf is Map<String, Object?>) {
            shelf = innerShelf;
            break;
          }
        }
      }
    }

    // Continuation response
    shelf ??= _nav(root, ['continuationContents', 'musicShelfContinuation'])
        as Map<String, Object?>?;

    if (shelf == null) return (tracks: tracks, continuation: null);

    final contents = _asList(shelf['contents']);
    for (final entry in contents) {
      final item = _nav(entry, ['musicResponsiveListItemRenderer']);
      if (item is! Map<String, Object?>) continue;
      final track = _parseUploadedItem(item);
      if (track != null) tracks.add(track);
    }

    final continuations = _asList(shelf['continuations']);
    if (continuations.isNotEmpty) {
      final token = _nav(continuations.first, ['nextContinuationData', 'continuation']);
      if (token is String && token.isNotEmpty) {
        nextToken = token;
      }
    }

    return (tracks: tracks, continuation: nextToken);
  }

  CloudUploadedTrack? _parseUploadedItem(Map<String, Object?> data) {
    final menuItems = _asList(_nav(data, ['menu', 'menuRenderer', 'items']));
    if (menuItems.isEmpty) return null;

    var entityId = '';
    var videoId = '';

    for (final mi in menuItems) {
      final del = _nav(mi, [
        'menuNavigationItemRenderer',
        'navigationEndpoint',
        'confirmDialogEndpoint',
        'content',
        'confirmDialogRenderer',
        'confirmButton',
        'buttonRenderer',
        'command',
        'musicDeletePrivatelyOwnedEntityCommand',
        'entityId',
      ]);
      if (del is String && del.isNotEmpty) {
        entityId = del;
      }
      final qVid = _nav(mi, [
        'menuServiceItemRenderer',
        'serviceEndpoint',
        'queueAddEndpoint',
        'queueTarget',
        'videoId',
      ]);
      if (qVid is String && qVid.isNotEmpty && videoId.isEmpty) {
        videoId = qVid;
      }
    }

    if (entityId.isEmpty && videoId.isEmpty) return null;

    final flexCols = _asList(data['flexColumns']);
    final title = _colText(flexCols, 0);
    final artist = _colText(flexCols, 1);
    final album = _colText(flexCols, 2);

    final fixedCols = _asList(data['fixedColumns']);
    final duration = _nav(
      fixedCols.isNotEmpty ? fixedCols.first : null,
      ['musicResponsiveListItemFixedColumnRenderer', 'text', 'runs', 0, 'text'],
    );

    final thumbs = _asList(_nav(data, [
      'thumbnail',
      'musicThumbnailRenderer',
      'thumbnail',
      'thumbnails',
    ]));
    final thumbUrl = thumbs.isNotEmpty
        ? ((thumbs.last as Map<String, Object?>)['url'] as String?) ?? ''
        : '';

    return CloudUploadedTrack(
      entityId: entityId,
      videoId: videoId,
      title: title.isNotEmpty ? title : 'Untitled',
      artist: artist,
      album: album,
      duration: duration is String ? duration : '',
      thumbnailUrl: thumbUrl,
    );
  }

  static String _colText(List<Object?> flexCols, int idx) {
    if (idx >= flexCols.length) return '';
    final runs = _asList(_nav(flexCols[idx], [
      'musicResponsiveListItemFlexColumnRenderer',
      'text',
      'runs',
    ]));
    return runs
        .map((r) => ((r as Map<String, Object?>)['text'] as String?) ?? '')
        .join('')
        .trim();
  }

  static Object? _nav(Object? node, List<Object> path) {
    var current = node;
    for (final key in path) {
      if (current == null) return null;
      if (key is String && current is Map) {
        current = current[key];
      } else if (key is int && current is List && key >= 0 && key < current.length) {
        current = current[key];
      } else {
        return null;
      }
    }
    return current;
  }

  static List<Object?> _asList(Object? value) =>
      value is List<Object?> ? value : const [];
}
