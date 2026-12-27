import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Pure-Dart backend REST client for Google Drive Web (`clients6.google.com/drive/v2internal`
/// and `/upload/drive/v2internal/files`) using the same browser cookie session — ZERO UI scraping.
///
/// NOTE: Undocumented internal Google endpoints. See `docs/DRIVE_INTERNAL_API.md` for
/// live verification checklist, dynamic config extraction, and troubleshooting steps.
class DriveWebClient {
  DriveWebClient({
    http.Client? client,
    this.maxRetries = 5,
    this.baseRetryDelay = const Duration(seconds: 3),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int maxRetries;
  final Duration baseRetryDelay;
  static final Random _rng = Random();

  static const _origin = 'https://drive.google.com';
  static const _apiBase = 'https://clients6.google.com/drive/v2internal';
  static const _uploadBase = 'https://clients6.google.com/upload/drive/v2internal/files';
  static const _timeout = Duration(seconds: 30);
  static const _streamTimeout = Duration(minutes: 10);
  static const _folderMime = 'application/vnd.google-apps.folder';

  String _apiKey = '';

  /// Scrapes Drive Web's current dynamic API key from `https://drive.google.com/drive/my-drive`.
  Future<bool> refreshConfig(GoogleBrowserSession session) async {
    if (!session.hasDrive) return false;
    try {
      final resp = await _client
          .get(
            Uri.parse('$_origin/drive/u/${session.driveAuthUser}/my-drive'),
            headers: {
              'user-agent': session.userAgent,
              'cookie': session.driveCookie,
              'accept-language': 'en-US,en;q=0.9',
            },
          )
          .timeout(_timeout);
      if (resp.statusCode != 200) return false;
      final body = resp.body;
      if (body.contains('accounts.google.com/ServiceLogin') || body.contains('/challenge/')) {
        return false;
      }
      // Look for Drive's public web API key (`AIzaSy...`, 39 chars) embedded in drive_fe config.
      final match = RegExp(r'"(AIzaSy[0-9A-Za-z_\-]{33})"').firstMatch(body);
      if (match != null && match.group(1)!.isNotEmpty) {
        _apiKey = match.group(1)!;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> probeSession(GoogleBrowserSession session) async {
    if (!session.hasDrive) return false;
    try {
      if (_apiKey.isEmpty) await refreshConfig(session);
      final uri = _buildUri('/about', {'fields': 'user(emailAddress),quotaBytesTotal'});
      final resp = await _sendWithRetry(
        session,
        () => _client.get(uri, headers: _headers(session)).timeout(_timeout),
      );
      return resp.statusCode == 200 && !resp.body.trimLeft().startsWith('<');
    } catch (_) {
      return false;
    }
  }

  Future<String> findOrCreateFolder(
    GoogleBrowserSession session, {
    String folderName = 'TubeVault',
  }) async {
    if (_apiKey.isEmpty) await refreshConfig(session);
    final q = "mimeType = '$_folderMime' and title = '${_escapeQuery(folderName)}' and trashed = false";
    final listUri = _buildUri('/files', {
      'q': q,
      'fields': 'items(id,title)',
      'maxResults': '10',
    });
    final listResp = await _sendWithRetry(
      session,
      () => _client.get(listUri, headers: _headers(session)).timeout(_timeout),
    );
    _throwIfBad(listResp, 'Drive folder lookup');
    final listJson = _decodeJson(listResp.body);
    final items = (listJson['items'] as List<Object?>?) ?? const [];
    if (items.isNotEmpty) {
      final first = items.first as Map;
      final id = first['id'] as String?;
      if (id != null && id.isNotEmpty) return id;
    }

    final createUri = _buildUri('/files', {'fields': 'id,title'});
    final createResp = await _sendWithRetry(
      session,
      () => _client
          .post(
            createUri,
            headers: _headers(session, jsonContentType: true),
            body: jsonEncode({
              'title': folderName,
              'mimeType': _folderMime,
            }),
          )
          .timeout(_timeout),
    );
    _throwIfBad(createResp, 'Drive folder create');
    final created = _decodeJson(createResp.body);
    final id = created['id'] as String?;
    if (id == null || id.isEmpty) {
      throw StateError('Drive folder create returned no id.');
    }
    return id;
  }

  Future<DriveFileInfo?> findFileInFolder(
    GoogleBrowserSession session, {
    required String folderId,
    required String fileName,
  }) async {
    if (_apiKey.isEmpty) await refreshConfig(session);
    final q = "'$folderId' in parents and title = '${_escapeQuery(fileName)}' and trashed = false";
    final uri = _buildUri('/files', {
      'q': q,
      'fields': 'items(id,title,fileSize,modifiedDate,md5Checksum)',
      'maxResults': '5',
    });
    final resp = await _sendWithRetry(
      session,
      () => _client.get(uri, headers: _headers(session)).timeout(_timeout),
    );
    _throwIfBad(resp, 'Drive file lookup');
    final json = _decodeJson(resp.body);
    final items = (json['items'] as List<Object?>?) ?? const [];
    if (items.isEmpty) return null;
    return _parseFileInfo(items.first as Map);
  }

  /// Streaming resumable upload (creates new file if `existingFileId` is null/empty,
  /// otherwise overwrites `existingFileId` in place with `PUT`).
  Future<DriveFileInfo> uploadOrUpdateArchive(
    GoogleBrowserSession session, {
    required File file,
    required String folderId,
    required String fileName,
    String? existingFileId,
    void Function(double progress)? onProgress,
  }) async {
    if (_apiKey.isEmpty) await refreshConfig(session);
    final fileSize = await file.length();
    final isUpdate = existingFileId != null && existingFileId.isNotEmpty;

    final startPath = isUpdate ? '$_uploadBase/$existingFileId' : _uploadBase;
    final qp = <String, String>{
      'uploadType': 'resumable',
      'fields': 'id,title,fileSize,modifiedDate,md5Checksum',
      if (_apiKey.isNotEmpty) 'key': _apiKey,
    };
    final startUri = Uri.parse(startPath).replace(queryParameters: qp);
    final metadata = jsonEncode({
      'title': fileName,
      'mimeType': 'application/zip',
      if (!isUpdate) 'parents': [{'id': folderId}],
    });

    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        final startHeaders = _headers(session, jsonContentType: true)
          ..['x-upload-content-type'] = 'application/zip'
          ..['x-upload-content-length'] = fileSize.toString();

        final startResp = isUpdate
            ? await _client.put(startUri, headers: startHeaders, body: metadata).timeout(_timeout)
            : await _client.post(startUri, headers: startHeaders, body: metadata).timeout(_timeout);

        if (startResp.statusCode == 400 || startResp.statusCode == 403) {
          if (attempt == 1 && await refreshConfig(session)) continue;
        }
        if (startResp.statusCode == 401 || startResp.statusCode == 403) {
          throw StateError(
            'Google Drive browser session expired or denied (${startResp.statusCode}). Re-login in Accounts.',
          );
        }
        if (_isRetryable(startResp.statusCode) && attempt < maxRetries) {
          await Future<void>.delayed(_retryDelay(startResp.headers, attempt));
          continue;
        }
        _throwIfBad(startResp, 'Drive upload init');

        final uploadUrl = _headerIgnoreCase(startResp.headers, 'location');
        if (uploadUrl == null || uploadUrl.isEmpty) {
          throw StateError('Drive upload init did not return a Location header.');
        }

        // Stream 256 KB chunks directly from disk without buffering a 180 MB zip in RAM.
        final req = http.StreamedRequest('PUT', Uri.parse(uploadUrl));
        req.headers.addAll(_headers(session));
        req.headers['content-type'] = 'application/zip';
        req.contentLength = fileSize;

        final respFut = _client.send(req);
        final raf = await file.open();
        var sent = 0;
        try {
          while (true) {
            final chunk = await raf.read(256 * 1024);
            if (chunk.isEmpty) break;
            req.sink.add(chunk);
            sent += chunk.length;
            if (fileSize > 0) onProgress?.call((sent / fileSize).clamp(0.0, 1.0));
          }
        } finally {
          await raf.close();
        }
        await req.sink.close();

        final streamedResp = await respFut.timeout(_streamTimeout);
        final bodyText = await streamedResp.stream.bytesToString().timeout(_timeout);
        if (streamedResp.statusCode >= 200 && streamedResp.statusCode < 300) {
          onProgress?.call(1.0);
          return _parseFileInfo(_decodeJson(bodyText));
        }
        if (streamedResp.statusCode == 401 || streamedResp.statusCode == 403) {
          throw StateError(
            'Google Drive session expired during upload (${streamedResp.statusCode}).',
          );
        }
        if (_isRetryable(streamedResp.statusCode) && attempt < maxRetries) {
          await Future<void>.delayed(_retryDelay(streamedResp.headers, attempt));
          continue;
        }
        throw StateError('Drive upload failed (${streamedResp.statusCode}): $bodyText');
      } catch (e) {
        if (e is StateError &&
            (e.message.contains('expired') || e.message.contains('HTML instead of JSON'))) {
          rethrow;
        }
        if (attempt >= maxRetries) rethrow;
        await Future<void>.delayed(_retryDelay(const {}, attempt));
      }
    }
    throw StateError('Drive upload exceeded max retries.');
  }

  /// Streams a Drive file straight to `destFile` (`*.tmp` recommended by caller).
  Future<void> downloadFile(
    GoogleBrowserSession session, {
    required String fileId,
    required File destFile,
    void Function(int receivedBytes)? onProgress,
  }) async {
    if (_apiKey.isEmpty) await refreshConfig(session);
    final uri = _buildUri('/files/$fileId', {'alt': 'media'});
    final req = http.Request('GET', uri)..headers.addAll(_headers(session));
    final resp = await _client.send(req).timeout(_streamTimeout);
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw StateError('Google Drive session expired (${resp.statusCode}). Re-login in Accounts.');
    }
    if (resp.statusCode >= 300) {
      final errBody = await resp.stream.bytesToString().timeout(_timeout);
      throw StateError('Drive download failed (${resp.statusCode}): $errBody');
    }

    await destFile.parent.create(recursive: true);
    final sink = destFile.openWrite();
    var received = 0;
    try {
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<void> deleteFile(GoogleBrowserSession session, String fileId) async {
    if (_apiKey.isEmpty) await refreshConfig(session);
    final uri = _buildUri('/files/$fileId/trash', const {});
    final resp = await _sendWithRetry(
      session,
      () => _client.post(uri, headers: _headers(session)).timeout(_timeout),
    );
    if (resp.statusCode == 404) return;
    _throwIfBad(resp, 'Drive trash file');
  }

  Uri _buildUri(String path, Map<String, String> params) {
    final qp = <String, String>{
      ...params,
      if (_apiKey.isNotEmpty) 'key': _apiKey,
    };
    return Uri.parse('$_apiBase$path').replace(queryParameters: qp.isEmpty ? null : qp);
  }

  Map<String, String> _headers(GoogleBrowserSession session, {bool jsonContentType = false}) {
    final headers = HashUtils.buildGoogleAuthHeaders(
      cookie: session.driveCookie,
      origin: _origin,
      userAgent: session.userAgent,
      authUser: session.driveAuthUser,
      include1P3P: true,
      jsonContentType: jsonContentType,
    );
    headers['x-drive-first-party'] = 'DriveWebUi';
    return headers;
  }

  Future<http.Response> _sendWithRetry(
    GoogleBrowserSession session,
    Future<http.Response> Function() send,
  ) async {
    var triedRefresh = false;
    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      final resp = await send();
      if (!triedRefresh && (resp.statusCode == 400 || resp.statusCode == 403)) {
        triedRefresh = true;
        if (await refreshConfig(session)) continue;
      }
      if (_isRetryable(resp.statusCode) && attempt < maxRetries) {
        await Future<void>.delayed(_retryDelay(resp.headers, attempt));
        continue;
      }
      return resp;
    }
    throw StateError('Drive request exceeded max retries.');
  }

  void _throwIfBad(http.Response resp, String label) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw StateError(
        '$label failed (${resp.statusCode}): Google Drive session expired or blocked. '
        'Re-login in Accounts or use local Downloads/TubeVault archive.',
      );
    }
    if (resp.statusCode >= 300) {
      throw StateError('$label failed (${resp.statusCode}): ${resp.body}');
    }
  }

  Map<String, Object?> _decodeJson(String raw) {
    final trimmed = raw.trimLeft();
    if (trimmed.startsWith('<')) {
      throw StateError(
        'Google Drive returned HTML instead of JSON (session expired or bot check). '
        'Re-login in Accounts or share the local .tvault.zip.',
      );
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, Object?>) {
      throw StateError('Unexpected Google Drive JSON response.');
    }
    return decoded;
  }

  DriveFileInfo _parseFileInfo(Map<dynamic, dynamic> m) => DriveFileInfo(
        fileId: (m['id'] as String?) ?? '',
        name: (m['title'] as String?) ?? (m['name'] as String?) ?? '',
        sizeBytes: int.tryParse((m['fileSize']?.toString() ?? m['size']?.toString() ?? '')) ?? 0,
        modifiedTime: (m['modifiedDate'] as String?) ?? (m['modifiedTime'] as String?) ?? '',
        md5Checksum: (m['md5Checksum'] as String?) ?? '',
      );

  static String _escapeQuery(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  static bool _isRetryable(int code) =>
      code == 408 || code == 429 || code == 502 || code == 503 || code == 504;

  Duration _retryDelay(Map<String, String> headers, int attempt) {
    final retryAfter = _headerIgnoreCase(headers, 'retry-after');
    if (retryAfter != null) {
      final secs = int.tryParse(retryAfter.trim());
      if (secs != null && secs > 0) return Duration(seconds: secs.clamp(1, 60));
    }
    final shift = (attempt - 1).clamp(0, 5);
    final expMs = (baseRetryDelay.inMilliseconds * (1 << shift)).clamp(0, 45000);
    final jitter = baseRetryDelay.inMilliseconds >= 500 ? _rng.nextInt(2000) : 0;
    return Duration(milliseconds: expMs + jitter);
  }

  static String? _headerIgnoreCase(Map<String, String> headers, String target) {
    final lower = target.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }
}
