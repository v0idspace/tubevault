import '../../core/models/models.dart';
import '../../core/storage/local_db.dart';
import '../../core/storage/thumb_cache.dart';
import '../../core/utils/formatters.dart';
import 'innertube_playlist_client.dart';
import 'thumbnail_processor.dart';

/// Local-first archiving & downed-video detection engine (zero OAuth / zero Firebase).
///
/// Key invariants:
/// 1. Tombstone protection: once a video's title, description, channel, metadata, and
///    640×480 thumbnail are captured, a subsequent sync reporting `"Deleted video"`,
///    `"Private video"`, unplayable status, or playlist removal **NEVER** overwrites
///    those archived fields.
/// 2. Smart fast sync: `youtubei/v1/player` is called ONLY for new videos, videos
///    missing `description`/`publishedAt`, or explicit `deepRefresh: true`.
/// 3. Strictly decoupled from `.tvault.zip` export and Google Drive sync — returns
///    `semanticHash` + `changed` so `ArchiveController` reacts independently.
class SyncEngine {
  SyncEngine({
    required this._innertube,
    required this._thumbnails,
    required this._localDb,
    required this._thumbCache,
  });

  final InnertubePlaylistClient _innertube;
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

      final detected = _classifyStatus(item: item, detail: detail, prev: prev);

      if (detected.status == VideoStatus.available) {
        if (detail != null) {
          final durSecs = detail.durationSeconds > 0
              ? detail.durationSeconds
              : (detail.durationIso.isNotEmpty
                  ? Formatters.parseIsoDuration(detail.durationIso)
                  : item.durationSeconds);
          final next = (prev == null)
              ? VideoSnapshot(
                  playlistId: playlistId,
                  videoId: item.videoId,
                  videoUrl: 'https://www.youtube.com/watch?v=${item.videoId}',
                  position: item.position,
                  title: detail.title.isNotEmpty ? detail.title : item.title,
                  description: detail.description.isNotEmpty ? detail.description : item.description,
                  channelTitle:
                      detail.channelTitle.isNotEmpty ? detail.channelTitle : item.channelTitle,
                  channelId: detail.channelId.isNotEmpty ? detail.channelId : item.channelId,
                  publishedAt: detail.publishedAt,
                  addedToPlaylistAt: item.addedAt,
                  durationIso: detail.durationIso,
                  durationSeconds: durSecs,
                  viewCount: detail.viewCount,
                  likeCount: detail.likeCount,
                  tags: detail.tags,
                  categoryId: detail.categoryId,
                  license: detail.license,
                  status: VideoStatus.available,
                  statusReason: '',
                  firstSeenAt: now,
                  lastSeenAvailableAt: now,
                  lastCheckedAt: now,
                )
              : prev.copyWith(
                  position: item.position,
                  title: detail.title.isNotEmpty ? detail.title : prev.title,
                  description: detail.description.isNotEmpty ? detail.description : prev.description,
                  channelTitle:
                      detail.channelTitle.isNotEmpty ? detail.channelTitle : prev.channelTitle,
                  channelId: detail.channelId.isNotEmpty ? detail.channelId : prev.channelId,
                  publishedAt: detail.publishedAt ?? prev.publishedAt,
                  addedToPlaylistAt: item.addedAt ?? prev.addedToPlaylistAt,
                  durationIso: detail.durationIso.isNotEmpty ? detail.durationIso : prev.durationIso,
                  durationSeconds: durSecs > 0 ? durSecs : prev.durationSeconds,
                  viewCount: detail.viewCount > 0 ? detail.viewCount : prev.viewCount,
                  likeCount: detail.likeCount > 0 ? detail.likeCount : prev.likeCount,
                  tags: detail.tags.isNotEmpty ? detail.tags : prev.tags,
                  categoryId: detail.categoryId.isNotEmpty ? detail.categoryId : prev.categoryId,
                  license: detail.license.isNotEmpty ? detail.license : prev.license,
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
        } else if (prev != null) {
          // Smart sync fast path: healthy already-archived video skipped `player` call.
          updatedCount++;
          out.add(prev.copyWith(
            position: item.position,
            status: VideoStatus.available,
            statusReason: '',
            lastSeenAvailableAt: now,
            lastCheckedAt: now,
            clearDownedAt: true,
          ));
        } else {
          // Brand new video whose `player` call transiently failed: save basic browse metadata.
          newCount++;
          out.add(VideoSnapshot(
            playlistId: playlistId,
            videoId: item.videoId,
            videoUrl: 'https://www.youtube.com/watch?v=${item.videoId}',
            position: item.position,
            title: item.title,
            description: item.description,
            channelTitle: item.channelTitle,
            channelId: item.channelId,
            durationSeconds: item.durationSeconds,
            status: VideoStatus.available,
            firstSeenAt: now,
            lastSeenAvailableAt: now,
            lastCheckedAt: now,
          ));
        }
      } else {
        // Tombstone: NEVER overwrite previously archived metadata!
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
            status: detected.status,
            statusReason: detected.reason,
            firstSeenAt: now,
            lastCheckedAt: now,
            downedAt: now,
          ));
        } else {
          if (!prev.isDown) newlyDowned++;
          updatedCount++;
          out.add(prev.copyWith(
            position: item.position,
            status: detected.status,
            statusReason: detected.reason,
            lastCheckedAt: now,
            downedAt: prev.downedAt ?? now,
          ));
        }
      }
    }

    // Any previously archived video no longer present in the playlist is marked removed.
    for (final prev in existingVideos) {
      if (seenInPlaylist.contains(prev.videoId)) continue;
      if (!prev.isDown) newlyDowned++;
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
    required VideoSnapshot? prev,
  }) {
    final lowerTitle = item.title.toLowerCase().trim();
    if (lowerTitle == 'deleted video' ||
        lowerTitle == '[deleted video]' ||
        item.privacyStatus == 'privacyStatusUnspecified') {
      return (status: VideoStatus.deleted, reason: 'Deleted video on YouTube');
    }
    if (lowerTitle == 'private video' ||
        lowerTitle == '[private video]' ||
        item.privacyStatus == 'private') {
      return (status: VideoStatus.privateVideo, reason: 'Video was made private');
    }
    if (item.isUnplayable) {
      return (
        status: VideoStatus.unavailable,
        reason: item.unplayableReason.isNotEmpty
            ? item.unplayableReason
            : 'Unavailable on YouTube',
      );
    }
    if (detail != null) {
      final ps = detail.playabilityStatus.toUpperCase();
      if (ps != 'OK') {
        final lowerReason = detail.playabilityReason.toLowerCase();
        if (lowerReason.contains('private')) {
          return (status: VideoStatus.privateVideo, reason: detail.playabilityReason);
        }
        if (lowerReason.contains('removed') ||
            lowerReason.contains('deleted') ||
            lowerReason.contains('terminated')) {
          return (status: VideoStatus.deleted, reason: detail.playabilityReason);
        }
        if (lowerReason.contains('country') || lowerReason.contains('region')) {
          return (status: VideoStatus.regionBlocked, reason: detail.playabilityReason);
        }
        return (
          status: VideoStatus.unavailable,
          reason: detail.playabilityReason.isNotEmpty
              ? detail.playabilityReason
              : 'Playability status: $ps',
        );
      }
      return (status: VideoStatus.available, reason: '');
    }
    // No `player` response: trust smart-sync skip for healthy existing entries.
    if (prev != null && !prev.isDown) {
      return (status: VideoStatus.available, reason: '');
    }
    return (status: VideoStatus.available, reason: '');
  }

  Future<SyncSummary> syncPlaylist({
    required GoogleBrowserSession session,
    required PlaylistSnapshot playlist,
    bool deepRefresh = false,
    void Function(SyncProgress progress)? onProgress,
  }) async {
    final now = DateTime.now().toUtc();
    final beforeHash = await _localDb.computeSemanticHash();

    onProgress?.call(SyncProgress(
      stage: 'Reading playlist items...',
      playlistTitle: playlist.title,
      isRunning: true,
    ));

    final items = await _innertube.fetchPlaylistItems(
      session,
      playlist.playlistId,
      onProgress: (count) => onProgress?.call(SyncProgress(
        stage: 'Reading playlist items ($count found)...',
        playlistTitle: playlist.title,
        isRunning: true,
      )),
    );

    final existing = await _localDb.getVideosForPlaylist(playlist.playlistId);
    final existingById = {for (final v in existing) v.videoId: v};

    // Smart fast sync: call `player` ONLY for new videos, incomplete entries, or deepRefresh.
    final idsNeedingPlayer = <String>[];
    for (final item in items) {
      final lower = item.title.toLowerCase().trim();
      final isTombstone = lower == 'deleted video' ||
          lower == 'private video' ||
          lower == '[deleted video]' ||
          lower == '[private video]';
      if (isTombstone) continue;
      final prev = existingById[item.videoId];
      if (deepRefresh ||
          prev == null ||
          prev.description.isEmpty ||
          prev.publishedAt == null ||
          prev.durationSeconds == 0) {
        idsNeedingPlayer.add(item.videoId);
      }
    }

    Map<String, RawVideoDetails> detailsMap = const {};
    if (idsNeedingPlayer.isNotEmpty) {
      onProgress?.call(SyncProgress(
        stage: 'Fetching metadata (${idsNeedingPlayer.length} videos)...',
        playlistTitle: playlist.title,
        total: idsNeedingPlayer.length,
        isRunning: true,
      ));
      detailsMap = await _innertube.fetchVideoDetailsBatch(
        session,
        idsNeedingPlayer,
        onProgress: (done, total) => onProgress?.call(SyncProgress(
          stage: 'Fetching metadata...',
          playlistTitle: playlist.title,
          current: done,
          total: total,
          isRunning: true,
        )),
      );
    }

    final reconciled = reconcileSnapshots(
      playlistId: playlist.playlistId,
      existingVideos: existing,
      playlistItems: items,
      detailsMap: detailsMap,
      now: now,
    );

    final itemById = {for (final i in items) i.videoId: i};
    final updatedVideos = <VideoSnapshot>[];
    var thumbsSaved = 0;

    for (var idx = 0; idx < reconciled.videos.length; idx++) {
      var video = reconciled.videos[idx];

      if (!video.isDown && !video.hasThumbnail) {
        onProgress?.call(SyncProgress(
          stage: 'Archiving 640×480 thumbnails...',
          playlistTitle: playlist.title,
          current: idx + 1,
          total: reconciled.videos.length,
          newDowned: reconciled.newlyDowned,
          isRunning: true,
        ));
        final candidates = <String>[
          ...(detailsMap[video.videoId]?.thumbnailUrls ?? const []),
          ...(itemById[video.videoId]?.thumbnailUrls ?? const []),
        ];
        final asset = await _thumbnails.fetchAndCompress(
          videoId: video.videoId,
          candidateUrls: candidates,
        );
        if (asset != null) {
          await _thumbCache.write(video.videoId, asset.sha256, asset.bytes);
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

    final afterHash = await _localDb.computeSemanticHash();
    return SyncSummary(
      playlistId: playlist.playlistId,
      playlistTitle: savedPlaylist.title,
      totalVideos: updatedVideos.length,
      newVideos: reconciled.newCount,
      updatedVideos: reconciled.updatedCount,
      newlyDowned: reconciled.newlyDowned,
      thumbnailsSaved: thumbsSaved,
      semanticHash: afterHash,
      changed: afterHash != beforeHash,
    );
  }
}
