import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Zero-OAuth YouTube playlist & video metadata client powered by YouTube's
/// internal InnerTube API (`youtubei/v1/browse` + `youtubei/v1/player`) using the
/// same browser cookie session as YouTube Music uploads.
///
/// Key resilience choices:
/// - Queries `www.youtube.com` (`WEB`) first so non-music playlists are included,
///   merging `music.youtube.com` (`WEB_REMIX`) `FEmusic_liked_playlists` as fallback.
/// - Parses BOTH `playlistVideoListRenderer` (`WEB`) and `musicPlaylistShelfRenderer` (`WEB_REMIX`).
/// - Paginates continuations WITHOUT resending `browseId` on page 2+.
/// - Dynamically refreshes `INNERTUBE_API_KEY`, `INNERTUBE_CLIENT_VERSION`, and
///   `VISITOR_DATA` once on `400`/`403` key/client errors.
/// - Detects HTTP 200 HTML auth redirects & JSON `error` bodies cleanly.
class InnertubePlaylistClient {
  InnertubePlaylistClient({
    http.Client? client,
    this.maxRetries = 4,
    this.baseRetryDelay = const Duration(seconds: 2),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int maxRetries;
  final Duration baseRetryDelay;
  static final Random _rng = Random();

  static const _ytBase = 'https://www.youtube.com/youtubei/v1/';
  static const _ytmBase = 'https://music.youtube.com/youtubei/v1/';
  static const _defaultWebApiKey = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';
  static const _defaultYtmApiKey = 'AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30';
  static const _timeout = Duration(seconds: 30);

  String _webApiKey = _defaultWebApiKey;
  String? _webClientVersion;
  String _ytmApiKey = _defaultYtmApiKey;
  String? _ytmClientVersion;
  String? _visitorData;

  /// Normalizes `VLPLxxx` -> `PLxxx` so playlists never duplicate across endpoints.
  static String normalizePlaylistId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    var id = (uri != null && uri.queryParameters.containsKey('list'))
        ? uri.queryParameters['list']!.trim()
        : trimmed;
    if (id.startsWith('VL') && id.length > 2) {
      id = id.substring(2);
    }
    return id;
  }

  Future<bool> refreshConfig(GoogleBrowserSession session, {bool isMusic = false}) async {
    final origin = isMusic ? 'https://music.youtube.com' : 'https://www.youtube.com';
    final cookie = isMusic ? session.musicCookie : session.effectiveYoutubeCookie;
    try {
      final resp = await _client
          .get(
            Uri.parse('$origin/'),
            headers: {
              'user-agent': session.userAgent,
              if (cookie.isNotEmpty) 'cookie': cookie,
              'accept-language': 'en-US,en;q=0.9',
            },
          )
          .timeout(_timeout);
      if (resp.statusCode != 200) return false;

      final key = RegExp(r'"INNERTUBE_API_KEY"\s*:\s*"([^"]+)"').firstMatch(resp.body)?.group(1);
      final ver =
          RegExp(r'"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"').firstMatch(resp.body)?.group(1);
      final vis = RegExp(r'"VISITOR_DATA"\s*:\s*"([^"]+)"').firstMatch(resp.body)?.group(1);

      var changed = false;
      if (key != null && key.isNotEmpty) {
        if (isMusic) {
          _ytmApiKey = key;
        } else {
          _webApiKey = key;
        }
        changed = true;
      }
      if (ver != null && ver.isNotEmpty) {
        if (isMusic) {
          _ytmClientVersion = ver;
        } else {
          _webClientVersion = ver;
        }
        changed = true;
      }
      if (vis != null && vis.isNotEmpty) {
        _visitorData = vis;
        changed = true;
      }
      return changed;
    } catch (_) {
      return false;
    }
  }

  /// Lists ALL playlists (music + non-music) belonging to or saved by the signed-in account.
  Future<List<PlaylistSnapshot>> fetchMyPlaylists(GoogleBrowserSession session) async {
    final byId = <String, PlaylistSnapshot>{};

    // 1. Primary: www.youtube.com (`WEB`) includes non-music playlists, talks, gaming, etc.
    try {
      final webLists = await _browsePlaylists(
        session,
        browseId: 'FEplaylist_aggregation',
        isMusic: false,
      );
      for (final pl in webLists) {
        byId[pl.playlistId] = pl;
      }
    } catch (_) {
      // Fall through to WEB_REMIX if WEB feed fails or isn't available.
    }

    // 2. Supplement / fallback: music.youtube.com (`WEB_REMIX`) saved/liked playlists.
    if (session.hasMusic) {
      try {
        final ytmLists = await _browsePlaylists(
          session,
          browseId: 'FEmusic_liked_playlists',
          isMusic: true,
        );
        for (final pl in ytmLists) {
          byId.putIfAbsent(pl.playlistId, () => pl);
        }
      } catch (_) {
        if (byId.isEmpty) rethrow;
      }
    }

    // Always offer Liked Videos (`LL`) as a convenience entry if user has a session.
    byId.putIfAbsent(
      'LL',
      () => const PlaylistSnapshot(playlistId: 'LL', title: 'Liked Videos'),
    );
    return byId.values.toList();
  }

  Future<List<PlaylistSnapshot>> _browsePlaylists(
    GoogleBrowserSession session, {
    required String browseId,
    required bool isMusic,
  }) async {
    final out = <PlaylistSnapshot>[];
    String? continuation;
    var first = true;
    final seenTokens = <String>{};

    while (first || continuation != null) {
      if (!first && continuation != null && !seenTokens.add(continuation)) break;
      final body = <String, Object?>{
        if (first) 'browseId': browseId else 'continuation': continuation,
        'context': _context(isMusic: isMusic),
      };
      final root = await _postJson(
        session,
        endpoint: 'browse',
        body: body,
        isMusic: isMusic,
      );
      first = false;
      final parsed = parsePlaylistsResponse(root);
      out.addAll(parsed.playlists);
      continuation = parsed.continuation;
    }
    return out;
  }

  Future<PlaylistSnapshot> fetchPlaylistById(
    GoogleBrowserSession session,
    String rawPlaylistId,
  ) async {
    final playlistId = normalizePlaylistId(rawPlaylistId);
    if (playlistId.isEmpty) {
      throw ArgumentError('Invalid playlist ID or URL.');
    }
    final root = await _postJson(
      session,
      endpoint: 'browse',
      body: {
        'browseId': 'VL$playlistId',
        'context': _context(isMusic: false),
      },
      isMusic: false,
    );
    final meta = parsePlaylistHeader(root, playlistId);
    final items = parsePlaylistItemsResponse(root);
    return meta.copyWith(
      itemCount: meta.itemCount > 0 ? meta.itemCount : items.items.length,
    );
  }

  /// Fetches all playlist items (~100 items/request — ~50 calls for 5,000 videos!).
  Future<List<RawPlaylistItem>> fetchPlaylistItems(
    GoogleBrowserSession session,
    String rawPlaylistId, {
    void Function(int fetchedSoFar)? onProgress,
  }) async {
    final playlistId = normalizePlaylistId(rawPlaylistId);
    final out = <RawPlaylistItem>[];
    String? continuation;
    var first = true;
    final seenTokens = <String>{};

    while (first || continuation != null) {
      if (!first && continuation != null && !seenTokens.add(continuation)) break;
      final body = <String, Object?>{
        if (first) 'browseId': 'VL$playlistId' else 'continuation': continuation,
        'context': _context(isMusic: false),
      };
      final root = await _postJson(
        session,
        endpoint: 'browse',
        body: body,
        isMusic: false,
      );
      first = false;
      final parsed = parsePlaylistItemsResponse(root, startPosition: out.length);
      if (parsed.items.isEmpty && parsed.continuation == null) break;
      out.addAll(parsed.items);
      onProgress?.call(out.length);
      continuation = parsed.continuation;
    }
    return out;
  }

  /// Calls `youtubei/v1/player` with bounded 4x concurrency only for requested video IDs.
  Future<Map<String, RawVideoDetails>> fetchVideoDetailsBatch(
    GoogleBrowserSession session,
    List<String> videoIds, {
    int concurrency = 4,
    void Function(int done, int total)? onProgress,
  }) async {
    final unique = videoIds.where((e) => e.isNotEmpty).toSet().toList();
    final result = <String, RawVideoDetails>{};
    if (unique.isEmpty) return result;

    var cursor = 0;
    var done = 0;
    final workers = concurrency.clamp(1, 6);

    Future<void> worker() async {
      while (true) {
        final i = cursor++;
        if (i >= unique.length) return;
        final vid = unique[i];
        try {
          final root = await _postJson(
            session,
            endpoint: 'player',
            body: {
              'videoId': vid,
              'context': _context(isMusic: false),
            },
            isMusic: false,
          );
          final detail = parsePlayerResponse(vid, root);
          if (detail != null) result[vid] = detail;
        } catch (_) {
          // Skip transient single-video failure; SyncEngine preserves any existing snapshot.
        }
        done++;
        onProgress?.call(done, unique.length);
      }
    }

    await Future.wait(List.generate(workers, (_) => worker()));
    return result;
  }

  Future<Map<String, Object?>> _postJson(
    GoogleBrowserSession session, {
    required String endpoint,
    required Map<String, Object?> body,
    required bool isMusic,
  }) async {
    final base = isMusic ? _ytmBase : _ytBase;
    final origin = isMusic ? 'https://music.youtube.com' : 'https://www.youtube.com';
    final cookie = isMusic ? session.musicCookie : session.effectiveYoutubeCookie;
    var triedRefresh = false;

    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      final key = isMusic ? _ytmApiKey : _webApiKey;
      final url = Uri.parse('$base$endpoint?alt=json&key=$key');
      final headers = HashUtils.buildGoogleAuthHeaders(
        cookie: cookie,
        origin: origin,
        userAgent: session.userAgent,
        authUser: session.ytmAuthUser,
        visitorId: session.visitorId.isNotEmpty ? session.visitorId : (_visitorData ?? ''),
        jsonContentType: true,
      );

      try {
        final resp = await _client
            .post(url, headers: headers, body: jsonEncode(body))
            .timeout(_timeout);

        if (!triedRefresh &&
            (resp.statusCode == 400 || resp.statusCode == 403) &&
            (resp.body.contains('API_KEY_INVALID') ||
                resp.body.contains('API key not valid') ||
                resp.body.contains('client'))) {
          triedRefresh = true;
          if (await refreshConfig(session, isMusic: isMusic)) {
            continue;
          }
        }

        if (resp.statusCode == 401 || resp.statusCode == 403) {
          throw StateError(
            'YouTube session expired or access denied (${resp.statusCode}). Re-login in Accounts.',
          );
        }
        if (_isRetryable(resp.statusCode) && attempt < maxRetries) {
          await Future<void>.delayed(_retryDelay(resp.headers, attempt));
          continue;
        }
        if (resp.statusCode >= 300) {
          throw StateError('InnerTube $endpoint failed (${resp.statusCode}).');
        }
        return _decodeJson(resp.body);
      } catch (e) {
        if (e is StateError && e.message.contains('session expired')) rethrow;
        if (e is StateError && e.message.contains('HTML instead of JSON')) rethrow;
        if (attempt >= maxRetries) rethrow;
        await Future<void>.delayed(_retryDelay(const {}, attempt));
      }
    }
    throw StateError('InnerTube $endpoint exceeded max retries.');
  }

  Map<String, Object?> _decodeJson(String raw) {
    final trimmed = raw.trimLeft();
    if (trimmed.startsWith('<')) {
      throw StateError(
        'YouTube returned HTML instead of JSON (session expired or consent wall). Re-login in Accounts.',
      );
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, Object?>) {
      throw StateError('Unexpected InnerTube JSON shape.');
    }
    if (decoded.containsKey('error')) {
      throw StateError('InnerTube API error: ${decoded['error']}');
    }
    return decoded;
  }

  Map<String, Object?> _context({required bool isMusic}) {
    final now = DateTime.now().toUtc();
    final date =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return {
      'client': {
        'clientName': isMusic ? 'WEB_REMIX' : 'WEB',
        'clientVersion': isMusic
            ? (_ytmClientVersion ?? '1.$date.01.00')
            : (_webClientVersion ?? '2.$date.01.00'),
        'hl': 'en',
      },
      'user': {},
    };
  }

  static bool _isRetryable(int code) =>
      code == 408 || code == 429 || code == 502 || code == 503 || code == 504;

  Duration _retryDelay(Map<String, String> headers, int attempt) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'retry-after') {
        final secs = int.tryParse(entry.value.trim());
        if (secs != null && secs > 0) return Duration(seconds: secs.clamp(1, 60));
      }
    }
    final shift = (attempt - 1).clamp(0, 5);
    final expMs = (baseRetryDelay.inMilliseconds * (1 << shift)).clamp(0, 30000);
    final jitter = baseRetryDelay.inMilliseconds >= 500 ? _rng.nextInt(1500) : 0;
    return Duration(milliseconds: expMs + jitter);
  }

  // ---------------------------------------------------------------------------
  // Pure Static Parsers (unit-tested independently!)
  // ---------------------------------------------------------------------------

  static ({List<PlaylistSnapshot> playlists, String? continuation}) parsePlaylistsResponse(
    Map<String, Object?> root,
  ) {
    final out = <PlaylistSnapshot>[];
    String? nextToken;
    final seenIds = <String>{};

    void walk(Object? node) {
      if (node is Map) {
        if (node.containsKey('playlistRenderer')) {
          final pr = node['playlistRenderer'];
          if (pr is Map) {
            final id = normalizePlaylistId((pr['playlistId'] as String?) ?? '');
            if (id.isNotEmpty && seenIds.add(id)) {
              final title = _textOf(pr['title']);
              final count = int.tryParse((pr['videoCount']?.toString() ?? '').replaceAll(RegExp(r'\D'), '')) ?? 0;
              out.add(PlaylistSnapshot(
                playlistId: id,
                title: title.isNotEmpty ? title : id,
                channelTitle: _textOf(pr['shortBylineText']),
                itemCount: count,
              ));
            }
          }
        }
        if (node.containsKey('gridPlaylistRenderer')) {
          final gp = node['gridPlaylistRenderer'];
          if (gp is Map) {
            final id = normalizePlaylistId((gp['playlistId'] as String?) ?? '');
            if (id.isNotEmpty && seenIds.add(id)) {
              final title = _textOf(gp['title']);
              final count = int.tryParse(
                    _textOf(gp['videoCountText']).replaceAll(RegExp(r'\D'), ''),
                  ) ??
                  0;
              out.add(PlaylistSnapshot(
                playlistId: id,
                title: title.isNotEmpty ? title : id,
                channelTitle: _textOf(gp['shortBylineText']),
                itemCount: count,
              ));
            }
          }
        }
        if (node.containsKey('musicTwoRowItemRenderer')) {
          final m = node['musicTwoRowItemRenderer'];
          if (m is Map) {
            final browseId =
                (_nav(m, ['navigationEndpoint', 'browseEndpoint', 'browseId']) as String?) ?? '';
            if (browseId.startsWith('VL')) {
              final id = normalizePlaylistId(browseId);
              if (id.isNotEmpty && seenIds.add(id)) {
                out.add(PlaylistSnapshot(
                  playlistId: id,
                  title: _textOf(m['title']).isNotEmpty ? _textOf(m['title']) : id,
                  channelTitle: _textOf(m['subtitle']),
                ));
              }
            }
          }
        }
        if (node.containsKey('continuationItemRenderer')) {
          nextToken ??= _extractContinuationToken(node);
        }
        for (final entry in node.entries) {
          if (entry.key == 'playlistRenderer' ||
              entry.key == 'gridPlaylistRenderer' ||
              entry.key == 'musicTwoRowItemRenderer' ||
              entry.key == 'continuationItemRenderer') {
            continue;
          }
          walk(entry.value);
        }
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    walk(root);
    return (playlists: out, continuation: nextToken);
  }

  static PlaylistSnapshot parsePlaylistHeader(Map<String, Object?> root, String playlistId) {
    final hdr = _nav(root, ['header', 'playlistHeaderRenderer']);
    if (hdr is Map) {
      final numVideos = _textOf(hdr['numVideosText']).replaceAll(RegExp(r'\D'), '');
      return PlaylistSnapshot(
        playlistId: playlistId,
        title: _textOf(hdr['title']).isNotEmpty ? _textOf(hdr['title']) : playlistId,
        description: _textOf(hdr['descriptionText']),
        channelTitle: _textOf(hdr['ownerText']),
        itemCount: int.tryParse(numVideos) ?? 0,
      );
    }
    final meta = _nav(root, ['metadata', 'playlistMetadataRenderer']);
    if (meta is Map) {
      return PlaylistSnapshot(
        playlistId: playlistId,
        title: ((meta['title'] as String?) ?? '').isNotEmpty
            ? (meta['title'] as String)
            : playlistId,
        description: (meta['description'] as String?) ?? '',
      );
    }
    return PlaylistSnapshot(playlistId: playlistId, title: playlistId);
  }

  static ({List<RawPlaylistItem> items, String? continuation}) parsePlaylistItemsResponse(
    Map<String, Object?> root, {
    int startPosition = 0,
  }) {
    final items = <RawPlaylistItem>[];
    String? nextToken;
    var pos = startPosition;

    void addFromWebVideo(Map<dynamic, dynamic> vr) {
      final videoId = (vr['videoId'] as String?) ?? '';
      if (videoId.isEmpty) return;
      final title = _textOf(vr['title']);
      final lowerTitle = title.toLowerCase().trim();
      final channel = _textOf(vr['shortBylineText']);
      final channelId = (_nav(vr, [
            'shortBylineText',
            'runs',
            0,
            'navigationEndpoint',
            'browseEndpoint',
            'browseId',
          ]) as String?) ??
          '';
      final durSecs = int.tryParse((vr['lengthSeconds']?.toString() ?? '')) ?? 0;
      final isDeleted = lowerTitle == 'deleted video' || lowerTitle == '[deleted video]';
      final isPrivate = lowerTitle == 'private video' || lowerTitle == '[private video]';
      final isUnplayable = vr['isPlayable'] == false || isDeleted || isPrivate;
      final unplayableMsg = _textOf(vr['videoInfo']);

      items.add(RawPlaylistItem(
        videoId: videoId,
        position: pos++,
        title: title,
        description: '',
        privacyStatus: isPrivate
            ? 'private'
            : isDeleted
                ? 'privacyStatusUnspecified'
                : 'public',
        channelTitle: channel,
        channelId: channelId,
        durationSeconds: durSecs,
        isUnplayable: isUnplayable,
        unplayableReason: isUnplayable ? unplayableMsg : '',
        thumbnailUrls: _extractThumbUrls(vr['thumbnail']),
      ));
    }

    void addFromMusicItem(Map<dynamic, dynamic> mr) {
      final videoId = (_nav(mr, ['playlistItemData', 'videoId']) as String?) ?? '';
      if (videoId.isEmpty) return;
      final flexCols = _asList(mr['flexColumns']);
      final title = _flexColText(flexCols, 0);
      final channel = _flexColText(flexCols, 1);
      final lowerTitle = title.toLowerCase().trim();
      final isDeleted = lowerTitle == 'deleted video';
      final isPrivate = lowerTitle == 'private video';
      items.add(RawPlaylistItem(
        videoId: videoId,
        position: pos++,
        title: title,
        description: '',
        privacyStatus: isPrivate
            ? 'private'
            : isDeleted
                ? 'privacyStatusUnspecified'
                : 'public',
        channelTitle: channel,
        isUnplayable: isDeleted || isPrivate,
        thumbnailUrls: _extractThumbUrls(_nav(mr, ['thumbnail', 'musicThumbnailRenderer', 'thumbnail'])),
      ));
    }

    void walk(Object? node) {
      if (node is Map) {
        if (node.containsKey('playlistVideoRenderer') && node['playlistVideoRenderer'] is Map) {
          addFromWebVideo(node['playlistVideoRenderer'] as Map);
          return;
        }
        if (node.containsKey('musicResponsiveListItemRenderer') &&
            node['musicResponsiveListItemRenderer'] is Map) {
          addFromMusicItem(node['musicResponsiveListItemRenderer'] as Map);
          return;
        }
        if (node.containsKey('continuationItemRenderer')) {
          nextToken ??= _extractContinuationToken(node);
          return;
        }
        for (final v in node.values) {
          walk(v);
        }
      } else if (node is List) {
        for (final entry in node) {
          walk(entry);
        }
      }
    }

    // Prefer continuation action items when present (page 2+), otherwise walk full tree.
    final actions = _asList(root['onResponseReceivedActions']);
    if (actions.isNotEmpty) {
      walk(actions);
    } else {
      walk(root);
    }
    return (items: items, continuation: nextToken);
  }

  static RawVideoDetails? parsePlayerResponse(String fallbackVideoId, Map<String, Object?> root) {
    final playability = _nav(root, ['playabilityStatus']) as Map<dynamic, dynamic>?;
    final status = (playability?['status'] as String?) ?? 'OK';
    final reason = (playability?['reason'] as String?) ?? '';

    final details = _nav(root, ['videoDetails']) as Map<dynamic, dynamic>?;
    final micro = _nav(root, ['microformat', 'playerMicroformatRenderer']) as Map<dynamic, dynamic>?;

    if (details == null && micro == null && status == 'OK') return null;

    final videoId = (details?['videoId'] as String?) ?? fallbackVideoId;
    final microTitle = _textOf(micro?['title']);
    final title = (details?['title'] as String?) ?? microTitle;
    final microDesc = _textOf(micro?['description']);
    final shortDesc = (details?['shortDescription'] as String?) ?? '';
    final description = microDesc.length > shortDesc.length ? microDesc : shortDesc;
    final channelTitle = (details?['author'] as String?) ?? (micro?['ownerChannelName'] as String?) ?? '';
    final channelId = (details?['channelId'] as String?) ?? (micro?['externalChannelId'] as String?) ?? '';
    final lenSecs = int.tryParse((details?['lengthSeconds']?.toString() ?? '')) ??
        int.tryParse((micro?['lengthSeconds']?.toString() ?? '')) ??
        0;
    final viewCount = int.tryParse((details?['viewCount']?.toString() ?? '')) ??
        int.tryParse((micro?['viewCount']?.toString() ?? '')) ??
        0;
    final publishRaw = ((micro?['publishDate'] as String?) ?? (micro?['uploadDate'] as String?))?.trim();
    final normalizedPublish = (publishRaw != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(publishRaw))
        ? '${publishRaw}T00:00:00Z'
        : publishRaw;
    final publishedAt = normalizedPublish == null ? null : DateTime.tryParse(normalizedPublish)?.toUtc();
    final keywords = _asList(details?['keywords']).map((e) => e.toString()).toList();
    final category = (micro?['category'] as String?) ?? '';
    final isUnlisted = micro?['isUnlisted'] == true;
    final thumbs = _extractThumbUrls(details?['thumbnail']).isNotEmpty
        ? _extractThumbUrls(details?['thumbnail'])
        : _extractThumbUrls(micro?['thumbnail']);

    return RawVideoDetails(
      videoId: videoId,
      title: title,
      description: description,
      channelTitle: channelTitle,
      channelId: channelId,
      publishedAt: publishedAt,
      durationSeconds: lenSecs,
      viewCount: viewCount,
      tags: keywords,
      categoryId: category,
      privacyStatus: isUnlisted ? 'unlisted' : 'public',
      playabilityStatus: status,
      playabilityReason: reason,
      thumbnailUrls: thumbs,
    );
  }

  static String? _extractContinuationToken(Object? entry) {
    final direct = _nav(entry, [
      'continuationItemRenderer',
      'continuationEndpoint',
      'continuationCommand',
      'token',
    ]);
    if (direct is String && direct.isNotEmpty) return direct;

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

  static List<String> _extractThumbUrls(Object? thumbObj) {
    final list = _asList(thumbObj is Map ? thumbObj['thumbnails'] : thumbObj);
    final sorted = list.whereType<Map>().toList()
      ..sort((a, b) => ((b['width'] as num?)?.toInt() ?? 0).compareTo((a['width'] as num?)?.toInt() ?? 0));
    final urls = <String>[];
    // Prefer closest to 640x480 first, then larger/smaller fallbacks.
    for (final m in sorted) {
      final w = (m['width'] as num?)?.toInt() ?? 0;
      final url = m['url'] as String?;
      if (url != null && url.isNotEmpty && w <= 640) urls.add(url);
    }
    for (final m in sorted) {
      final url = m['url'] as String?;
      if (url != null && url.isNotEmpty && !urls.contains(url)) urls.add(url);
    }
    return urls;
  }

  static String _textOf(Object? node) {
    if (node == null) return '';
    if (node is String) return node.trim();
    if (node is Map) {
      if (node['simpleText'] is String) return (node['simpleText'] as String).trim();
      final runs = _asList(node['runs']);
      if (runs.isNotEmpty) {
        return runs.map((r) => r is Map ? ((r['text'] as String?) ?? '') : '').join('').trim();
      }
    }
    return '';
  }

  static String _flexColText(List<Object?> flexCols, int idx) {
    if (idx >= flexCols.length) return '';
    return _textOf(_nav(flexCols[idx], ['musicResponsiveListItemFlexColumnRenderer', 'text']));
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

  static List<Object?> _asList(Object? v) => v is List<Object?> ? v : const [];
}
