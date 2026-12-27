import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tubevault/core/utils/formatters.dart';
import 'package:tubevault/core/utils/hash_utils.dart';
import 'package:tubevault/core/utils/header_parser.dart';

void main() {
  group('HashUtils', () {
    test('builds deterministic SAPISIDHASH matching ytmusicapi algorithm', () {
      final header = HashUtils.buildSapisidHash(
        sapisid: 'TEST_SAPISID_123',
        origin: 'https://music.youtube.com',
        timestampSeconds: 1700000000,
      );
      expect(header, startsWith('SAPISIDHASH 1700000000_'));
      expect(header.split('_')[1].length, 40); // SHA-1 hex digest
    });

    test('extracts __Secure-3PAPISID preferring it over SAPISID', () {
      final val = HashUtils.extractSapisidFromCookie(
        'SID=abc; SAPISID=fallback; __Secure-3PAPISID=preferred_val; OTHER=1',
      );
      expect(val, 'preferred_val');
    });

    test('falls back to SAPISID when __Secure-3PAPISID absent', () {
      final val = HashUtils.extractSapisidFromCookie('SID=abc; SAPISID=only_this');
      expect(val, 'only_this');
    });

    test('throws FormatException when cookie lacks SAPISID', () {
      expect(
        () => HashUtils.extractSapisidFromCookie('SID=abc; HSID=xyz'),
        throwsFormatException,
      );
    });
  });

  group('HeaderParser', () {
    test('parses raw Firefox/Chrome single-line headers', () {
      const raw = '''
:authority: music.youtube.com
cookie: SID=1; __Secure-3PAPISID=abc123; APISID=2
x-goog-authuser: 2
origin: https://music.youtube.com
''';
      final auth = HeaderParser.parse(raw);
      expect(auth.authUser, '2');
      expect(auth.cookie, contains('__Secure-3PAPISID=abc123'));
      expect(auth.origin, 'https://music.youtube.com');
    });

    test('parses Chrome multi-line colon headers', () {
      const raw = '''
cookie:
SID=1; __Secure-3PAPISID=multiline999
x-goog-authuser:
1
origin:
https://music.youtube.com
''';
      final auth = HeaderParser.parse(raw);
      expect(auth.authUser, '1');
      expect(auth.cookie, contains('multiline999'));
    });

    test('parses bash Copy as cURL with -b cookie flag', () {
      const curl = '''
curl 'https://music.youtube.com/youtubei/v1/browse?alt=json' \\
  -H 'x-goog-authuser: 3' \\
  -H 'origin: https://music.youtube.com' \\
  -b 'SID=a; __Secure-3PAPISID=curl_tok'
''';
      final auth = HeaderParser.parse(curl);
      expect(auth.authUser, '3');
      expect(auth.cookie, contains('curl_tok'));
    });

    test('parses browser.json', () {
      final jsonStr = jsonEncode({
        'cookie': 'SID=a; __Secure-3PAPISID=json_tok',
        'x-goog-authuser': '0',
      });
      final auth = HeaderParser.parse(jsonStr);
      expect(auth.cookie, contains('json_tok'));
      expect(auth.authUser, '0');
    });
  });

  group('Formatters', () {
    test('parses ISO 8601 YouTube durations', () {
      expect(Formatters.parseIsoDuration('PT3M45S'), 225);
      expect(Formatters.parseIsoDuration('PT1H2M3S'), 3723);
      expect(Formatters.parseIsoDuration('P1DT2H3M4S'), 93784);
      expect(Formatters.durationFromSeconds(225), '3:45');
      expect(Formatters.durationFromSeconds(3723), '1:02:03');
    });
  });
}
