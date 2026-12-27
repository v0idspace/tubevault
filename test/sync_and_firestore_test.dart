import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:tubevault/core/models/models.dart';
import 'package:tubevault/features/archiver/firestore_rest_client.dart';
import 'package:tubevault/features/archiver/sync_engine.dart';
import 'package:tubevault/features/archiver/youtube_api_client.dart';

void main() {
  final t0 = DateTime.utc(2026, 1, 1);
  final t1 = DateTime.utc(2026, 2, 1);

  test('YouTubeApiClient.parsePlaylistId extracts ID from URL or raw string', () {
    expect(
      YouTubeApiClient.parsePlaylistId('https://www.youtube.com/playlist?list=PLabc123&si=xyz'),
      'PLabc123',
    );
    expect(YouTubeApiClient.parsePlaylistId('LL'), 'LL');
  });

  test('SyncEngine preserves archived metadata when video is deleted or made private', () {
    final existing = [
      VideoSnapshot(
        playlistId: 'PL1',
        videoId: 'vid1',
        videoUrl: 'https://www.youtube.com/watch?v=vid1',
        title: 'Rare Live Track',
        description: 'Recorded in 2014 — original uploader info',
        channelTitle: 'Indie Channel',
        viewCount: 54000,
        firstSeenAt: t0,
        lastSeenAvailableAt: t0,
        lastCheckedAt: t0,
        thumbnailSha256: 'deadbeef',
        thumbnailWidth: 640,
        thumbnailHeight: 480,
        thumbnailBytes: 32000,
      ),
      VideoSnapshot(
        playlistId: 'PL1',
        videoId: 'vid2',
        videoUrl: 'https://www.youtube.com/watch?v=vid2',
        title: 'Copyright Struck Song',
        description: 'Full description preserved',
        channelTitle: 'Artist Channel',
        firstSeenAt: t0,
        lastSeenAvailableAt: t0,
        lastCheckedAt: t0,
        thumbnailSha256: 'cafebabe',
      ),
    ];

    final result = SyncEngine.reconcileSnapshots(
      playlistId: 'PL1',
      existingVideos: existing,
      playlistItems: const [
        RawPlaylistItem(
          videoId: 'vid1',
          position: 0,
          title: 'Deleted video',
          description: 'This video is unavailable.',
          privacyStatus: 'privacyStatusUnspecified',
        ),
        // vid2 was removed from playlist completely!
      ],
      detailsMap: const {},
      now: t1,
    );

    expect(result.newlyDowned, 2);
    final v1 = result.videos.firstWhere((v) => v.videoId == 'vid1');
    expect(v1.status, VideoStatus.deleted);
    expect(v1.title, 'Rare Live Track'); // NOT overwritten with "Deleted video"
    expect(v1.description, 'Recorded in 2014 — original uploader info');
    expect(v1.thumbnailSha256, 'deadbeef');
    expect(v1.downedAt, t1);

    final v2 = result.videos.firstWhere((v) => v.videoId == 'vid2');
    expect(v2.status, VideoStatus.removedFromPlaylist);
    expect(v2.title, 'Copyright Struck Song');
    expect(v2.thumbnailSha256, 'cafebabe');
  });

  test('SyncEngine detects region-blocked videos', () {
    final result = SyncEngine.reconcileSnapshots(
      playlistId: 'PL1',
      existingVideos: const [],
      playlistItems: const [
        RawPlaylistItem(
          videoId: 'vid3',
          position: 0,
          title: 'Blocked Track',
          description: 'Desc',
          privacyStatus: 'public',
        ),
      ],
      detailsMap: const {
        'vid3': RawVideoDetails(
          videoId: 'vid3',
          title: 'Blocked Track',
          description: 'Desc',
          channelTitle: 'Ch',
          channelId: 'C1',
          regionBlocked: ['IN', 'JP'],
        ),
      },
      now: t1,
      userRegionCode: 'IN',
    );
    expect(result.videos.single.status, VideoStatus.regionBlocked);
  });

  test('SyncEngine detects regionRestriction.allowed and uploadStatus deleted/rejected', () {
    final result = SyncEngine.reconcileSnapshots(
      playlistId: 'PL1',
      existingVideos: const [],
      playlistItems: const [
        RawPlaylistItem(
          videoId: 'v_allow',
          position: 0,
          title: 'US Only',
          description: '',
          privacyStatus: 'public',
        ),
        RawPlaylistItem(
          videoId: 'v_rej',
          position: 1,
          title: 'Copyright Rejected',
          description: '',
          privacyStatus: 'public',
        ),
        RawPlaylistItem(
          videoId: 'v_del',
          position: 2,
          title: 'Still Titled',
          description: '',
          privacyStatus: 'public',
        ),
      ],
      detailsMap: const {
        'v_allow': RawVideoDetails(
          videoId: 'v_allow',
          title: 'US Only',
          description: '',
          channelTitle: 'Ch',
          channelId: 'C1',
          regionAllowed: ['US'],
        ),
        'v_rej': RawVideoDetails(
          videoId: 'v_rej',
          title: 'Copyright Rejected',
          description: '',
          channelTitle: 'Ch',
          channelId: 'C1',
          uploadStatus: 'rejected',
        ),
        'v_del': RawVideoDetails(
          videoId: 'v_del',
          title: 'Still Titled',
          description: '',
          channelTitle: 'Ch',
          channelId: 'C1',
          uploadStatus: 'deleted',
        ),
      },
      now: t1,
      userRegionCode: 'IN',
    );
    final byId = {for (final v in result.videos) v.videoId: v};
    expect(byId['v_allow']!.status, VideoStatus.regionBlocked);
    expect(byId['v_rej']!.status, VideoStatus.unavailable);
    expect(byId['v_del']!.status, VideoStatus.deleted);
  });

  test('FirestoreRestClient encodes/decodes metadata and bytesValue thumbnails', () {
    final original = VideoSnapshot(
      playlistId: 'PL1',
      videoId: 'v1',
      videoUrl: 'https://www.youtube.com/watch?v=v1',
      title: 'Hello',
      description: 'World',
      channelTitle: 'Chan',
      viewCount: 123456,
      tags: const ['rock', 'live'],
      status: VideoStatus.deleted,
      firstSeenAt: t0,
      lastCheckedAt: t1,
      downedAt: t1,
      thumbnailWidth: 640,
      thumbnailHeight: 480,
      thumbnailBytes: 4,
      thumbnailSha256: 'abc',
    );
    final encoded = FirestoreRestClient.encodeVideoFields(original);
    final decoded = FirestoreRestClient.decodeVideo('PL1', 'v1', encoded);
    expect(decoded.title, 'Hello');
    expect(decoded.viewCount, 123456);
    expect(decoded.tags, ['rock', 'live']);
    expect(decoded.status, VideoStatus.deleted);
    expect(decoded.thumbnailWidth, 640);

    final thumbBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
    final thumbFields = FirestoreRestClient.encodeThumbnailFields(
      ThumbnailAsset(bytes: thumbBytes, width: 640, height: 480, sha256: 'abc'),
    );
    final dataMap = thumbFields['data'] as Map<String, Object?>;
    expect(base64Decode(dataMap['bytesValue'] as String), thumbBytes);
  });
}
