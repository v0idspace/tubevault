import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';
import 'local_db.dart';
import 'thumb_cache.dart';

const String archiveFileName = 'tubevault-archive.tvault.zip';

// Hard extraction safety limits (blocks zip-slip & decompression bombs).
const int _maxArchiveEntries = 100000;
const int _maxDataJsonBytes = 200 * 1024 * 1024;
const int _maxThumbBytes = 1024 * 1024;
const int _maxTotalUncompressedBytes = 2 * 1024 * 1024 * 1024;

bool _isSafeZipPath(String rawName) {
  if (rawName.isEmpty) return false;
  final normalized = rawName.replaceAll('\\', '/');
  if (normalized.startsWith('/') || normalized.startsWith('~')) return false;
  if (RegExp(r'^[a-zA-Z]:').hasMatch(normalized)) return false;
  final segments = normalized.split('/');
  if (segments.any((s) => s == '..')) return false;
  return true;
}

/// Top-level helper for streaming archive creation inside `Isolate.run` (zero `Ref`/`this` capture!).
///
/// Writes `*.tmp`, re-opens & verifies `manifest.json` + `data.json` + entry counts,
/// and only then atomically replaces [outputZipPath].
Future<ArchiveManifest> buildArchiveZipInBackground({
  required String outputZipPath,
  required String tempWorkDir,
  required String thumbsDirPath,
  required String appVersion,
  required List<PlaylistSnapshot> playlists,
  required List<VideoSnapshot> videos,
  required List<Map<String, Object?>> uploadHistory,
}) =>
    Isolate.run(() async {
      final workDir = Directory(tempWorkDir);
      await workDir.create(recursive: true);
      final outFile = File(outputZipPath);
      await outFile.parent.create(recursive: true);
      final tmpZip = File('$outputZipPath.tmp');
      final dataJsonFile = File(p.join(tempWorkDir, 'data.json'));
      final manifestJsonFile = File(p.join(tempWorkDir, 'manifest.json'));

      try {
        // 1. Collect unique thumbnails that exist on disk.
        final thumbNames = <String>{};
        final thumbFiles = <({String entryName, File file})>[];
        var missingThumbs = 0;
        for (final v in videos) {
          if (!v.hasThumbnail) continue;
          final entryName = ThumbCache.entryFileName(v.videoId, v.thumbnailSha256);
          if (!thumbNames.add(entryName)) continue;
          final file = File(p.join(thumbsDirPath, entryName));
          if (await file.exists()) {
            thumbFiles.add((entryName: entryName, file: file));
          } else {
            missingThumbs++;
          }
        }

        // 2. Strip device-local `file_path` from upload_history before exporting.
        final sanitizedUploads = [
          for (final u in uploadHistory)
            {
              'sha256': u['sha256'],
              'file_name': u['file_name'],
              'size_bytes': u['size_bytes'],
              'uploaded_at': u['uploaded_at'],
              'status': u['status'],
            },
        ];

        final semanticHash = LocalDb.computeSemanticHashFromData(
          playlists: playlists,
          videos: videos,
          uploadHistory: sanitizedUploads,
        );

        final manifest = ArchiveManifest(
          schemaVersion: ArchiveManifest.currentSchemaVersion,
          appVersion: appVersion,
          semanticHash: semanticHash,
          exportedAt: DateTime.now().toUtc(),
          playlistCount: playlists.length,
          videoCount: videos.length,
          thumbCount: thumbFiles.length,
          missingThumbCount: missingThumbs,
        );

        await manifestJsonFile.writeAsString(jsonEncode(manifest.toJson()), flush: true);
        await dataJsonFile.writeAsString(
          jsonEncode({
            'playlists': [for (final pl in playlists) pl.toDbMap()],
            'videos': [for (final v in videos) v.toDbMap()],
            'uploadHistory': sanitizedUploads,
          }),
          flush: true,
        );

        // 3. Stream straight to disk (`ZipFileEncoder.store` for JPEGs keeps RAM < 10 MB!).
        if (await tmpZip.exists()) await tmpZip.delete();
        final encoder = ZipFileEncoder();
        encoder.create(tmpZip.path, level: ZipFileEncoder.gzip);
        try {
          await encoder.addFile(manifestJsonFile, 'manifest.json', ZipFileEncoder.gzip);
          await encoder.addFile(dataJsonFile, 'data.json', ZipFileEncoder.gzip);
          for (final tf in thumbFiles) {
            await encoder.addFile(tf.file, 'thumbs/${tf.entryName}', ZipFileEncoder.store);
          }
        } finally {
          await encoder.close();
        }

        // 4. Post-write integrity verification before atomic rename.
        final verified = await _preflightValidateZip(tmpZip.path);
        if (verified.playlistCount != manifest.playlistCount ||
            verified.videoCount != manifest.videoCount ||
            verified.semanticHash != manifest.semanticHash) {
          throw StateError('Archive post-write verification mismatch.');
        }

        if (await outFile.exists()) await outFile.delete();
        await tmpZip.rename(outFile.path);
        return manifest;
      } finally {
        try {
          if (await tmpZip.exists()) await tmpZip.delete();
        } catch (_) {}
        try {
          if (await workDir.exists()) await workDir.delete(recursive: true);
        } catch (_) {}
      }
    });

class ValidatedArchivePayload {
  const ValidatedArchivePayload({
    required this.manifest,
    required this.playlists,
    required this.videos,
    required this.uploadHistory,
    required this.extractedThumbPaths,
  });

  final ArchiveManifest manifest;
  final List<PlaylistSnapshot> playlists;
  final List<VideoSnapshot> videos;
  final List<Map<String, Object?>> uploadHistory;
  final Map<String, String> extractedThumbPaths;
}

/// Top-level helper: runs strict dry-run pre-flight checks BEFORE extracting or touching SQLite!
Future<ValidatedArchivePayload> preflightAndExtractArchiveInBackground({
  required String zipPath,
  required String extractDirPath,
}) =>
    Isolate.run(() async {
      final manifest = await _preflightValidateZip(zipPath);
      final extractDir = Directory(extractDirPath);
      if (await extractDir.exists()) await extractDir.delete(recursive: true);
      await extractDir.create(recursive: true);

      final thumbsOut = Directory(p.join(extractDirPath, 'thumbs'));
      await thumbsOut.create(recursive: true);

      final extractedThumbs = <String, String>{};
      String? dataJsonPath;

      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input, verify: true);
        var actualWrittenTotal = 0;
        for (final entry in archive.files) {
          if (!entry.isFile || entry.isSymbolicLink) continue;
          final name = entry.name.replaceAll('\\', '/');
          if (!_isSafeZipPath(name)) {
            throw FormatException('Unsafe archive entry path: $name');
          }
          if (name == 'data.json') {
            dataJsonPath = p.join(extractDirPath, 'data.json');
            final out = OutputFileStream(dataJsonPath);
            try {
              entry.writeContent(out, freeMemory: true);
            } finally {
              await out.close();
            }
            final written = await File(dataJsonPath).length();
            if (written > _maxDataJsonBytes) {
              throw const FormatException('Extracted data.json exceeds size limit (200 MB).');
            }
            actualWrittenTotal += written;
          } else if (name.startsWith('thumbs/') && name.endsWith('.jpg')) {
            final base = p.basename(name);
            if (!_isSafeZipPath(base)) {
              throw FormatException('Unsafe thumbnail name: $base');
            }
            final destPath = p.join(thumbsOut.path, base);
            final out = OutputFileStream(destPath);
            try {
              entry.writeContent(out, freeMemory: true);
            } finally {
              await out.close();
            }
            final written = await File(destPath).length();
            if (written > _maxThumbBytes) {
              throw FormatException('Extracted thumbnail exceeds 1 MB limit: $base');
            }
            actualWrittenTotal += written;
            extractedThumbs[base] = destPath;
          }
          if (actualWrittenTotal > _maxTotalUncompressedBytes) {
            throw const FormatException('Extracted archive exceeds size limit (2 GB).');
          }
        }
      } finally {
        await input.close();
      }

      if (dataJsonPath == null || !await File(dataJsonPath).exists()) {
        throw const FormatException('Archive is missing data.json.');
      }

      final rawData = jsonDecode(await File(dataJsonPath).readAsString());
      if (rawData is! Map<String, Object?>) {
        throw const FormatException('data.json has unexpected JSON structure.');
      }

      final playlists = [
        for (final raw in (rawData['playlists'] as List<Object?>? ?? const []))
          PlaylistSnapshot.fromDbMap(Map<String, Object?>.from(raw as Map)),
      ];
      final videos = [
        for (final raw in (rawData['videos'] as List<Object?>? ?? const []))
          VideoSnapshot.fromDbMap(Map<String, Object?>.from(raw as Map)),
      ];
      final uploads = [
        for (final raw in (rawData['uploadHistory'] as List<Object?>? ?? const []))
          Map<String, Object?>.from(raw as Map),
      ];

      if (playlists.length != manifest.playlistCount || videos.length != manifest.videoCount) {
        throw const FormatException('Archive entry counts do not match manifest.json.');
      }

      return ValidatedArchivePayload(
        manifest: manifest,
        playlists: playlists,
        videos: videos,
        uploadHistory: uploads,
        extractedThumbPaths: extractedThumbs,
      );
    });

Future<ArchiveManifest> _preflightValidateZip(String zipPath) async {
  final file = File(zipPath);
  if (!await file.exists()) {
    throw const FormatException('Archive file does not exist.');
  }
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input, verify: true);
    if (archive.files.length > _maxArchiveEntries) {
      throw const FormatException('Archive exceeds maximum allowed entry count.');
    }

    var totalBytes = 0;
    var hasDataJson = false;
    ArchiveFile? manifestEntry;

    for (final entry in archive.files) {
      if (entry.isSymbolicLink) {
        throw const FormatException('Archive contains disallowed symbolic link.');
      }
      final name = entry.name.replaceAll('\\', '/');
      if (!_isSafeZipPath(name)) {
        throw FormatException('Archive contains unsafe path: $name');
      }
      if (!entry.isFile) continue;

      final size = entry.size;
      if (size < 0) {
        throw const FormatException('Archive contains invalid entry size.');
      }
      totalBytes += size;
      if (totalBytes > _maxTotalUncompressedBytes) {
        throw const FormatException('Archive exceeds maximum uncompressed size limit (2 GB).');
      }
      if (name == 'manifest.json') {
        if (size > 1024 * 1024) {
          throw const FormatException('manifest.json exceeds size limit.');
        }
        manifestEntry = entry;
      } else if (name == 'data.json') {
        if (size > _maxDataJsonBytes) {
          throw const FormatException('data.json exceeds size limit (200 MB).');
        }
        hasDataJson = true;
      } else if (name.startsWith('thumbs/')) {
        if (size > _maxThumbBytes) {
          throw FormatException('Thumbnail exceeds 1 MB limit: $name');
        }
      }
    }

    if (manifestEntry == null) {
      throw const FormatException('Archive is missing manifest.json.');
    }
    if (!hasDataJson) {
      throw const FormatException('Archive is missing data.json.');
    }

    final manifestBytes = manifestEntry.content;
    final decoded = jsonDecode(utf8.decode(manifestBytes));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Invalid manifest.json structure.');
    }
    return ArchiveManifest.fromJson(decoded);
  } finally {
    await input.close();
  }
}

/// Manages building, storing (`Downloads/TubeVault/tubevault-archive.tvault.zip`),
/// sharing, and non-destructively importing portable TubeVault archives.
class ArchiveService {
  ArchiveService({
    required this.localDb,
    required this.thumbCache,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('dev.voidspace.tubevault/archive');

  final LocalDb localDb;
  final ThumbCache thumbCache;
  final MethodChannel _channel;

  static const String appVersion = '2.0.0';

  /// Builds `tubevault-archive.tvault.zip` into a working file, verifies it,
  /// and publishes it atomically to `Downloads/TubeVault/tubevault-archive.tvault.zip`.
  Future<({ArchiveManifest manifest, String path, String uri, int sizeBytes, File localCopy})>
      exportRollingArchive({String? explicitOutputPath}) async {
    final thumbsDir = await thumbCache.ensureDir();
    final playlists = await localDb.getPlaylists();
    final videos = await localDb.getAllVideos();
    final uploads = await localDb.getAllUploadHistoryForExport();

    final baseDir = explicitOutputPath != null
        ? Directory(p.dirname(explicitOutputPath))
        : await getApplicationSupportDirectory();
    await baseDir.create(recursive: true);

    final workDir = p.join(baseDir.path, 'archive_work_${DateTime.now().microsecondsSinceEpoch}');
    final stagedZipPath = explicitOutputPath ?? p.join(baseDir.path, archiveFileName);

    final manifest = await buildArchiveZipInBackground(
      outputZipPath: stagedZipPath,
      tempWorkDir: workDir,
      thumbsDirPath: thumbsDir.path,
      appVersion: appVersion,
      playlists: playlists,
      videos: videos,
      uploadHistory: uploads,
    );

    final stagedFile = File(stagedZipPath);
    final sizeBytes = await stagedFile.length();

    if (explicitOutputPath != null) {
      return (
        manifest: manifest,
        path: explicitOutputPath,
        uri: '',
        sizeBytes: sizeBytes,
        localCopy: stagedFile,
      );
    }

    if (Platform.isAndroid) {
      final res = await _channel.invokeMapMethod<String, Object?>('writeDownloadsArchive', {
        'sourcePath': stagedZipPath,
        'fileName': archiveFileName,
      });
      final uri = (res?['uri'] as String?) ?? '';
      final displayPath = (res?['path'] as String?) ?? 'Download/TubeVault/$archiveFileName';
      return (
        manifest: manifest,
        path: displayPath,
        uri: uri,
        sizeBytes: sizeBytes,
        localCopy: stagedFile,
      );
    }

    // Windows / desktop: copy atomically into `<Downloads>\TubeVault\tubevault-archive.tvault.zip`.
    final dlBase = (await getDownloadsDirectory()) ?? (await getApplicationDocumentsDirectory());
    final outDir = Directory(p.join(dlBase.path, 'TubeVault'));
    await outDir.create(recursive: true);
    final finalPath = p.join(outDir.path, archiveFileName);
    final tmpPath = '$finalPath.tmp';
    await stagedFile.copy(tmpPath);
    final finalFile = File(finalPath);
    if (await finalFile.exists()) await finalFile.delete();
    await File(tmpPath).rename(finalPath);
    return (
      manifest: manifest,
      path: finalPath,
      uri: '',
      sizeBytes: sizeBytes,
      localCopy: finalFile,
    );
  }

  /// Validates and non-destructively merges a `.tvault.zip` archive into local SQLite + `thumbs/`.
  Future<({ArchiveManifest manifest, int playlists, int videos, int thumbsCopied})>
      importAndMergeArchive(String zipPath, {String? overrideTempDirPath}) async {
    final thumbsDir = await thumbCache.ensureDir();
    final tmpBase = overrideTempDirPath != null
        ? Directory(overrideTempDirPath)
        : await getTemporaryDirectory();
    final extractDir = p.join(tmpBase.path, 'tvault_import_${DateTime.now().microsecondsSinceEpoch}');

    try {
      final payload = await preflightAndExtractArchiveInBackground(
        zipPath: zipPath,
        extractDirPath: extractDir,
      );

      // Copy only missing thumbnail JPEGs before merging DB rows.
      var copied = 0;
      for (final entry in payload.extractedThumbPaths.entries) {
        final dest = File(p.join(thumbsDir.path, entry.key));
        if (!await dest.exists()) {
          await File(entry.value).copy(dest.path);
          copied++;
        }
      }

      final merged = await localDb.importMerge(
        playlists: payload.playlists,
        videos: payload.videos,
        uploadHistory: payload.uploadHistory,
      );
      return (
        manifest: payload.manifest,
        playlists: merged.mergedPlaylists,
        videos: merged.mergedVideos,
        thumbsCopied: copied,
      );
    } finally {
      try {
        final dir = Directory(extractDir);
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> shareArchive({required String pathOrUri}) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<bool>('shareFile', {
        'pathOrUri': pathOrUri,
        'mimeType': 'application/zip',
      });
      return;
    }
    if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,', pathOrUri]);
    }
  }

  Future<File?> getStagedLocalZipFile() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, archiveFileName));
    return await file.exists() ? file : null;
  }
}
