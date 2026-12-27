import '../../core/models/models.dart';
import '../../core/storage/local_db.dart';
import '../../core/storage/thumb_cache.dart';
import '../../core/utils/formatters.dart';
import 'firestore_rest_client.dart';
import 'thumbnail_processor.dart';
import 'youtube_api_client.dart';

/// Core archiving & downed-video detection engine.
///
/// Key invariant:
/// Once a video's title, description, channel, metadata, and 640×480 thumbnail
/// are captured, a subsequent sync that sees `"Deleted video"`, `"Private video"`,
/// missing `videos.list` details, or removal from the playlist will **NEVER**
/// overwrite those archived fields. It only updates `status`, `statusReason`,
/// `lastCheckedAt`, and `downedAt`.
class SyncEngine {
  SyncEngine({
    required this._youtube,
    required this._firestore,
    required this._thumbnails,
    required this._localDb,
    required this._thumbCache,
  });

  final YouTubeApiClient _youtube;
  final FirestoreRestClient _firestore;
  final ThumbnailProcessor _thumbnails;
  final LocalDb _localDb;
  final ThumbCache _thumbCache;

  /// Pure reconciliation helper (unit-tested independently of HTTP/DB!).
  static ({List<VideoSnapshot> videos, int newCount, int updatedCount, int newlyDowned})
      reconcileSnapshots({
    required String playlistId,
    required List<VideoSnapshot> existingVideos,
    required List<RawPlaylistItem> playlistItems,
    required Map<String, RawVideoDetails> detailsMap,
    required DateTime now,
    String userRegionCode = '',
  }) {
    final existingById = {for (final v in existingVideos) v.videoId: v};
    final seenInPlaylist = <String>{};
    final out = <VideoSnapshot>[];
    var newCount = 0;
    var updatedCount = 0;
    var newlyDowned = 0;

    for (final item in playlistItems) {
      seenInPlaylist.add(item.videoId);
      final prev = existingById[item.videoId];
      final detail = detailsMap[item.videoId];

      final detected = _classifyStatus(
        item: item,
        detail: detail,
        userRegionCode: userRegionCode,
      );

      if (detected.status == VideoStatus.available && detail != null) {
        final next = (prev == null)
            ? VideoSnapshot(
                playlistId: playlistId,
                videoId: item.videoId,
                videoUrl: 'https://www.youtube.com/watch?v=${item.videoId}',
                position: item.position,
                title: detail.title.isNotEmpty ? detail.title : item.title,
                description: detail.description.isNotEmpty
                    ? detail.description
                    : item.description,
                channelTitle: detail.channelTitle.isNotEmpty
                    ? detail.channelTitle
                    : item.channelTitle,
                channelId: detail.channelId.isNotEmpty ? detail.channelId : item.channelId,
                publishedAt: detail.publishedAt,
                addedToPlaylistAt: item.addedAt,
                durationIso: detail.durationIso,
                durationSeconds: Formatters.parseIsoDuration(detail.durationIso),
                viewCount: detail.viewCount,
                likeCount: detail.likeCount,
                tags: detail.tags,
                categoryId: detail.categoryId,
                license: detail.license,
                regionBlocked: detail.regionBlocked,
                status: VideoStatus.available,
                statusReason: '',
                firstSeenAt: now,
                lastSeenAvailableAt: now,
                lastCheckedAt: now,
              )
            : prev.copyWith(
                position: item.position,
                title: detail.title.isNotEmpty ? detail.title : prev.title,
                description: detail.description,
                channelTitle:
                    detail.channelTitle.isNotEmpty ? detail.channelTitle : prev.channelTitle,
                channelId: detail.channelId.isNotEmpty ? detail.channelId : prev.channelId,
                publishedAt: detail.publishedAt ?? prev.publishedAt,
                addedToPlaylistAt: item.addedAt ?? prev.addedToPlaylistAt,
                durationIso: detail.durationIso,
                durationSeconds: Formatters.parseIsoDuration(detail.durationIso),
                viewCount: detail.viewCount,
                likeCount: detail.likeCount,
                tags: detail.tags,
                categoryId: detail.categoryId,
                license: detail.license,
                regionBlocked: detail.regionBlocked,
                status: VideoStatus.available,
                statusReason: '',
                lastSeenAvailableAt: now,
                lastCheckedAt: now,
                clearDownedAt: true,
              );
        if (prev == null) {
          newCount++;
        } else {
          updatedCount++;
        }
        out.add(next);
      } else {
        // Tombstone / unavailable / deleted / private / region-blocked:
        // NEVER overwrite previously archived metadata!
        if (prev == null) {
          newCount++;
          newlyDowned++;
          out.add(VideoSnapshot(
            playlistId: playlistId,
            videoId: item.videoId,
            videoUrl: 'https://www.youtube.com/watch?v=${item.videoId}',
            position: item.position,
            title: item.title.isNotEmpty ? item.title : detected.status.label,
            description: item.description,
            channelTitle: item.channelTitle,
            channelId: item.channelId,
            addedToPlaylistAt: item.addedAt,
            status: detected.status,
            statusReason: detected.reason,
            firstSeenAt: now,
            lastCheckedAt: now,
            downedAt: now,
          ));
        } else {
          final wasDown = prev.isDown;
          if (!wasDown) newlyDowned++;
          updatedCount++;
          out.add(prev.copyWith(
            position: item.position,
            status: detected.status,
            statusReason: detected.reason,
            lastCheckedAt: now,
            downedAt: prev.downedAt ?? now,
            // Preserve title, description, channel, thumbnail, views, etc.
          ));
        }
      }
    }

    // Any previously archived video no longer present in the playlist is marked removed.
    for (final prev in existingVideos) {
      if (seenInPlaylist.contains(prev.videoId)) continue;
      final wasDown = prev.isDown;
      if (!wasDown) newlyDowned++;
      updatedCount++;
      out.add(prev.copyWith(
        status: VideoStatus.removedFromPlaylist,
        statusReason: 'Removed from playlist on YouTube',
        lastCheckedAt: now,
        downedAt: prev.downedAt ?? now,
      ));
    }

    return (
      videos: out,
      newCount: newCount,
      updatedCount: updatedCount,
      newlyDowned: newlyDowned,
    );
  }

  static ({VideoStatus status, String reason}) _classifyStatus({
    required RawPlaylistItem item,
    required RawVideoDetails? detail,
    required String userRegionCode,
  }) {
    final lowerTitle = item.title.toLowerCase().trim();
    if (lowerTitle == 'deleted video' || item.privacyStatus == 'privacyStatusUnspecified') {
      return (status: VideoStatus.deleted, reason: 'Deleted video on YouTube');
    }
    if (lowerTitle == 'private video' || item.privacyStatus == 'private') {
      return (status: VideoStatus.privateVideo, reason: 'Video was made private');
    }
    if (detail == null) {
      return (
        status: VideoStatus.unavailable,
        reason: 'Missing from YouTube API (deleted, copyright-struck, or blocked)',
      );
    }
    if (detail.privacyStatus == 'private') {
      return (status: VideoStatus.privateVideo, reason: 'Video was made private');
    }
    if (detail.uploadStatus == 'deleted') {
      return (status: VideoStatus.deleted, reason: 'Deleted on YouTube');
    }
    if (detail.uploadStatus == 'rejected' || detail.uploadStatus == 'failed') {
      return (status: VideoStatus.unavailable, reason: 'Upload ${detail.uploadStatus} on YouTube');
    }
    if (userRegionCode.isNotEmpty) {
      final cc = userRegionCode.toUpperCase();
      if (detail.regionBlocked.contains(cc)) {
        return (status: VideoStatus.regionBlocked, reason: 'Blocked in region $cc');
      }
      if (detail.regionAllowed.isNotEmpty && !detail.regionAllowed.contains(cc)) {
        return (status: VideoStatus.regionBlocked, reason: 'Not allowed in region $cc');
      }
    }
    return (status: VideoStatus.available, reason: '');
  }

  Future<SyncSummary> syncPlaylist({
    required String accessToken,
    Future<String> Function()? tokenProvider,
    required PlaylistSnapshot playlist,
    String? firebaseProjectId,
    String userRegionCode = '',
    void Function(SyncProgress progress)? onProgress,
  }) async {
    Future<String> freshToken() async =>
        tokenProvider != null ? await tokenProvider() : accessToken;
    final now = DateTime.now().toUtc();
    final hasFirebase = firebaseProjectId != null && firebaseProjectId.trim().isNotEmpty;

    onProgress?.call(SyncProgress(
      stage: 'Reading playlist items...',
      playlistTitle: playlist.title,
      isRunning: true,
    ));

    final items = await _youtube.fetchPlaylistItems(await freshToken(), playlist.playlistId);

    onProgress?.call(SyncProgress(
      stage: 'Fetching video metadata (${items.length} videos)...',
      playlistTitle: playlist.title,
      total: items.length,
      isRunning: true,
    ));

    final detailsMap = await _youtube.fetchVideoDetailsBatch(
      await freshToken(),
      items.map((e) => e.videoId).toList(),
    );

    final existing = await _localDb.getVideosForPlaylist(playlist.playlistId);
    final reconciled = reconcileSnapshots(
      playlistId: playlist.playlistId,
      existingVideos: existing,
      playlistItems: items,
      detailsMap: detailsMap,
      now: now,
      userRegionCode: userRegionCode,
    );

    final updatedVideos = <VideoSnapshot>[];
    var thumbsSaved = 0;
    final detailById = detailsMap;
    final itemById = {for (final i in items) i.videoId: i};

    for (var idx = 0; idx < reconciled.videos.length; idx++) {
      var video = reconciled.videos[idx];

      onProgress?.call(SyncProgress(
        stage: 'Archiving thumbnails & snapshots...',
        playlistTitle: playlist.title,
        current: idx + 1,
        total: reconciled.videos.length,
        newDowned: reconciled.newlyDowned,
        isRunning: true,
      ));

      // Download & save 640×480 thumbnail only if video is available and not yet archived.
      if (!video.isDown && !video.hasThumbnail) {
        final candidates = <String>[
          ...(detailById[video.videoId]?.thumbnailUrls ?? const []),
          ...(itemById[video.videoId]?.thumbnailUrls ?? const []),
        ];
        final asset = await _thumbnails.fetchAndCompress(
          videoId: video.videoId,
          candidateUrls: candidates,
        );
        if (asset != null) {
          await _thumbCache.write(video.videoId, asset.sha256, asset.bytes);
          if (hasFirebase) {
            await _firestore.upsertThumbnail(
              projectId: firebaseProjectId,
              accessToken: await freshToken(),
              playlistId: playlist.playlistId,
              videoId: video.videoId,
              asset: asset,
            );
          }
          video = video.copyWith(
            thumbnailWidth: asset.width,
            thumbnailHeight: asset.height,
            thumbnailBytes: asset.bytes.length,
            thumbnailMime: asset.contentType,
            thumbnailSha256: asset.sha256,
          );
          thumbsSaved++;
        }
      }

      if (hasFirebase) {
        await _firestore.upsertVideo(
          projectId: firebaseProjectId,
          accessToken: await freshToken(),
          video: video,
        );
      }
      updatedVideos.add(video);
    }

    await _localDb.upsertVideos(updatedVideos);

    final downedCount = updatedVideos.where((v) => v.isDown).length;
    final savedPlaylist = playlist.copyWith(
      itemCount: updatedVideos.length,
      availableCount: updatedVideos.length - downedCount,
      downedCount: downedCount,
      lastSyncedAt: now,
    );
    await _localDb.upsertPlaylist(savedPlaylist);
    if (hasFirebase) {
      await _firestore.upsertPlaylist(
        projectId: firebaseProjectId,
        accessToken: await freshToken(),
        playlist: savedPlaylist,
      );
    }

    return SyncSummary(
      playlistId: playlist.playlistId,
      playlistTitle: savedPlaylist.title,
      totalVideos: updatedVideos.length,
      newVideos: reconciled.newCount,
      updatedVideos: reconciled.updatedCount,
      newlyDowned: reconciled.newlyDowned,
      thumbnailsSaved: thumbsSaved,
      firestoreSynced: hasFirebase,
    );
  }
}
