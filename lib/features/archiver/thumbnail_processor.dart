import 'dart:isolate';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Downloads a YouTube thumbnail and normalizes it to 640×480 (480p) JPEG on a
/// background isolate so the UI stays 60fps and Firestore stays under 1 GiB Spark tier.
class ThumbnailProcessor {
  ThumbnailProcessor({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const int targetWidth = 640;
  static const int targetHeight = 480;
  static const int jpegQuality = 78;

  Future<ThumbnailAsset?> fetchAndCompress({
    required String videoId,
    List<String> candidateUrls = const [],
  }) async {
    final urls = <String>[
      ...candidateUrls,
      'https://i.ytimg.com/vi/$videoId/sddefault.jpg',
      'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
      'https://i.ytimg.com/vi/$videoId/mqdefault.jpg',
    ];

    final tried = <String>{};
    for (final url in urls) {
      if (url.isEmpty || !tried.add(url)) continue;
      try {
        final resp = await _client
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200 || resp.bodyBytes.length < 1500) {
          continue; // Skip 404 or tiny placeholder
        }
        final asset = await Isolate.run(() => _processInIsolate(resp.bodyBytes));
        if (asset != null) return asset;
      } catch (_) {
        // Try next candidate resolution
      }
    }
    return null;
  }

  static ThumbnailAsset? _processInIsolate(Uint8List rawBytes) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    // Ignore YouTube's grey 120×90 "missing thumbnail" placeholder.
    if (decoded.width <= 120 && decoded.height <= 90) {
      return null;
    }

    img.Image resized = decoded;
    if (decoded.width > targetWidth || decoded.height > targetHeight) {
      // Fit cleanly inside 640×480 preserving aspect ratio (no stretching).
      final scaleW = targetWidth / decoded.width;
      final scaleH = targetHeight / decoded.height;
      final scale = scaleW < scaleH ? scaleW : scaleH;
      resized = img.copyResize(
        decoded,
        width: (decoded.width * scale).round(),
        height: (decoded.height * scale).round(),
        interpolation: img.Interpolation.average,
      );
    }

    final encoded = Uint8List.fromList(img.encodeJpg(resized, quality: jpegQuality));
    final hash = HashUtils.sha256Hex(encoded);
    return ThumbnailAsset(
      bytes: encoded,
      width: resized.width,
      height: resized.height,
      sha256: hash,
      contentType: 'image/jpeg',
    );
  }
}
