import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tubevault/core/models/models.dart';
import 'package:tubevault/features/archiver/innertube_playlist_client.dart';

void main() {
  const session = GoogleBrowserSession(
    musicCookie: 'SID=m; __Secure-3PAPISID=music_sapisid',
    youtubeCookie: 'SID=w; __Secure-3PAPISID=web_sapisid',
    ytmAuthUser: '0',
  );

  test('normalizes VL prefixes and full playlist URLs', () {
    expect(InnertubePlaylistClient.normalizePlaylistId('VLPLabc123'), 'PLabc123');
    expect(InnertubePlaylistClient.normalizePlaylistId('PLabc123'), 'PLabc123');
    expect(
      InnertubePlaylistClient.normalizePlaylistId(
        'https://www.youtube.com/playlist?list=VLPLxyz789&si=foo',
      ),
      'PLxyz789',
    );
    expect(InnertubePlaylistClient.normalizePlaylistId(''), '');
  });

  test('merges WEB FEplaylist_aggregation and WEB_REMIX FEmusic_liked_playlists without duplicates',
      () async {
    final client = InnertubePlaylistClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, Object?>;
        if (body['browseId'] == 'FEplaylist_aggregation') {
          expect(req.url.host, 'www.youtube.com');
          expect(req.headers['cookie'], contains('web_sapisid'));
          return http.Response(
            jsonEncode({
              'contents': {
                'gridPlaylistRenderer': {
                  'playlistId': 'PLshared',
                  'title': {'simpleText': 'Shared Mix'},
                  'videoCountText': {'simpleText': '42 videos'},
                  'shortBylineText': {'simpleText': 'Me'},
                },
                'playlistRenderer': {
                  'playlistId': 'PLnonmusic',
                  'title': {'simpleText': 'Documentaries'},
                  'videoCount': '10',
                },
              }
            }),
            200,
          );
        }
        if (body['browseId'] == 'FEmusic_liked_playlists') {
          expect(req.url.host, 'music.youtube.com');
          expect(req.headers['cookie'], contains('music_sapisid'));
          return http.Response(
            jsonEncode({
              'contents': {
                'items': [
                  {
                    'musicTwoRowItemRenderer': {
                      'title': {'runs': [{'text': 'Duplicate Mix'}]},
                      'subtitle': {'runs': [{'text': 'Me'}]},
                      'navigationEndpoint': {
                        'browseEndpoint': {'browseId': 'VLPLshared'}
                      },
                    }
                  },
                  {
                    'musicTwoRowItemRenderer': {
                      'title': {'runs': [{'text': 'YTM Only'}]},
                      'subtitle': {'runs': [{'text': 'Artist'}]},
                      'navigationEndpoint': {
                        'browseEndpoint': {'browseId': 'VLPLytmOnly'}
                      },
                    }
                  },
                ]
              }
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    final lists = await client.fetchMyPlaylists(session);
    final ids = lists.map((p) => p.playlistId).toList();
    expect(ids, containsAll(['PLshared', 'PLnonmusic', 'PLytmOnly', 'LL']));
    expect(ids.where((id) => id == 'PLshared').length, 1);
    expect(lists.firstWhere((p) => p.playlistId == 'PLshared').title, 'Shared Mix');
  });

  test('paginates playlist items without browseId on page 2+ and parses tombstones + music rows',
      () async {
    var page = 0;
    final client = InnertubePlaylistClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        page++;
        final body = jsonDecode(req.body) as Map<String, Object?>;
        if (page == 1) {
          expect(body['browseId'], 'VLPLtest');
          expect(body.containsKey('continuation'), isFalse);
          return http.Response(
            jsonEncode({
              'contents': [
                {
                  'playlistVideoRenderer': {
                    'videoId': 'vid1',
                    'title': {'runs': [{'text': 'Alive Song'}]},
                    'shortBylineText': {
                      'runs': [
                        {
                          'text': 'Good Channel',
                          'navigationEndpoint': {
                            'browseEndpoint': {'browseId': 'UC123'}
                          }
                        }
                      ]
                    },
                    'lengthSeconds': '205',
                    'isPlayable': true,
                    'thumbnail': {
                      'thumbnails': [
                        {'url': 'https://i.ytimg.com/vi/vid1/hqdefault.jpg', 'width': 480},
                        {'url': 'https://i.ytimg.com/vi/vid1/maxresdefault.jpg', 'width': 1280},
                      ]
                    },
                  }
                },
                {
                  'playlistVideoRenderer': {
                    'videoId': 'vid2',
                    'title': {'simpleText': 'Deleted video'},
                    'isPlayable': false,
                  }
                },
                {
                  'continuationItemRenderer': {
                    'continuationEndpoint': {
                      'continuationCommand': {'token': 'NEXT_TOK'}
                    }
                  }
                },
              ]
            }),
            200,
          );
        }
        expect(body.containsKey('browseId'), isFalse);
        expect(body['continuation'], 'NEXT_TOK');
        return http.Response(
          jsonEncode({
            'onResponseReceivedActions': [
              {
                'appendContinuationItemsAction': {
                  'continuationItems': [
                    {
                      'musicResponsiveListItemRenderer': {
                        'playlistItemData': {'videoId': 'vid3'},
                        'flexColumns': [
                          {
                            'musicResponsiveListItemFlexColumnRenderer': {
                              'text': {'runs': [{'text': 'Private video'}]}
                            }
                          },
                          {
                            'musicResponsiveListItemFlexColumnRenderer': {
                              'text': {'runs': [{'text': ''}]}
                            }
                          },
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

    final items = await client.fetchPlaylistItems(session, 'VLPLtest');
    expect(page, 2);
    expect(items.length, 3);
    expect(items[0].videoId, 'vid1');
    expect(items[0].durationSeconds, 205);
    expect(items[0].channelId, 'UC123');
    expect(items[0].thumbnailUrls.first, contains('hqdefault.jpg'));
    expect(items[1].isUnplayable, isTrue);
    expect(items[1].privacyStatus, 'privacyStatusUnspecified');
    expect(items[2].videoId, 'vid3');
    expect(items[2].privacyStatus, 'private');
  });

  test('parses player response including microformat.playerMicroformatRenderer', () {
    final detail = InnertubePlaylistClient.parsePlayerResponse('vid1', {
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {
        'videoId': 'vid1',
        'title': 'Song Title',
        'shortDescription': 'short',
        'author': 'Artist',
        'channelId': 'UC1',
        'lengthSeconds': '180',
        'viewCount': '123456',
        'keywords': ['indie', 'rock'],
      },
      'microformat': {
        'playerMicroformatRenderer': {
          'description': {'simpleText': 'Full microformat description longer than short'},
          'publishDate': '2022-05-01',
          'category': 'Music',
          'isUnlisted': true,
        }
      },
    });

    expect(detail, isNotNull);
    expect(detail!.description, 'Full microformat description longer than short');
    expect(detail.publishedAt, DateTime.utc(2022, 5, 1));
    expect(detail.viewCount, 123456);
    expect(detail.categoryId, 'Music');
    expect(detail.privacyStatus, 'unlisted');
    expect(detail.tags, ['indie', 'rock']);
  });

  test('auto-heals rotated INNERTUBE_API_KEY and rejects HTTP 200 HTML redirect', () async {
    var postCount = 0;
    var refreshed = false;
    final client = InnertubePlaylistClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((req) async {
        if (req.method == 'GET') {
          refreshed = true;
          return http.Response(
            '{"INNERTUBE_API_KEY":"NEW_WEB_KEY","INNERTUBE_CLIENT_VERSION":"2.20261228.01.00","VISITOR_DATA":"V_NEW"}',
            200,
          );
        }
        postCount++;
        if (postCount == 1) {
          return http.Response('{"error":{"message":"API key not valid"}}', 400);
        }
        expect(req.url.queryParameters['key'], 'NEW_WEB_KEY');
        expect(req.headers['x-goog-visitor-id'], 'V_NEW');
        return http.Response(
          jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'videoId': 'v9', 'title': 'Recovered'},
          }),
          200,
        );
      }),
    );

    final map = await client.fetchVideoDetailsBatch(session, ['v9']);
    expect(refreshed, isTrue);
    expect(postCount, 2);
    expect(map['v9']?.title, 'Recovered');

    final htmlClient = InnertubePlaylistClient(
      baseRetryDelay: const Duration(milliseconds: 5),
      client: MockClient((_) async => http.Response('<!DOCTYPE html><html>Sign in</html>', 200)),
    );
    expect(
      () => htmlClient.fetchPlaylistItems(session, 'PLabc'),
      throwsA(isA<StateError>()),
    );
  });
}
