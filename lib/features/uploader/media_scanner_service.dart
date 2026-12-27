import 'package:flutter/services.dart';

class DiscoveredAudioItem {
  const DiscoveredAudioItem({
    required this.uri,
    required this.fileName,
    required this.sizeBytes,
    this.relativeFolder = '',
    this.title = '',
    this.artist = '',
    this.album = '',
    this.filePath = '',
    this.durationMs = 0,
  });

  final String uri;
  final String fileName;
  final int sizeBytes;
  final String relativeFolder;
  final String title;
  final String artist;
  final String album;
  final String filePath;
  final int durationMs;

  static DiscoveredAudioItem fromMap(Map<Object?, Object?> m) => DiscoveredAudioItem(
        uri: (m['uri'] as String?) ?? '',
        fileName: (m['fileName'] as String?) ?? '',
        sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
        relativeFolder: (m['relativeFolder'] as String?) ?? '',
        title: (m['title'] as String?) ?? '',
        artist: (m['artist'] as String?) ?? '',
        album: (m['album'] as String?) ?? '',
        filePath: (m['filePath'] as String?) ?? '',
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
      );
}

/// Native Android bridge for:
/// - Recursive nested folder scanning via SAF (`ACTION_OPEN_DOCUMENT_TREE`)
/// - Full device music library scanning via `MediaStore.Audio.Media`
/// - On-demand `content://` URI staging to temp cache for streaming uploads
class MediaScannerService {
  MediaScannerService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('dev.voidspace.tubevault/media_scanner');

  final MethodChannel _channel;

  Future<List<DiscoveredAudioItem>?> pickAndScanFolder() async {
    final raw = await _channel.invokeListMethod<Object?>('pickAndScanFolder');
    if (raw == null) return null;
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(DiscoveredAudioItem.fromMap)
        .where((e) => e.uri.isNotEmpty)
        .toList();
  }

  Future<List<DiscoveredAudioItem>> scanMediaLibrary() async {
    final raw = await _channel.invokeListMethod<Object?>('scanMediaLibrary');
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(DiscoveredAudioItem.fromMap)
        .where((e) => e.uri.isNotEmpty)
        .toList();
  }

  Future<String> copyUriToTemp(String uri, String fileName) async {
    final path = await _channel.invokeMethod<String>('copyUriToTemp', {
      'uri': uri,
      'fileName': fileName,
    });
    if (path == null || path.isEmpty) {
      throw StateError('Failed to stage $fileName for upload.');
    }
    return path;
  }

  Future<String> sha256File(String filePath) async {
    final hash = await _channel.invokeMethod<String>('sha256File', {'path': filePath});
    if (hash == null || hash.isEmpty) {
      throw StateError('Failed to hash $filePath natively.');
    }
    return hash;
  }
}
