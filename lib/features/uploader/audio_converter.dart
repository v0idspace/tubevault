import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Converts unsupported audio formats (e.g., `.wav`, `.aiff`, `.aac`, `.opus`, `.amr`)
/// into YT Music-compatible **320 kbps AAC-LC `.m4a`**.
///
/// - **Android:** Uses native hardware-accelerated `MediaCodec` + `MediaMuxer` via
///   MethodChannel (zero APK bloat!).
/// - **Windows / Linux:** Uses `ffmpeg` CLI if available on `PATH`.
class AudioConverterService {
  AudioConverterService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('dev.voidspace.tubevault/audio_converter');

  final MethodChannel _channel;

  static const int defaultBitrateKbps = 320;

  /// Extensions we recognize as convertible input audio formats.
  static const Set<String> convertibleExtensions = {
    'wav',
    'aiff',
    'aif',
    'aac',
    'amr',
    'opus',
    '3gp',
    'mka',
    'caf',
  };

  static bool isConvertibleFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
    return convertibleExtensions.contains(ext);
  }

  Future<bool> isAvailable() async {
    if (Platform.isAndroid) {
      try {
        return (await _channel.invokeMethod<bool>('isAvailable')) ?? false;
      } catch (_) {
        return false;
      }
    }
    try {
      final res = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        ['ffmpeg'],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Converts [inputFile] into a temporary `.m4a` file at [bitrateKbps] kbps.
  /// Caller is responsible for deleting the returned temporary file after upload.
  Future<File> convertToM4a({
    required File inputFile,
    int bitrateKbps = defaultBitrateKbps,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final stem = p.basenameWithoutExtension(inputFile.path);
    final safeStem = stem.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    // Put converted file inside a unique subfolder so the filename itself has no timestamp suffix.
    final jobDir = Directory(p.join(tmpDir.path, 'conv_${DateTime.now().microsecondsSinceEpoch}'));
    await jobDir.create(recursive: true);
    final outPath = p.join(jobDir.path, '$safeStem.m4a');

    try {
      if (Platform.isAndroid) {
        final result = await _channel.invokeMethod<String>('convertToM4a', {
          'inputPath': inputFile.path,
          'outputPath': outPath,
          'bitrateBps': bitrateKbps * 1000,
        });
        if (result == null || result.isEmpty) {
          throw StateError('Android audio converter returned empty output path.');
        }
        return File(result);
      }

      // Windows / Linux via ffmpeg
      final proc = await Process.run('ffmpeg', [
        '-y',
        '-i',
        inputFile.path,
        '-vn',
        '-c:a',
        'aac',
        '-b:a',
        '${bitrateKbps}k',
        '-movflags',
        '+faststart',
        outPath,
      ]);
      if (proc.exitCode != 0) {
        final err = proc.stderr.toString().trim();
        throw StateError(
          err.isNotEmpty
              ? 'FFmpeg conversion failed: $err'
              : 'FFmpeg not found. Install FFmpeg to auto-convert on desktop.',
        );
      }
      return File(outPath);
    } catch (_) {
      try {
        if (await jobDir.exists()) await jobDir.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }
}
