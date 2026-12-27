import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:tubevault/core/models/models.dart';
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

    test('builds combined SAPISIDHASH/1P/3P using each distinct cookie value', () {
      final headers = HashUtils.buildGoogleAuthHeaders(
        cookie:
            'SAPISID=std_tok; __Secure-1PAPISID=onep_tok; __Secure-3PAPISID=threep_tok',
        origin: 'https://drive.google.com',
        userAgent: 'TestUA/1.0',
        authUser: '2',
        visitorId: 'VIS_1',
        include1P3P: true,
        jsonContentType: true,
      );
      final auth = headers['authorization']!;
      expect(auth, contains('SAPISIDHASH '));
      expect(auth, contains('SAPISID1PHASH '));
      expect(auth, contains('SAPISID3PHASH '));
      final matches = RegExp(r'_([0-9a-f]{40})').allMatches(auth).map((m) => m.group(1)).toSet();
      expect(matches.length, 3); // all 3 digests MUST differ!
      expect(headers['origin'], 'https://drive.google.com');
      expect(headers['referer'], 'https://drive.google.com/');
      expect(headers['x-goog-authuser'], '2');
      expect(headers['x-goog-visitor-id'], 'VIS_1');
      expect(headers['content-type'], 'application/json');
    });

    test('extracts __Secure-3PAPISID preferring it over SAPISID and __Secure-1PAPISID', () {
      final val = HashUtils.extractSapisidFromCookie(
        'SID=abc; SAPISID=fallback; __Secure-1PAPISID=onep; __Secure-3PAPISID=preferred_val; OTHER=1',
      );
      expect(val, 'preferred_val');
    });

    test('falls back to SAPISID then __Secure-1PAPISID', () {
      expect(
        HashUtils.extractSapisidFromCookie('SID=abc; SAPISID=only_this'),
        'only_this',
      );
      expect(
        HashUtils.extractSapisidFromCookie('SID=abc; __Secure-1PAPISID=onep_only'),
        'onep_only',
      );
    });

    test('throws FormatException when cookie lacks SAPISID', () {
      expect(
        () => HashUtils.extractSapisidFromCookie('SID=abc; HSID=xyz'),
        throwsFormatException,
      );
    });
  });

  group('GoogleBrowserSession migration', () {
    test('reads legacy v1 YtmBrowserAuth JSON seamlessly', () {
      final legacy = GoogleBrowserSession.fromJson({
        'cookie': 'SID=1; __Secure-3PAPISID=legacy_tok',
        'authUser': '3',
        'visitorId': 'v1_vis',
      });
      expect(legacy.musicCookie, contains('legacy_tok'));
      expect(legacy.effectiveYoutubeCookie, contains('legacy_tok'));
      expect(legacy.ytmAuthUser, '3');
      expect(legacy.driveAuthUser, '0');
      expect(legacy.hasMusic, isTrue);
      expect(legacy.hasYoutube, isTrue);
      expect(legacy.hasDrive, isFalse);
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
      final session = HeaderParser.parse(raw);
      expect(session.ytmAuthUser, '2');
      expect(session.musicCookie, contains('__Secure-3PAPISID=abc123'));
      expect(session.origin, 'https://music.youtube.com');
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
      final session = HeaderParser.parse(raw);
      expect(session.ytmAuthUser, '1');
      expect(session.musicCookie, contains('multiline999'));
    });

    test('parses bash Copy as cURL with -b cookie flag', () {
      const curl = '''
curl 'https://music.youtube.com/youtubei/v1/browse?alt=json' \\
  -H 'x-goog-authuser: 3' \\
  -H 'origin: https://music.youtube.com' \\
  -b 'SID=a; __Secure-3PAPISID=curl_tok'
''';
      final session = HeaderParser.parse(curl);
      expect(session.ytmAuthUser, '3');
      expect(session.musicCookie, contains('curl_tok'));
    });

    test('parses browser.json and attaches Drive headers cleanly', () {
      final jsonStr = jsonEncode({
        'cookie': 'SID=a; __Secure-3PAPISID=json_tok',
        'x-goog-authuser': '0',
      });
      final session = HeaderParser.parse(jsonStr);
      expect(session.musicCookie, contains('json_tok'));
      expect(session.ytmAuthUser, '0');
      expect(session.hasDrive, isFalse);

      final withDrive = HeaderParser.attachDriveHeaders(
        session,
        'cookie: SID=d; __Secure-3PAPISID=drive_tok\nx-goog-authuser: 1\norigin: https://drive.google.com',
      );
      expect(withDrive.hasDrive, isTrue);
      expect(withDrive.driveCookie, contains('drive_tok'));
      expect(withDrive.driveAuthUser, '1');
      expect(withDrive.musicCookie, contains('json_tok'));
      expect(withDrive.ytmAuthUser, '0');
    });

    test('routes www.youtube.com origin into youtubeCookie', () {
      const raw = '''
cookie: SID=w; __Secure-3PAPISID=web_tok
origin: https://www.youtube.com
''';
      final session = HeaderParser.parse(raw);
      expect(session.youtubeCookie, contains('web_tok'));
      expect(session.effectiveYoutubeCookie, contains('web_tok'));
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
