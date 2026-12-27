import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

/// Cryptographic & authorization helpers for Google web cookie sessions
/// (YouTube Music, YouTube InnerTube, and Google Drive web backend) + file hashing.
class HashUtils {
  HashUtils._();

  /// Extracts a single cookie value by exact name (case-sensitive).
  static String? extractCookieValue(String rawCookie, String name) {
    for (final entry in rawCookie.replaceAll('"', '').split(';')) {
      final idx = entry.indexOf('=');
      if (idx <= 0) continue;
      final key = entry.substring(0, idx).trim();
      if (key == name) {
        final value = entry.substring(idx + 1).trim();
        return value.isEmpty ? null : value;
      }
    }
    return null;
  }

  /// Computes Google's cookie `Authorization: SAPISIDHASH ...` header.
  /// Matches `ytmusicapi.helpers.get_authorization()`, and when [rawCookie] is
  /// supplied with [include1P3P], signs `SAPISIDHASH`, `SAPISID1PHASH`, and
  /// `SAPISID3PHASH` using their own respective cookies (`SAPISID`,
  /// `__Secure-1PAPISID`, `__Secure-3PAPISID`).
  static String buildSapisidHash({
    required String sapisid,
    String origin = 'https://music.youtube.com',
    int? timestampSeconds,
    bool include1P3P = false,
    String? rawCookie,
  }) {
    final ts = timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    String sign(String value) => sha1.convert(utf8.encode('$ts $value $origin')).toString();

    if (!include1P3P) return 'SAPISIDHASH ${ts}_${sign(sapisid)}';

    final parts = <String>[];
    final std = (rawCookie != null ? extractCookieValue(rawCookie, 'SAPISID') : null) ?? sapisid;
    final oneP = rawCookie != null ? extractCookieValue(rawCookie, '__Secure-1PAPISID') : null;
    final threeP = rawCookie != null ? extractCookieValue(rawCookie, '__Secure-3PAPISID') : null;

    parts.add('SAPISIDHASH ${ts}_${sign(std)}');
    if (oneP != null) {
      parts.add('SAPISID1PHASH ${ts}_${sign(oneP)}');
    } else if (rawCookie == null) {
      parts.add('SAPISID1PHASH ${ts}_${sign(sapisid)}');
    }
    if (threeP != null) {
      parts.add('SAPISID3PHASH ${ts}_${sign(threeP)}');
    } else if (rawCookie == null) {
      parts.add('SAPISID3PHASH ${ts}_${sign(sapisid)}');
    }
    return parts.join(' ');
  }

  /// Builds origin-matched auth headers shared by YT Music, YouTube InnerTube, and Drive clients.
  static Map<String, String> buildGoogleAuthHeaders({
    required String cookie,
    required String origin,
    required String userAgent,
    String authUser = '0',
    String visitorId = '',
    bool include1P3P = false,
    bool jsonContentType = false,
    String? sapisidOverride,
  }) {
    final sapisid = sapisidOverride ?? extractSapisidFromCookie(cookie);
    return {
      'authorization': buildSapisidHash(
        sapisid: sapisid,
        origin: origin,
        include1P3P: include1P3P,
        rawCookie: cookie,
      ),
      'cookie': cookie,
      'origin': origin,
      'referer': '$origin/',
      'user-agent': userAgent,
      'x-goog-authuser': authUser,
      if (visitorId.isNotEmpty) 'x-goog-visitor-id': visitorId,
      if (jsonContentType) 'content-type': 'application/json',
    };
  }

  /// Extracts `__Secure-3PAPISID` (falling back to `SAPISID`, then `__Secure-1PAPISID`).
  static String extractSapisidFromCookie(String rawCookie) {
    String? secure3p;
    String? secure1p;
    String? fallback;
    for (final entry in rawCookie.replaceAll('"', '').split(';')) {
      final idx = entry.indexOf('=');
      if (idx <= 0) continue;
      final key = entry.substring(0, idx).trim();
      final value = entry.substring(idx + 1).trim();
      if (value.isEmpty) continue;
      if (key == '__Secure-3PAPISID') {
        secure3p = value;
      } else if (key == '__Secure-1PAPISID') {
        secure1p = value;
      } else if (key == 'SAPISID') {
        fallback = value;
      }
    }
    if (secure3p != null) return secure3p;
    if (fallback != null) return fallback;
    if (secure1p != null) return secure1p;
    throw const FormatException(
      'Cookie is missing required SAPISID / __Secure-3PAPISID value (make sure you are signed in).',
    );
  }

  static String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

  /// Streams a file to compute its SHA-256 without loading the entire file into RAM.
  static Future<String> sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
