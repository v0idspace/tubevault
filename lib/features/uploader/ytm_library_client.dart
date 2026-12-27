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
    var isLegacyContinuation = false;
    var first = true;
    final seenTokens = <String>{};

    while ((limit == null || tracks.length < limit) && (first || continuation != null)) {
      if (!first && continuation != null && !seenTokens.add(continuation)) break;

      // Matches ytmusicapi get_continuations_2025():
      // - Page 1 sends `browseId` ONLY.
      // - Page 2+ (modern continuationItemRenderer) sends `continuation` ONLY (no browseId!).
      // - Legacy `nextContinuationData` uses ?ctoken=&continuation=&type=next query params.
      final Map<String, Object?> body;
      final String url;
      if (first) {
        url = '${_baseApi}browse?alt=json&key=$_apiKey';
        body = {
          'browseId': 'FEmusic_library_privately_owned_tracks',
          'context': _context(),
        };
      } else if (isLegacyContinuation) {
        final enc = Uri.encodeQueryComponent(continuation!);
        url = '${_baseApi}browse?alt=json&key=$_apiKey&ctoken=$enc&continuation=$enc&type=next';
        body = {
          'context': _context(),
        };
      } else {
        url = '${_baseApi}browse?alt=json&key=$_apiKey';
        body = {
          'continuation': continuation,
          'context': _context(),
        };
      }
      first = false;

      final resp = await _client.post(
        Uri.parse(url),
        headers: _headers(auth),
        body: jsonEncode(body),
      );

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw StateError('YouTube Music browser session is invalid or expired (${resp.statusCode}).');
      }
      if (resp.statusCode >= 300) {
        throw StateError('Failed to fetch uploaded library (${resp.statusCode}).');
      }

      final json = jsonDecode(resp.body) as Map<String, Object?>;
      final parsed = _parseShelf(json);
      if (parsed.tracks.isEmpty) break;
      tracks.addAll(parsed.tracks);
      onProgress?.call(tracks.length);
      continuation = parsed.continuation;
      isLegacyContinuation = parsed.isLegacy;
    }

    return limit == null ? tracks : tracks.take(limit).toList();
  }

  /// Normalizes a song title/artist/filename for cross-device duplicate matching
  /// against YouTube Music's cloud uploaded library.
  /// Unicode-aware (`\p{L}\p{N}`) so Japanese, Hindi, Korean, etc. stay intact!
  static String normalizeKey(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'\.(mp3|m4a|flac|ogg|wma|wav|aiff|aif|aac|opus|amr)$'), '')
        .replaceAll(RegExp(r'^\d{1,3}[\s._-]+'), '') // strip leading track numbers like "04. "
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
  }

  /// Splits YouTube Music's combined `"Artist • Album • 2020"` secondary column.
  static ({String artist, String album}) splitSecondaryColumn(String rawCol1, String rawCol2) {
    if (rawCol2.trim().isNotEmpty) {
      return (artist: rawCol1.trim(), album: rawCol2.trim());
    }
    final parts = rawCol1.split('•').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return (artist: '', album: '');
    if (parts.length == 1) return (artist: parts.first, album: '');
    return (artist: parts.first, album: parts.sublist(1).join(' • '));
  }

  /// Builds matching keys from a [CloudUploadedTrack].
  static ({Map<String, Set<String>> artistsByTitle, Set<String> titles}) buildMatchIndex(
    List<CloudUploadedTrack> cloudTracks,
  ) {
    final artistsByTitle = <String, Set<String>>{};
    final titles = <String>{};
    for (final t in cloudTracks) {
      final nt = normalizeKey(t.title);
      if (nt.isEmpty) continue;
      titles.add(nt);
      final parsed = splitSecondaryColumn(t.artist, t.album);
      final na = normalizeKey(parsed.artist);
      if (na.isNotEmpty) {
        artistsByTitle.putIfAbsent(nt, () => <String>{}).add(na);
      }
    }
    return (artistsByTitle: artistsByTitle, titles: titles);
  }

  /// Returns `true` when [item] matches a track already present in the cloud index.
  static bool matchesCloudIndex(
    UploadItem item,
    ({Map<String, Set<String>> artistsByTitle, Set<String> titles}) index,
  ) {
    final candidateTitles = <String>{
      if (item.title.isNotEmpty) normalizeKey(item.title),
      normalizeKey(item.fileName),
      // Handle untagged "Artist - Song Title.mp3" filenames cleanly
      if (item.fileName.contains(' - '))
        normalizeKey(item.fileName.split(' - ').sublist(1).join(' - ')),
      // Also try without stripping leading digits (e.g. "1984.mp3")
      item.title.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim(),
    }..remove('');
    final na = normalizeKey(item.artist);

    for (final nt in candidateTitles) {
      if (!index.titles.contains(nt)) continue;
      final cloudArtists = index.artistsByTitle[nt];
      if (cloudArtists == null || cloudArtists.isEmpty) return true;
      if (na.isEmpty) return true;
      for (final ca in cloudArtists) {
        if (ca == na || ca.contains(na) || na.contains(ca)) return true;
      }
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

  /// Exposed for unit testing against real YouTube Music multi-tab responses.
  static ({List<CloudUploadedTrack> tracks, String? continuation, bool isLegacy}) parseShelfResponse(
    Map<String, Object?> root,
  ) =>
      _parseShelfStatic(root);

  ({List<CloudUploadedTrack> tracks, String? continuation, bool isLegacy}) _parseShelf(
    Map<String, Object?> root,
  ) =>
      _parseShelfStatic(root);

  static String? _extractModernToken(Object? entry) {
    final direct = _nav(entry, [
      'continuationItemRenderer',
      'continuationEndpoint',
      'continuationCommand',
      'token',
    ]);
    if (direct is String && direct.isNotEmpty) return direct;

    // Nested commandExecutorCommand form (ytmusicapi continuations.py 2025+)
    final commands = _asList(_nav(entry, [
      'continuationItemRenderer',
      'continuationEndpoint',
      'commandExecutorCommand',
      'commands',
    ]));
    for (final cmd in commands) {
      final req = _nav(cmd, ['continuationCommand', 'request']);
      final tok = _nav(cmd, ['continuationCommand', 'token']);
      if (req == 'CONTINUATION_REQUEST_TYPE_BROWSE' && tok is String && tok.isNotEmpty) {
        return tok;
      }
    }
    return null;
  }

  static ({List<CloudUploadedTrack> tracks, String? continuation, bool isLegacy}) _parseShelfStatic(
    Map<String, Object?> root,
  ) {
    final tracks = <CloudUploadedTrack>[];
    String? nextToken;
    var isLegacy = false;

    Map<String, Object?>? shelf;
    // Initial browse response: YouTube Music puts uploaded songs in tabs[1] (non-premium)
    // or tabs[2] (premium w/ downloads) — NOT tabs[0]! Scan selected tab first, then all tabs.
    final tabs = _asList(_nav(root, [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
    ]));
    final orderedTabs = <Object?>[
      ...tabs.where((t) => _nav(t, ['tabRenderer', 'selected']) == true),
      ...tabs.where((t) => _nav(t, ['tabRenderer', 'selected']) != true),
    ];

    for (final tab in orderedTabs) {
      final sections = _asList(_nav(tab, [
        'tabRenderer',
        'content',
        'sectionListRenderer',
        'contents',
      ]));
      shelf = _findMusicShelf(sections);
      if (shelf != null) break;
    }

    // Modern 2025+ `onResponseReceivedActions` continuation format
    if (shelf == null) {
      final actions = _asList(root['onResponseReceivedActions']);
      for (final action in actions) {
        final items = _asList(_nav(action, ['appendContinuationItemsAction', 'continuationItems']));
        if (items.isNotEmpty) {
          for (final entry in items) {
            final item = _nav(entry, ['musicResponsiveListItemRenderer']);
            if (item is Map<String, Object?>) {
              final track = _parseUploadedItemStatic(item);
              if (track != null) tracks.add(track);
            }
            final tok = _extractModernToken(entry);
            if (tok != null) nextToken = tok;
          }
          return (tracks: tracks, continuation: nextToken, isLegacy: false);
        }
      }
    }

    // Legacy continuation response
    shelf ??= _nav(root, ['continuationContents', 'musicShelfContinuation'])
        as Map<String, Object?>?;
    if (shelf == null) {
      final contSections = _asList(_nav(root, [
        'continuationContents',
        'sectionListContinuation',
        'contents',
      ]));
      shelf = _findMusicShelf(contSections);
    }

    if (shelf == null) return (tracks: tracks, continuation: null, isLegacy: false);

    final contents = _asList(shelf['contents']);
    for (final entry in contents) {
      final item = _nav(entry, ['musicResponsiveListItemRenderer']);
      if (item is Map<String, Object?>) {
        final track = _parseUploadedItemStatic(item);
        if (track != null) tracks.add(track);
      }
      final modernToken = _extractModernToken(entry);
      if (modernToken != null) {
        nextToken = modernToken;
        isLegacy = false;
      }
    }

    if (nextToken == null) {
      final continuations = _asList(shelf['continuations']);
      if (continuations.isNotEmpty) {
        final token = _nav(continuations.first, ['nextContinuationData', 'continuation']);
        if (token is String && token.isNotEmpty) {
          nextToken = token;
          isLegacy = true;
        }
      }
    }

    return (tracks: tracks, continuation: nextToken, isLegacy: isLegacy);
  }

  static Map<String, Object?>? _findMusicShelf(List<Object?> sections) {
    for (final s in sections) {
      final direct = _nav(s, ['musicShelfRenderer']);
      if (direct is Map<String, Object?>) return direct;
      final itemSections = _asList(_nav(s, ['itemSectionRenderer', 'contents']));
      for (final inner in itemSections) {
        final nested = _nav(inner, ['musicShelfRenderer']);
        if (nested is Map<String, Object?>) return nested;
      }
    }
    return null;
  }

  static CloudUploadedTrack? _parseUploadedItemStatic(Map<String, Object?> data) {
    var entityId = '';
    var videoId = (_nav(data, ['playlistItemData', 'videoId']) as String?) ?? '';

    final overlayVid = _nav(data, [
      'overlay',
      'musicItemThumbnailOverlayRenderer',
      'content',
      'musicPlayButtonRenderer',
      'playNavigationEndpoint',
      'watchEndpoint',
      'videoId',
    ]);
    if (videoId.isEmpty && overlayVid is String && overlayVid.isNotEmpty) {
      videoId = overlayVid;
    }

    final menuItems = _asList(_nav(data, ['menu', 'menuRenderer', 'items']));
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
      final navVid = _nav(mi, [
        'menuNavigationItemRenderer',
        'navigationEndpoint',
        'watchEndpoint',
        'videoId',
      ]);
      if (navVid is String && navVid.isNotEmpty && videoId.isEmpty) {
        videoId = navVid;
      }
    }

    // Skip "Shuffle all" / non-track rows that have neither an entityId nor a videoId.
    if (entityId.isEmpty && videoId.isEmpty) return null;

    final flexCols = _asList(data['flexColumns']);
    final title = _colText(flexCols, 0);
    final secondary = splitSecondaryColumn(_colText(flexCols, 1), _colText(flexCols, 2));
    final artist = secondary.artist;
    final album = secondary.album;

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
