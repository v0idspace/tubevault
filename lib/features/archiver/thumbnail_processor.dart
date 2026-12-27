import 'dart:isolate';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Top-level helper so `Isolate.run` cannot capture `ThumbnailProcessor._client`.
Future<ThumbnailAsset?> processThumbnailInBackground(Uint8List rawBytes) =>
    Isolate.run(() => _decodeAndResizeThumbnail(rawBytes));

ThumbnailAsset? _decodeAndResizeThumbnail(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) return null;

  // Ignore YouTube's grey 120×90 "missing thumbnail" placeholder.
  if (decoded.width <= 120 && decoded.height <= 90) {
    return null;
  }

  img.Image resized = decoded;
  if (decoded.width > ThumbnailProcessor.targetWidth ||
      decoded.height > ThumbnailProcessor.targetHeight) {
    final scaleW = ThumbnailProcessor.targetWidth / decoded.width;
    final scaleH = ThumbnailProcessor.targetHeight / decoded.height;
    final scale = scaleW < scaleH ? scaleW : scaleH;
    resized = img.copyResize(
      decoded,
      width: (decoded.width * scale).round(),
      height: (decoded.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }

  final encoded = Uint8List.fromList(img.encodeJpg(resized, quality: ThumbnailProcessor.jpegQuality));
  final hash = HashUtils.sha256Hex(encoded);
  return ThumbnailAsset(
    bytes: encoded,
    width: resized.width,
    height: resized.height,
    sha256: hash,
    contentType: 'image/jpeg',
  );
}

/// Downloads a YouTube thumbnail and normalizes it to 640×480 (480p) JPEG on a
/// background isolate so the UI stays 60fps and `.tvault.zip` stays compact.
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
        final resp = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200 || resp.bodyBytes.length < 1500) {
          continue;
        }
        final asset = await processThumbnailInBackground(resp.bodyBytes);
        if (asset != null) return asset;
      } catch (_) {
        // Try next candidate resolution.
      }
    }
    return null;
  }
}
