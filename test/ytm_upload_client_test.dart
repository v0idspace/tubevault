import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tubevault/app/providers.dart';
import 'package:tubevault/core/models/models.dart';
import 'package:tubevault/features/uploader/audio_converter.dart';
import 'package:tubevault/features/uploader/ytm_library_client.dart';
import 'package:tubevault/features/uploader/ytm_upload_client.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('tubevault_upload_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  const testAuth = GoogleBrowserSession(
    musicCookie: 'SID=1; __Secure-3PAPISID=test_sapisid_val',
    ytmAuthUser: '0',
  );

  test('rejects unsupported .wav format without making network requests', () async {
    final wavFile = File(p.join(tempDir.path, 'Ep3_bgm.wav'));
    await wavFile.writeAsBytes([1, 2, 3, 4]);

    var called = false;
    final client = YtmUploadClient(
      client: MockClient((_) async {
        called = true;
        return http.Response('', 200);
      }),
    );

    final res = await client.uploadSong(file: wavFile, auth: testAuth);
    expect(res.status, UploadStatus.unsupported);
    expect(called, isFalse);
  });

  test('executes 2-step resumable upload with SAPISIDHASH', () async {
    final mp3File = File(p.join(tempDir.path, 'track.MP3'));
    await mp3File.writeAsBytes(List.filled(128, 42));

    var step = 0;
    final client = YtmUploadClient(
      client: MockClient((req) async {
        step++;
        expect(req.headers['authorization'], startsWith('SAPISIDHASH '));
        expect(req.headers['cookie'], contains('__Secure-3PAPISID=test_sapisid_val'));
        if (step == 1) {
          expect(req.url.host, 'upload.youtube.com');
          expect(req.headers['x-goog-upload-command'], 'start');
          return http.Response(
            '',
            200,
            headers: {'x-goog-upload-url': 'https://upload.youtube.com/session/abc'},
          );
        }
        expect(req.url.toString(), 'https://upload.youtube.com/session/abc');
        expect(req.headers['x-goog-upload-command'], 'upload, finalize');
        expect(req.headers['x-goog-upload-offset'], '0');
        return http.Response('OK', 200);
      }),
    );

    final res = await client.uploadSong(file: mp3File, auth: testAuth);
    expect(res.status, UploadStatus.succeeded);
    expect(step, 2);
  });

  test('marks HTTP 409 as skippedDuplicate', () async {
    final flacFile = File(p.join(tempDir.path, 'song.flac'));
    await flacFile.writeAsBytes([1, 2, 3, 4]);

    final client = YtmUploadClient(
      client: MockClient((_) async => http.Response('Conflict', 409)),
    );
    final res = await client.uploadSong(file: flacFile, auth: testAuth);
    expect(res.status, UploadStatus.skippedDuplicate);
  });

  test('aborts with pausedAuth on HTTP 401', () async {
    final m4aFile = File(p.join(tempDir.path, 'song.m4a'));
    await m4aFile.writeAsBytes([1, 2, 3, 4]);

    final client = YtmUploadClient(
      client: MockClient((_) async => http.Response('Unauthorized', 401)),
    );
    final res = await client.uploadSong(file: m4aFile, auth: testAuth);
    expect(res.status, UploadStatus.pausedAuth);
  });

  test('identifies convertible formats for auto-conversion to 320k M4A', () {
    expect(AudioConverterService.isConvertibleFile('Ep3_bgm.wav'), isTrue);
    expect(AudioConverterService.isConvertibleFile('TRACK.WAV'), isTrue);
    expect(AudioConverterService.isConvertibleFile('clip.aiff'), isTrue);
    expect(AudioConverterService.isConvertibleFile('voice.opus'), isTrue);
    expect(AudioConverterService.isConvertibleFile('song.mp3'), isFalse);
    expect(AudioConverterService.isConvertibleFile('song.m4a'), isFalse);
  });

  test('matches local upload items against YouTube Music cloud library index', () {
    final index = YtmLibraryClient.buildMatchIndex(const [
      CloudUploadedTrack(
        entityId: 'e1',
        videoId: 'v1',
        title: 'Starlight (Live)',
        artist: 'The Band',
      ),
      CloudUploadedTrack(
        entityId: 'e2',
        videoId: 'v2',
        title: 'Ep3_bgm_test_320k',
        artist: '',
      ),
    ]);

    const exact = UploadItem(
      path: '/music/starlight.flac',
      fileName: 'starlight.flac',
      sizeBytes: 100,
      title: 'starlight live!',
      artist: 'The Band',
    );
    const filenameFallback = UploadItem(
      path: '/music/Ep3_bgm_test_320k.m4a',
      fileName: 'Ep3_bgm_test_320k.m4a',
      sizeBytes: 100,
    );
    const differentArtist = UploadItem(
      path: '/music/starlight_cover.mp3',
      fileName: 'starlight_cover.mp3',
      sizeBytes: 100,
      title: 'Starlight (Live)',
      artist: 'Another Artist',
    );

    expect(YtmLibraryClient.matchesCloudIndex(exact, index), isTrue);
    expect(YtmLibraryClient.matchesCloudIndex(filenameFallback, index), isTrue);
    expect(YtmLibraryClient.matchesCloudIndex(differentArtist, index), isFalse);
  });

  test('matches YouTube Music combined "Artist • Album" column and strips track numbers', () {
    final index = YtmLibraryClient.buildMatchIndex(const [
      CloudUploadedTrack(
        entityId: 'e3',
        videoId: 'v3',
        title: 'Stairway to Heaven (Remaster)',
        artist: 'Led Zeppelin • Led Zeppelin IV (Deluxe Edition)',
        album: '',
      ),
      CloudUploadedTrack(
        entityId: 'e4',
        videoId: 'v4',
        title: 'Egiye De',
        artist: 'Arijit Singh • Desi Love Tracks',
        album: '',
      ),
    ]);

    const zeppelin = UploadItem(
      path: '/music/04. Stairway to Heaven (Remaster).flac',
      fileName: '04. Stairway to Heaven (Remaster).flac',
      sizeBytes: 50000,
      title: 'Stairway to Heaven (Remaster)',
      artist: 'Led Zeppelin',
    );
    const arijit = UploadItem(
      path: '/music/Egiye De.mp3',
      fileName: 'Egiye De.mp3',
      sizeBytes: 5000,
      title: 'Egiye De',
      artist: 'Arijit Singh',
    );

    expect(YtmLibraryClient.matchesCloudIndex(zeppelin, index), isTrue);
    expect(YtmLibraryClient.matchesCloudIndex(arijit, index), isTrue);
    final split = YtmLibraryClient.splitSecondaryColumn('Led Zeppelin • Led Zeppelin IV', '');
    expect(split.artist, 'Led Zeppelin');
    expect(split.album, 'Led Zeppelin IV');
  });

  test('matches Unicode Japanese/Hindi titles without stripping non-ASCII letters', () {
    final index = YtmLibraryClient.buildMatchIndex(const [
      CloudUploadedTrack(
        entityId: 'e5',
        videoId: 'v5',
        title: 'ミッシング',
        artist: 'Reol • 虚構集',
      ),
      CloudUploadedTrack(
        entityId: 'e6',
        videoId: 'v6',
        title: '傍観',
        artist: '凛として時雨 • #3',
      ),
    ]);

    const reol = UploadItem(
      path: '/music/ミッシング.flac',
      fileName: 'ミッシング.flac',
      sizeBytes: 40000,
      title: 'ミッシング',
      artist: 'Reol',
    );
    const sigure = UploadItem(
      path: '/music/09. 傍観.mp3',
      fileName: '09. 傍観.mp3',
      sizeBytes: 12000,
      title: '傍観',
      artist: '凛として時雨',
    );

    expect(YtmLibraryClient.matchesCloudIndex(reol, index), isTrue);
    expect(YtmLibraryClient.matchesCloudIndex(sigure, index), isTrue);
  });

  test('parses multi-tab FEmusic_library_privately_owned_tracks where tabs[0] is empty', () {
    final fakeResponse = <String, Object?>{
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {'title': 'YouTube Music', 'selected': false}
            },
            {
              'tabRenderer': {
                'title': 'Uploads',
                'selected': true,
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [
                            {
                              'musicShelfRenderer': {
                                'contents': [
                                  {
                                    'musicResponsiveListItemRenderer': {
                                      'playlistItemData': {'videoId': 'vid_abc'},
                                      'flexColumns': [
                                        {
                                          'musicResponsiveListItemFlexColumnRenderer': {
                                            'text': {
                                              'runs': [
                                                {'text': 'My Uploaded Track'}
                                              ]
                                            }
                                          }
                                        },
                                        {
                                          'musicResponsiveListItemFlexColumnRenderer': {
                                            'text': {
                                              'runs': [
                                                {'text': 'Indie Artist'}
                                              ]
                                            }
                                          }
                                        },
                                      ],
                                    }
                                  },
                                  {
                                    'continuationItemRenderer': {
                                      'continuationEndpoint': {
                                        'continuationCommand': {'token': 'NEXT_PAGE_TOKEN'}
                                      }
                                    }
                                  },
                                ]
                              }
                            }
                          ]
                        }
                      }
                    ]
                  }
                }
              }
            },
          ]
        }
      }
    };

    final parsed = YtmLibraryClient.parseShelfResponse(fakeResponse);
    expect(parsed.tracks.length, 1);
    expect(parsed.tracks.single.videoId, 'vid_abc');
    expect(parsed.tracks.single.title, 'My Uploaded Track');
    expect(parsed.tracks.single.artist, 'Indie Artist');
    expect(parsed.continuation, 'NEXT_PAGE_TOKEN');
  });

  test('fetchUploadedSongs paginates 2025 continuations without sending browseId on page 2+', () async {
    var page = 0;
    final lib = YtmLibraryClient(
      client: MockClient((req) async {
        page++;
        final body = jsonDecode(req.body) as Map<String, Object?>;
        if (page == 1) {
          expect(body['browseId'], 'FEmusic_library_privately_owned_tracks');
          expect(body.containsKey('continuation'), isFalse);
          return http.Response(
            jsonEncode({
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'selected': true,
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicShelfRenderer': {
                                  'contents': [
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'playlistItemData': {'videoId': 'v1'},
                                        'flexColumns': [
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Song One'}
                                                ]
                                              }
                                            }
                                          }
                                        ],
                                      }
                                    },
                                    {
                                      'continuationItemRenderer': {
                                        'continuationEndpoint': {
                                          'commandExecutorCommand': {
                                            'commands': [
                                              {
                                                'continuationCommand': {
                                                  'request': 'CONTINUATION_REQUEST_TYPE_BROWSE',
                                                  'token': 'TOK_PAGE_2',
                                                }
                                              }
                                            ]
                                          }
                                        }
                                      }
                                    },
                                  ]
                                }
                              }
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            }),
            200,
          );
        }

        // Page 2 MUST send continuation WITHOUT browseId!
        expect(body.containsKey('browseId'), isFalse);
        expect(body['continuation'], 'TOK_PAGE_2');
        return http.Response(
          jsonEncode({
            'onResponseReceivedActions': [
              {
                'appendContinuationItemsAction': {
                  'continuationItems': [
                    {
                      'musicResponsiveListItemRenderer': {
                        'playlistItemData': {'videoId': 'v2'},
                        'flexColumns': [
                          {
                            'musicResponsiveListItemFlexColumnRenderer': {
                              'text': {
                                'runs': [
                                  {'text': 'Song Two'}
                                ]
                              }
                            }
                          }
                        ],
                      }
                    }
                  ]
                }
              }
            ]
          }),
          200,
        );
      }),
    );

    final tracks = await lib.fetchUploadedSongs(testAuth, limit: null);
    expect(tracks.map((t) => t.title).toList(), ['Song One', 'Song Two']);
    expect(page, 2);
  });

  test('matches untagged "Artist - Title.mp3" filenames against cloud title', () {
    final index = YtmLibraryClient.buildMatchIndex(const [
      CloudUploadedTrack(
        entityId: 'e7',
        videoId: 'v7',
        title: 'Every Breath You Take',
        artist: 'The Police • The Very Best of Sting',
      ),
    ]);
    const item = UploadItem(
      path: '/music/The Police - Every Breath You Take.mp3',
      fileName: 'The Police - Every Breath You Take.mp3',
      sizeBytes: 9000,
    );
    expect(YtmLibraryClient.matchesCloudIndex(item, index), isTrue);
  });

  test('YtmUploadClient retries HTTP 429 honoring Retry-After', () async {
    final track = File(p.join(tempDir.path, 'rate_limited.mp3'));
    await track.writeAsBytes([1, 2, 3, 4]);

    var startCalls = 0;
    final sw = Stopwatch()..start();
    final client = YtmUploadClient(
      baseRetryDelay: const Duration(milliseconds: 10),
      maxRetries: 3,
      client: MockClient((req) async {
        if (req.url.path.contains('/upload/usermusic/http')) {
          startCalls++;
          if (startCalls == 1) {
            return http.Response('Too Many Requests', 429, headers: {'retry-after': '1'});
          }
          expect(utf8.decode(req.bodyBytes), 'filename=rate_limited.mp3');
          return http.Response(
            '',
            200,
            headers: {'x-goog-upload-url': 'https://upload.youtube.com/session/rl'},
          );
        }
        return http.Response('OK', 200);
      }),
    );

    final res = await client.uploadSong(file: track, auth: testAuth);
    sw.stop();
    expect(res.status, UploadStatus.succeeded);
    expect(startCalls, 2);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(900));
  });

  test('YtmLibraryClient auto-heals rotated INNERTUBE_API_KEY and rejects HTTP 200 HTML', () async {
    var browseCalls = 0;
    var fetchedHtml = false;
    final lib = YtmLibraryClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.host == 'music.youtube.com') {
          fetchedHtml = true;
          return http.Response(
            'ytcfg.set({"INNERTUBE_API_KEY":"NEW_ROTATED_KEY","INNERTUBE_CLIENT_VERSION":"1.20261227.99.00","VISITOR_DATA":"VIS123"});',
            200,
          );
        }
        browseCalls++;
        if (browseCalls == 1) {
          return http.Response(
            jsonEncode({
              'error': {'code': 400, 'message': 'API key not valid. Please pass a valid API key.'}
            }),
            400,
          );
        }
        expect(req.url.queryParameters['key'], 'NEW_ROTATED_KEY');
        expect(req.headers['x-goog-visitor-id'], 'VIS123');
        final body = jsonDecode(req.body) as Map<String, Object?>;
        final clientCtx = ((body['context'] as Map)['client'] as Map);
        expect(clientCtx['clientVersion'], '1.20261227.99.00');
        return http.Response(
          jsonEncode({
            'contents': {
              'singleColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'selected': true,
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            {
                              'musicShelfRenderer': {
                                'contents': [
                                  {
                                    'musicResponsiveListItemRenderer': {
                                      'playlistItemData': {'videoId': 'healed1'},
                                      'flexColumns': [
                                        {
                                          'musicResponsiveListItemFlexColumnRenderer': {
                                            'text': {
                                              'runs': [
                                                {'text': 'Healed Track'}
                                              ]
                                            }
                                          }
                                        }
                                      ],
                                    }
                                  }
                                ]
                              }
                            }
                          ]
                        }
                      }
                    }
                  }
                ]
              }
            }
          }),
          200,
        );
      }),
    );

    final tracks = await lib.fetchUploadedSongs(testAuth, limit: null);
    expect(fetchedHtml, isTrue);
    expect(browseCalls, 2);
    expect(tracks.single.title, 'Healed Track');

    final htmlRedirectLib = YtmLibraryClient(
      client: MockClient((_) async => http.Response('<html><body>Sign in</body></html>', 200)),
    );
    expect(
      () => htmlRedirectLib.fetchUploadedSongs(testAuth, limit: null),
      throwsA(isA<StateError>()),
    );
  });

  test('passesMusicFilter skips ringtones/SFX <500 KB or <=45 s', () {
    expect(UploadQueueController.passesMusicFilter(sizeBytes: 511999, durationMs: 180000), isFalse);
    expect(UploadQueueController.passesMusicFilter(sizeBytes: 600000, durationMs: 45000), isFalse);
    expect(UploadQueueController.passesMusicFilter(sizeBytes: 512000, durationMs: 45001), isTrue);
    expect(UploadQueueController.passesMusicFilter(sizeBytes: 512000, durationMs: 0), isTrue);
  });

  test('background isolate helpers run cleanly without capturing unsendable state', () async {
    final src = File(p.join(tempDir.path, 'src.bin'));
    final dst = File(p.join(tempDir.path, 'dst.bin'));
    await src.writeAsBytes([1, 2, 3, 4]);
    await dst.writeAsBytes([5, 6, 7, 8]);

    final hash = await sha256FileInBackground(src.path);
    expect(hash.length, 64);

    await copyAudioTagsInBackground(
      srcPath: src.path,
      outPath: dst.path,
      fallbackTitle: 'Test',
      fallbackArtist: 'Artist',
      fallbackAlbum: 'Album',
    );
  });
}
