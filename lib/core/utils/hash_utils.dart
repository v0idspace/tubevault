import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

/// Cryptographic helpers for YouTube Music SAPISIDHASH and file deduplication.
class HashUtils {
  HashUtils._();

  /// Computes YouTube Music's browser `Authorization: SAPISIDHASH ...` header.
  /// Matches `ytmusicapi.helpers.get_authorization()`.
  static String buildSapisidHash({
    required String sapisid,
    String origin = 'https://music.youtube.com',
    int? timestampSeconds,
  }) {
    final ts = timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final payload = utf8.encode('$ts $sapisid $origin');
    final digest = sha1.convert(payload).toString();
    return 'SAPISIDHASH ${ts}_$digest';
  }

  /// Extracts `__Secure-3PAPISID` (falling back to `SAPISID`) from a raw Cookie header.
  static String extractSapisidFromCookie(String rawCookie) {
    String? secure3p;
    String? fallback;
    for (final entry in rawCookie.replaceAll('"', '').split(';')) {
      final idx = entry.indexOf('=');
      if (idx <= 0) continue;
      final key = entry.substring(0, idx).trim();
      final value = entry.substring(idx + 1).trim();
      if (key == '__Secure-3PAPISID' && value.isNotEmpty) {
        secure3p = value;
      } else if (key == 'SAPISID' && value.isNotEmpty) {
        fallback = value;
      }
    }
    if (secure3p != null) return secure3p;
    if (fallback != null) return fallback;
    throw const FormatException(
      'Cookie is missing required value __Secure-3PAPISID (make sure you are logged in to music.youtube.com).',
    );
  }

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// Streams a file to compute its SHA-256 without loading the entire file into RAM.
  static Future<String> sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
