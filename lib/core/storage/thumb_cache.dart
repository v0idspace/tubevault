import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Disk cache for archived 640×480 thumbnail images (`<thumbsDir>/<videoId>_<sha12>.jpg`).
class ThumbCache {
  ThumbCache({this.overrideDirPath});

  /// Optional explicit directory path for automated unit tests.
  final String? overrideDirPath;

  Directory? _dir;

  Future<Directory> ensureDir() async {
    if (_dir != null) return _dir!;
    final dir = overrideDirPath != null
        ? Directory(overrideDirPath!)
        : Directory(p.join((await getApplicationSupportDirectory()).path, 'thumbs'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _dir = dir;
    return dir;
  }

  static String entryFileName(String videoId, String sha256) {
    final shortHash = sha256.length > 12 ? sha256.substring(0, 12) : sha256;
    final safeId = videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${safeId}_$shortHash.jpg';
  }

  Future<File> _fileFor(String videoId, String sha256) async {
    final dir = await ensureDir();
    return File(p.join(dir.path, entryFileName(videoId, sha256)));
  }

  Future<Uint8List?> read(String videoId, String sha256) async {
    if (sha256.isEmpty) return null;
    final file = await _fileFor(videoId, sha256);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<File?> fileIfExists(String videoId, String sha256) async {
    if (sha256.isEmpty) return null;
    final file = await _fileFor(videoId, sha256);
    return await file.exists() ? file : null;
  }

  Future<void> write(String videoId, String sha256, Uint8List bytes) async {
    if (sha256.isEmpty || bytes.isEmpty) return;
    final file = await _fileFor(videoId, sha256);
    await file.writeAsBytes(bytes, flush: true);
  }

  Future<int> totalSizeBytes() async {
    final dir = await ensureDir();
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }
}
