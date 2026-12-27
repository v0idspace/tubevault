import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

class UploadResult {
  const UploadResult({
    required this.status,
    this.statusCode = 0,
    this.message = '',
  });

  final UploadStatus status;
  final int statusCode;
  final String message;
}

/// Pure-Dart port of `sigma67/ytmusicapi`'s `upload_song()` combined with
/// `jaymoulin/youtube-music-uploader`'s retry/409-dedup/401-abort safeguards.
///
/// Streams audio bytes so low-RAM Android devices can upload large FLACs safely.
class YtmUploadClient {
  YtmUploadClient({
    http.Client? client,
    this.maxRetries = 6,
    this.baseRetryDelay = const Duration(seconds: 5),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int maxRetries;
  final Duration baseRetryDelay;
  static final Random _jitterRng = Random();

  static const Set<String> supportedExtensions = {'mp3', 'm4a', 'wma', 'flac', 'ogg'};
  static const int maxFileSizeBytes = 314572800; // 300 MB
  static const Duration startTimeout = Duration(seconds: 30);
  static const Duration uploadTimeout = Duration(minutes: 5);

  static bool isSupportedFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
    return supportedExtensions.contains(ext);
  }

  Future<UploadResult> uploadSong({
    required File file,
    required YtmBrowserAuth auth,
    void Function(double progress)? onProgress,
  }) async {
    if (!await file.exists()) {
      return const UploadResult(status: UploadStatus.failed, message: 'File not found.');
    }

    final fileName = p.basename(file.path);
    if (!isSupportedFile(fileName)) {
      return UploadResult(
        status: UploadStatus.unsupported,
        message: 'Unsupported format. YT Music accepts: ${supportedExtensions.join(', ')}.',
      );
    }

    final fileSize = await file.length();
    if (fileSize <= 0) {
      return const UploadResult(status: UploadStatus.failed, message: 'File is empty.');
    }
    if (fileSize >= maxFileSizeBytes) {
      return const UploadResult(
        status: UploadStatus.failed,
        message: 'File exceeds YouTube Music 300 MB upload limit.',
      );
    }

    final sapisid = HashUtils.extractSapisidFromCookie(auth.cookie);

    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        // Step 1: Initialize resumable upload session.
        final startUri = Uri.parse(
          'https://upload.youtube.com/upload/usermusic/http?authuser=${Uri.encodeQueryComponent(auth.authUser)}',
        );
        final startHeaders = _baseHeaders(auth, sapisid)
          ..['content-type'] = 'application/x-www-form-urlencoded;charset=utf-8'
          ..['x-goog-upload-command'] = 'start'
          ..['x-goog-upload-header-content-length'] = fileSize.toString()
          ..['x-goog-upload-protocol'] = 'resumable';

        // Strip CR/LF control characters that would break the HTTP form body.
        final cleanFileName = fileName.replaceAll(RegExp(r'[\r\n\x00-\x1f]'), '_');
        final startResp = await _client
            .post(
              startUri,
              headers: startHeaders,
              body: utf8.encode('filename=$cleanFileName'),
            )
            .timeout(startTimeout);

        if (startResp.statusCode == 401 || startResp.statusCode == 403) {
          return UploadResult(
            status: UploadStatus.pausedAuth,
            statusCode: startResp.statusCode,
            message: 'Browser session expired (${startResp.statusCode}). Re-login in Accounts.',
          );
        }
        if (startResp.statusCode == 409) {
          return const UploadResult(
            status: UploadStatus.skippedDuplicate,
            statusCode: 409,
            message: 'Already uploaded to YouTube Music (HTTP 409).',
          );
        }
        if (_isRetryable(startResp.statusCode) && attempt < maxRetries) {
          await Future<void>.delayed(_retryDelay(startResp.headers, attempt));
          continue;
        }
        if (startResp.statusCode >= 300) {
          return UploadResult(
            status: UploadStatus.failed,
            statusCode: startResp.statusCode,
            message: 'Upload init failed (${startResp.statusCode}): ${startResp.body}',
          );
        }

        final uploadUrl = _headerIgnoreCase(startResp.headers, 'x-goog-upload-url');
        if (uploadUrl == null || uploadUrl.isEmpty) {
          return const UploadResult(
            status: UploadStatus.failed,
            message: 'Server did not return X-Goog-Upload-URL.',
          );
        }

        // Step 2: Stream file bytes & finalize.
        final uploadReq = http.StreamedRequest('POST', Uri.parse(uploadUrl));
        uploadReq.headers.addAll(_baseHeaders(auth, sapisid));
        uploadReq.headers['x-goog-upload-command'] = 'upload, finalize';
        uploadReq.headers['x-goog-upload-offset'] = '0';
        uploadReq.contentLength = fileSize;

        final responseFuture = _client.send(uploadReq);
        var sent = 0;
        const chunkSize = 256 * 1024; // 4x fewer event-loop hops vs default 64 KB openRead()
        final raf = await file.open();
        try {
          while (true) {
            final chunk = await raf.read(chunkSize);
            if (chunk.isEmpty) break;
            uploadReq.sink.add(chunk);
            sent += chunk.length;
            onProgress?.call((sent / fileSize).clamp(0.0, 1.0));
          }
        } finally {
          await raf.close();
        }
        await uploadReq.sink.close();

        final streamedResp = await responseFuture.timeout(uploadTimeout);
        final bodyText = await streamedResp.stream.bytesToString().timeout(startTimeout);

        if (streamedResp.statusCode == 200) {
          onProgress?.call(1.0);
          return const UploadResult(
            status: UploadStatus.succeeded,
            statusCode: 200,
            message: 'Uploaded to YouTube Music.',
          );
        }
        if (streamedResp.statusCode == 409) {
          return const UploadResult(
            status: UploadStatus.skippedDuplicate,
            statusCode: 409,
            message: 'Already uploaded to YouTube Music (HTTP 409).',
          );
        }
        if (streamedResp.statusCode == 401 || streamedResp.statusCode == 403) {
          return UploadResult(
            status: UploadStatus.pausedAuth,
            statusCode: streamedResp.statusCode,
            message: 'Browser session expired (${streamedResp.statusCode}).',
          );
        }
        if (_isRetryable(streamedResp.statusCode) && attempt < maxRetries) {
          await Future<void>.delayed(_retryDelay(streamedResp.headers, attempt));
          continue;
        }
        return UploadResult(
          status: UploadStatus.failed,
          statusCode: streamedResp.statusCode,
          message: 'Upload failed (${streamedResp.statusCode}): $bodyText',
        );
      } catch (e) {
        if (attempt >= maxRetries) {
          return UploadResult(
            status: UploadStatus.failed,
            message: 'Network error: $e',
          );
        }
        await Future<void>.delayed(_retryDelay(const {}, attempt));
      }
    }

    return const UploadResult(status: UploadStatus.failed, message: 'Max retries exceeded.');
  }

  Map<String, String> _baseHeaders(YtmBrowserAuth auth, String sapisid) {
    final headers = <String, String>{
      'authorization': HashUtils.buildSapisidHash(sapisid: sapisid, origin: auth.origin),
      'cookie': auth.cookie,
      'origin': auth.origin,
      'user-agent': auth.userAgent,
      'x-goog-authuser': auth.authUser,
      'accept': '*/*',
    };
    if (auth.visitorId.isNotEmpty) {
      headers['x-goog-visitor-id'] = auth.visitorId;
    }
    return headers;
  }

  static bool _isRetryable(int code) =>
      code == 408 || code == 429 || code == 502 || code == 503 || code == 504;

  Duration _retryDelay(Map<String, String> headers, int attempt) {
    final retryAfter = _headerIgnoreCase(headers, 'retry-after');
    if (retryAfter != null) {
      final seconds = int.tryParse(retryAfter.trim());
      if (seconds != null && seconds > 0) {
        return Duration(seconds: seconds.clamp(1, 60));
      }
    }
    // Exponential backoff (5s, 10s, 20s, 40s, 60s...) + jitter to prevent
    // parallel workers from re-colliding on Google 503 bursts.
    final shift = (attempt - 1).clamp(0, 6);
    final expMs = (baseRetryDelay.inMilliseconds * (1 << shift)).clamp(0, 60000);
    final jitterMs = baseRetryDelay.inMilliseconds >= 1000 ? _jitterRng.nextInt(3000) : 0;
    return Duration(milliseconds: expMs + jitterMs);
  }

  static String? _headerIgnoreCase(Map<String, String> headers, String target) {
    final lower = target.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }
}
