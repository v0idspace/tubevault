import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tubevault/core/models/models.dart';
import 'package:tubevault/features/archiver/drive_web_client.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('tubevault_drive_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  const session = GoogleBrowserSession(
    musicCookie: 'SID=m; __Secure-3PAPISID=tok',
    driveCookie:
        'SID=d; SAPISID=drv_std; __Secure-1PAPISID=drv_1p; __Secure-3PAPISID=drv_3p',
    driveAuthUser: '1',
  );

  final fakeKeyHtml = '"AIzaSy${'A' * 33}"';

  test('findOrCreateFolder creates folder when missing and returns existing id', () async {
    var created = false;
    final client = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.host == 'drive.google.com') {
          return http.Response(fakeKeyHtml, 200);
        }
        expect(req.headers['authorization'], contains('SAPISID1PHASH '));
        expect(req.headers['authorization'], contains('SAPISID3PHASH '));
        expect(req.headers['x-drive-first-party'], 'DriveWebUi');
        expect(req.headers['x-goog-authuser'], '1');
        if (req.method == 'GET' && req.url.path.endsWith('/files')) {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        if (req.method == 'POST' && req.url.path.endsWith('/files')) {
          created = true;
          final body = jsonDecode(req.body) as Map<String, Object?>;
          expect(body['title'], 'TubeVault');
          expect(body['mimeType'], 'application/vnd.google-apps.folder');
          return http.Response(jsonEncode({'id': 'folder_123', 'title': 'TubeVault'}), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    final id = await client.findOrCreateFolder(session);
    expect(id, 'folder_123');
    expect(created, isTrue);
  });

  test('findFileInFolder returns metadata when archive exists', () async {
    final client = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.url.host == 'drive.google.com') return http.Response(fakeKeyHtml, 200);
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'file_9',
                'title': 'tubevault-archive.tvault.zip',
                'fileSize': '12345',
                'modifiedDate': '2026-12-27T10:00:00.000Z',
                'md5Checksum': 'md5abc',
              }
            ]
          }),
          200,
        );
      }),
    );

    final info = await client.findFileInFolder(
      session,
      folderId: 'folder_123',
      fileName: 'tubevault-archive.tvault.zip',
    );
    expect(info, isNotNull);
    expect(info!.fileId, 'file_9');
    expect(info.sizeBytes, 12345);
    expect(info.modifiedTime, '2026-12-27T10:00:00.000Z');
  });

  test('uploadOrUpdateArchive supports create (POST) and overwrite (PUT) with 503 retry',
      () async {
    final file = File(p.join(tempDir.path, 'test.tvault.zip'));
    await file.writeAsBytes(List.generate(1024, (i) => i % 256));

    final methods = <String>[];
    var initAttempts = 0;
    final client = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient.streaming((req, bodyStream) async {
        if (req.url.host == 'drive.google.com') {
          return http.StreamedResponse(Stream.value(utf8.encode(fakeKeyHtml)), 200);
        }
        if (req.url.path.contains('/upload/drive/v2internal/files')) {
          methods.add(req.method);
          initAttempts++;
          if (initAttempts == 1) {
            return http.StreamedResponse(Stream.value(utf8.encode('transient')), 503);
          }
          return http.StreamedResponse(
            const Stream.empty(),
            200,
            headers: {'location': 'https://clients6.google.com/upload/session/1'},
          );
        }
        final uploaded = await bodyStream.fold<List<int>>([], (acc, c) => acc..addAll(c));
        expect(uploaded.length, 1024);
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'id': 'drive_zip_1',
            'title': 'tubevault-archive.tvault.zip',
            'fileSize': '1024',
            'modifiedDate': '2026-12-28T00:00:00.000Z',
          }))),
          200,
        );
      }),
    );

    final created = await client.uploadOrUpdateArchive(
      session,
      file: file,
      folderId: 'folder_1',
      fileName: 'tubevault-archive.tvault.zip',
    );
    expect(created.fileId, 'drive_zip_1');
    expect(methods, ['POST', 'POST']);

    methods.clear();
    final updated = await client.uploadOrUpdateArchive(
      session,
      file: file,
      folderId: 'folder_1',
      fileName: 'tubevault-archive.tvault.zip',
      existingFileId: 'drive_zip_1',
    );
    expect(updated.fileId, 'drive_zip_1');
    expect(methods, ['PUT']);
  });

  test('downloadFile streams to disk and deleteFile tolerates 404', () async {
    final dest = File(p.join(tempDir.path, 'downloaded.zip'));
    final payload = [1, 2, 3, 4, 5, 6];
    final client = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.url.host == 'drive.google.com') return http.Response(fakeKeyHtml, 200);
        if (req.method == 'GET' && req.url.path.endsWith('/files/f1')) {
          return http.Response.bytes(payload, 200);
        }
        if (req.method == 'POST' && req.url.path.endsWith('/files/f1/trash')) {
          return http.Response('', 404);
        }
        return http.Response('', 400);
      }),
    );

    await client.downloadFile(session, fileId: 'f1', destFile: dest);
    expect(await dest.readAsBytes(), payload);
    await client.deleteFile(session, 'f1'); // should not throw on 404
  });

  test('surfaces clear errors on HTTP 401 expiry and HTTP 200 HTML bot check', () async {
    final authClient = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.url.host == 'drive.google.com') return http.Response(fakeKeyHtml, 200);
        return http.Response('Unauthorized', 401);
      }),
    );
    await expectLater(
      () => authClient.findOrCreateFolder(session),
      throwsA(isA<StateError>()),
    );

    final htmlClient = DriveWebClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.url.host == 'drive.google.com') return http.Response(fakeKeyHtml, 200);
        return http.Response('<html><body>Sign in</body></html>', 200);
      }),
    );
    await expectLater(
      () => htmlClient.findOrCreateFolder(session),
      throwsA(isA<StateError>()),
    );
  });
}
