import 'dart:convert';
import '../models/models.dart';
import 'hash_utils.dart';

/// Parses Google/YouTube browser authentication from ANY common user paste format:
/// - `browser.json` (ytmusicapi compatible)
/// - `Copy as cURL` (bash, cmd, or PowerShell)
/// - Raw HTTP headers (Firefox / Chrome DevTools, including multi-line `key:\nvalue`)
class HeaderParser {
  HeaderParser._();

  static GoogleBrowserSession parse(String rawInput) {
    final headers = _parseToHeaderMap(rawInput);
    final cookie = headers['cookie'] ?? '';
    if (cookie.isEmpty) {
      throw const FormatException(
        'Missing "cookie" header. Copy a /browse request from music.youtube.com or youtube.com DevTools -> Network.',
      );
    }
    // Validate SAPISID / __Secure-3PAPISID presence.
    HashUtils.extractSapisidFromCookie(cookie);

    final authUser = (headers['x-goog-authuser']?.trim().isNotEmpty ?? false)
        ? headers['x-goog-authuser']!.trim()
        : '0';
    final origin = (headers['origin'] ?? headers['x-origin'] ?? 'https://music.youtube.com').trim();
    final visitorId = (headers['x-goog-visitor-id'] ?? '').trim();
    final userAgent = (headers['user-agent']?.trim().isNotEmpty ?? false)
        ? headers['user-agent']!.trim()
        : GoogleBrowserSession.defaultUserAgent;

    final isDrive = origin.contains('drive.google.com');
    final isYtWeb = origin.contains('www.youtube.com');
    return GoogleBrowserSession(
      musicCookie: isDrive ? '' : cookie,
      youtubeCookie: isYtWeb ? cookie : '',
      driveCookie: isDrive ? cookie : '',
      ytmAuthUser: isDrive ? '0' : authUser,
      driveAuthUser: isDrive ? authUser : '0',
      origin: origin.isEmpty ? 'https://music.youtube.com' : origin,
      visitorId: visitorId,
      userAgent: userAgent,
      capturedAt: DateTime.now().toUtc(),
    );
  }

  /// Attaches Google Drive cookies pasted separately on desktop to an existing session.
  static GoogleBrowserSession attachDriveHeaders(
    GoogleBrowserSession existing,
    String rawDriveInput,
  ) {
    final headers = _parseToHeaderMap(rawDriveInput);
    final cookie = headers['cookie'] ?? '';
    if (cookie.isEmpty) {
      throw const FormatException(
        'Missing "cookie" header. Copy a request from drive.google.com DevTools -> Network.',
      );
    }
    HashUtils.extractSapisidFromCookie(cookie);
    final driveUser = (headers['x-goog-authuser']?.trim().isNotEmpty ?? false)
        ? headers['x-goog-authuser']!.trim()
        : '0';
    return existing.copyWith(
      driveCookie: cookie,
      driveAuthUser: driveUser,
      userAgent: (headers['user-agent']?.trim().isNotEmpty ?? false)
          ? headers['user-agent']!.trim()
          : existing.userAgent,
      capturedAt: DateTime.now().toUtc(),
    );
  }

  static Map<String, String> _parseToHeaderMap(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Paste request headers, a cURL command, or browser.json.');
    }
    if (trimmed.startsWith('{')) return _parseJson(trimmed);
    if (_looksLikeCurl(trimmed)) return _parseCurl(trimmed);
    return _parseRawHeaders(trimmed);
  }

  static bool _looksLikeCurl(String text) {
    final lower = text.toLowerCase();
    return lower.startsWith('curl ') || lower.startsWith('invoke-webrequest');
  }

  static Map<String, String> _parseJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('JSON must be an object containing header key/value pairs.');
    }
    final out = <String, String>{};
    for (final entry in decoded.entries) {
      final k = entry.key.toString().toLowerCase().trim();
      final v = entry.value?.toString().trim() ?? '';
      if (k.isNotEmpty && v.isNotEmpty) {
        out[k] = v;
      }
    }
    if (out.containsKey('authuser') && !out.containsKey('x-goog-authuser')) {
      out['x-goog-authuser'] = out['authuser']!;
    }
    if (out.containsKey('musiccookie') && !out.containsKey('cookie')) {
      out['cookie'] = out['musiccookie']!;
    }
    return out;
  }

  static Map<String, String> _parseCurl(String raw) {
    final flat = raw
        .replaceAll(RegExp(r'\\\r?\n'), ' ')
        .replaceAll(RegExp(r'\^\r?\n'), ' ')
        .replaceAll(RegExp(r'`\r?\n'), ' ');

    final headers = <String, String>{};

    final headerRegex = RegExp(
      r'''(?:^|\s)(?:-H|--header)\s+(?:'([^']*)'|"((?:\\.|[^"\\])*)")''',
      caseSensitive: false,
    );
    for (final match in headerRegex.allMatches(flat)) {
      final entry = match.group(1) ?? _unescapeDoubleQuoted(match.group(2) ?? '');
      final idx = entry.indexOf(':');
      if (idx > 0) {
        final key = entry.substring(0, idx).trim().toLowerCase();
        final value = entry.substring(idx + 1).trim();
        headers[key] = value;
      }
    }

    final cookieRegex = RegExp(
      r'''(?:^|\s)(?:-b|--cookie)\s+(?:'([^']*)'|"((?:\\.|[^"\\])*)")''',
      caseSensitive: false,
    );
    final cookieMatch = cookieRegex.firstMatch(flat);
    if (cookieMatch != null) {
      final val = cookieMatch.group(1) ?? _unescapeDoubleQuoted(cookieMatch.group(2) ?? '');
      if (val.trim().isNotEmpty) {
        headers['cookie'] = val.trim();
      }
    }

    final psCookieMatch = RegExp(
      r'''"cookie"\s*=\s*"([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(flat);
    if (psCookieMatch != null && !headers.containsKey('cookie')) {
      headers['cookie'] = psCookieMatch.group(1)!.trim();
    }
    final psAuthUser = RegExp(
      r'''"x-goog-authuser"\s*=\s*"([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(flat);
    if (psAuthUser != null && !headers.containsKey('x-goog-authuser')) {
      headers['x-goog-authuser'] = psAuthUser.group(1)!.trim();
    }

    return headers;
  }

  static Map<String, String> _parseRawHeaders(String raw) {
    final headers = <String, String>{};
    final lines = raw.split(RegExp(r'\r?\n'));
    String pendingKey = '';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith(':')) continue;

      final colonSpace = line.indexOf(': ');
      if (colonSpace > 0) {
        final key = line.substring(0, colonSpace).trim().toLowerCase();
        final value = line.substring(colonSpace + 2).trim();
        headers[key] = value;
        pendingKey = '';
        continue;
      }

      if (line.endsWith(':')) {
        pendingKey = line.substring(0, line.length - 1).trim().toLowerCase();
        continue;
      }

      if (pendingKey.isNotEmpty) {
        headers[pendingKey] = line;
        pendingKey = '';
      } else {
        final idx = line.indexOf(':');
        if (idx > 0 && idx < line.length - 1 && !line.startsWith('http')) {
          final key = line.substring(0, idx).trim().toLowerCase();
          final value = line.substring(idx + 1).trim();
          headers[key] = value;
        } else {
          pendingKey = line.toLowerCase();
        }
      }
    }

    return headers;
  }

  static String _unescapeDoubleQuoted(String s) =>
      s.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
}
