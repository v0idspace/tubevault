import 'dart:typed_data';

enum VideoStatus {
  available,
  deleted,
  privateVideo,
  unavailable,
  regionBlocked,
  removedFromPlaylist;

  String get wireValue => switch (this) {
        VideoStatus.available => 'available',
        VideoStatus.deleted => 'deleted',
        VideoStatus.privateVideo => 'private',
        VideoStatus.unavailable => 'unavailable',
        VideoStatus.regionBlocked => 'region_blocked',
        VideoStatus.removedFromPlaylist => 'removed',
      };

  String get label => switch (this) {
        VideoStatus.available => 'Available',
        VideoStatus.deleted => 'Deleted',
        VideoStatus.privateVideo => 'Private',
        VideoStatus.unavailable => 'Unavailable',
        VideoStatus.regionBlocked => 'Region Blocked',
        VideoStatus.removedFromPlaylist => 'Removed',
      };

  bool get isDown => this != VideoStatus.available;

  static VideoStatus fromWire(String? raw) => switch (raw) {
        'deleted' => VideoStatus.deleted,
        'private' => VideoStatus.privateVideo,
        'unavailable' => VideoStatus.unavailable,
        'region_blocked' => VideoStatus.regionBlocked,
        'removed' => VideoStatus.removedFromPlaylist,
        _ => VideoStatus.available,
      };
}

class PlaylistSnapshot {
  const PlaylistSnapshot({
    required this.playlistId,
    required this.title,
    this.description = '',
    this.channelTitle = '',
    this.itemCount = 0,
    this.availableCount = 0,
    this.downedCount = 0,
    this.lastSyncedAt,
    this.isPinned = false,
  });

  final String playlistId;
  final String title;
  final String description;
  final String channelTitle;
  final int itemCount;
  final int availableCount;
  final int downedCount;
  final DateTime? lastSyncedAt;
  final bool isPinned;

  PlaylistSnapshot copyWith({
    String? title,
    String? description,
    String? channelTitle,
    int? itemCount,
    int? availableCount,
    int? downedCount,
    DateTime? lastSyncedAt,
    bool? isPinned,
  }) =>
      PlaylistSnapshot(
        playlistId: playlistId,
        title: title ?? this.title,
        description: description ?? this.description,
        channelTitle: channelTitle ?? this.channelTitle,
        itemCount: itemCount ?? this.itemCount,
        availableCount: availableCount ?? this.availableCount,
        downedCount: downedCount ?? this.downedCount,
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
        isPinned: isPinned ?? this.isPinned,
      );

  Map<String, Object?> toDbMap() => {
        'playlist_id': playlistId,
        'title': title,
        'description': description,
        'channel_title': channelTitle,
        'item_count': itemCount,
        'available_count': availableCount,
        'downed_count': downedCount,
        'last_synced_at': lastSyncedAt?.toUtc().toIso8601String(),
        'is_pinned': isPinned ? 1 : 0,
      };

  static PlaylistSnapshot fromDbMap(Map<String, Object?> m) => PlaylistSnapshot(
        playlistId: m['playlist_id'] as String,
        title: (m['title'] as String?) ?? '',
        description: (m['description'] as String?) ?? '',
        channelTitle: (m['channel_title'] as String?) ?? '',
        itemCount: (m['item_count'] as int?) ?? 0,
        availableCount: (m['available_count'] as int?) ?? 0,
        downedCount: (m['downed_count'] as int?) ?? 0,
        lastSyncedAt: _parseDate(m['last_synced_at']),
        isPinned: (m['is_pinned'] as int?) == 1,
      );
}

class VideoSnapshot {
  const VideoSnapshot({
    required this.playlistId,
    required this.videoId,
    required this.videoUrl,
    this.position = 0,
    required this.title,
    this.description = '',
    this.channelTitle = '',
    this.channelId = '',
    this.publishedAt,
    this.addedToPlaylistAt,
    this.durationIso = '',
    this.durationSeconds = 0,
    this.viewCount = 0,
    this.likeCount = 0,
    this.tags = const [],
    this.categoryId = '',
    this.license = '',
    this.regionBlocked = const [],
    this.status = VideoStatus.available,
    this.statusReason = '',
    required this.firstSeenAt,
    this.lastSeenAvailableAt,
    required this.lastCheckedAt,
    this.downedAt,
    this.thumbnailWidth = 0,
    this.thumbnailHeight = 0,
    this.thumbnailBytes = 0,
    this.thumbnailMime = 'image/jpeg',
    this.thumbnailSha256 = '',
  });

  final String playlistId;
  final String videoId;
  final String videoUrl;
  final int position;
  final String title;
  final String description;
  final String channelTitle;
  final String channelId;
  final DateTime? publishedAt;
  final DateTime? addedToPlaylistAt;
  final String durationIso;
  final int durationSeconds;
  final int viewCount;
  final int likeCount;
  final List<String> tags;
  final String categoryId;
  final String license;
  final List<String> regionBlocked;
  final VideoStatus status;
  final String statusReason;
  final DateTime firstSeenAt;
  final DateTime? lastSeenAvailableAt;
  final DateTime lastCheckedAt;
  final DateTime? downedAt;
  final int thumbnailWidth;
  final int thumbnailHeight;
  final int thumbnailBytes;
  final String thumbnailMime;
  final String thumbnailSha256;

  bool get isDown => status.isDown;
  bool get hasThumbnail => thumbnailSha256.isNotEmpty;

  VideoSnapshot copyWith({
    int? position,
    String? title,
    String? description,
    String? channelTitle,
    String? channelId,
    DateTime? publishedAt,
    DateTime? addedToPlaylistAt,
    String? durationIso,
    int? durationSeconds,
    int? viewCount,
    int? likeCount,
    List<String>? tags,
    String? categoryId,
    String? license,
    List<String>? regionBlocked,
    VideoStatus? status,
    String? statusReason,
    DateTime? lastSeenAvailableAt,
    DateTime? lastCheckedAt,
    DateTime? downedAt,
    bool clearDownedAt = false,
    int? thumbnailWidth,
    int? thumbnailHeight,
    int? thumbnailBytes,
    String? thumbnailMime,
    String? thumbnailSha256,
  }) =>
      VideoSnapshot(
        playlistId: playlistId,
        videoId: videoId,
        videoUrl: videoUrl,
        position: position ?? this.position,
        title: title ?? this.title,
        description: description ?? this.description,
        channelTitle: channelTitle ?? this.channelTitle,
        channelId: channelId ?? this.channelId,
        publishedAt: publishedAt ?? this.publishedAt,
        addedToPlaylistAt: addedToPlaylistAt ?? this.addedToPlaylistAt,
        durationIso: durationIso ?? this.durationIso,
        durationSeconds: durationSeconds ?? this.durationSeconds,
        viewCount: viewCount ?? this.viewCount,
        likeCount: likeCount ?? this.likeCount,
        tags: tags ?? this.tags,
        categoryId: categoryId ?? this.categoryId,
        license: license ?? this.license,
        regionBlocked: regionBlocked ?? this.regionBlocked,
        status: status ?? this.status,
        statusReason: statusReason ?? this.statusReason,
        firstSeenAt: firstSeenAt,
        lastSeenAvailableAt: lastSeenAvailableAt ?? this.lastSeenAvailableAt,
        lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
        downedAt: clearDownedAt ? null : (downedAt ?? this.downedAt),
        thumbnailWidth: thumbnailWidth ?? this.thumbnailWidth,
        thumbnailHeight: thumbnailHeight ?? this.thumbnailHeight,
        thumbnailBytes: thumbnailBytes ?? this.thumbnailBytes,
        thumbnailMime: thumbnailMime ?? this.thumbnailMime,
        thumbnailSha256: thumbnailSha256 ?? this.thumbnailSha256,
      );

  Map<String, Object?> toDbMap() => {
        'playlist_id': playlistId,
        'video_id': videoId,
        'video_url': videoUrl,
        'position': position,
        'title': title,
        'description': description,
        'channel_title': channelTitle,
        'channel_id': channelId,
        'published_at': publishedAt?.toUtc().toIso8601String(),
        'added_to_playlist_at': addedToPlaylistAt?.toUtc().toIso8601String(),
        'duration_iso': durationIso,
        'duration_seconds': durationSeconds,
        'view_count': viewCount,
        'like_count': likeCount,
        'tags': tags.join('\u001f'),
        'category_id': categoryId,
        'license': license,
        'region_blocked': regionBlocked.join(','),
        'status': status.wireValue,
        'status_reason': statusReason,
        'first_seen_at': firstSeenAt.toUtc().toIso8601String(),
        'last_seen_available_at': lastSeenAvailableAt?.toUtc().toIso8601String(),
        'last_checked_at': lastCheckedAt.toUtc().toIso8601String(),
        'downed_at': downedAt?.toUtc().toIso8601String(),
        'thumbnail_width': thumbnailWidth,
        'thumbnail_height': thumbnailHeight,
        'thumbnail_bytes': thumbnailBytes,
        'thumbnail_mime': thumbnailMime,
        'thumbnail_sha256': thumbnailSha256,
      };

  static VideoSnapshot fromDbMap(Map<String, Object?> m) {
    final tagsRaw = (m['tags'] as String?) ?? '';
    final regionRaw = (m['region_blocked'] as String?) ?? '';
    return VideoSnapshot(
      playlistId: m['playlist_id'] as String,
      videoId: m['video_id'] as String,
      videoUrl: (m['video_url'] as String?) ??
          'https://www.youtube.com/watch?v=${m['video_id']}',
      position: (m['position'] as int?) ?? 0,
      title: (m['title'] as String?) ?? '',
      description: (m['description'] as String?) ?? '',
      channelTitle: (m['channel_title'] as String?) ?? '',
      channelId: (m['channel_id'] as String?) ?? '',
      publishedAt: _parseDate(m['published_at']),
      addedToPlaylistAt: _parseDate(m['added_to_playlist_at']),
      durationIso: (m['duration_iso'] as String?) ?? '',
      durationSeconds: (m['duration_seconds'] as int?) ?? 0,
      viewCount: (m['view_count'] as int?) ?? 0,
      likeCount: (m['like_count'] as int?) ?? 0,
      tags: tagsRaw.isEmpty ? const [] : tagsRaw.split('\u001f'),
      categoryId: (m['category_id'] as String?) ?? '',
      license: (m['license'] as String?) ?? '',
      regionBlocked: regionRaw.isEmpty ? const [] : regionRaw.split(','),
      status: VideoStatus.fromWire(m['status'] as String?),
      statusReason: (m['status_reason'] as String?) ?? '',
      firstSeenAt: _parseDate(m['first_seen_at']) ?? DateTime.now().toUtc(),
      lastSeenAvailableAt: _parseDate(m['last_seen_available_at']),
      lastCheckedAt: _parseDate(m['last_checked_at']) ?? DateTime.now().toUtc(),
      downedAt: _parseDate(m['downed_at']),
      thumbnailWidth: (m['thumbnail_width'] as int?) ?? 0,
      thumbnailHeight: (m['thumbnail_height'] as int?) ?? 0,
      thumbnailBytes: (m['thumbnail_bytes'] as int?) ?? 0,
      thumbnailMime: (m['thumbnail_mime'] as String?) ?? 'image/jpeg',
      thumbnailSha256: (m['thumbnail_sha256'] as String?) ?? '',
    );
  }
}

class ThumbnailAsset {
  const ThumbnailAsset({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sha256,
    this.contentType = 'image/jpeg',
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final String sha256;
  final String contentType;
}

class SyncProgress {
  const SyncProgress({
    required this.stage,
    this.playlistTitle = '',
    this.current = 0,
    this.total = 0,
    this.newDowned = 0,
    this.isRunning = false,
    this.error,
  });

  final String stage;
  final String playlistTitle;
  final int current;
  final int total;
  final int newDowned;
  final bool isRunning;
  final String? error;

  double get fraction => total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;
}

class SyncSummary {
  const SyncSummary({
    required this.playlistId,
    required this.playlistTitle,
    required this.totalVideos,
    required this.newVideos,
    required this.updatedVideos,
    required this.newlyDowned,
    required this.thumbnailsSaved,
    required this.firestoreSynced,
  });

  final String playlistId;
  final String playlistTitle;
  final int totalVideos;
  final int newVideos;
  final int updatedVideos;
  final int newlyDowned;
  final int thumbnailsSaved;
  final bool firestoreSynced;
}

enum UploadStatus {
  queued,
  converting,
  uploading,
  succeeded,
  skippedDuplicate,
  unsupported,
  failed,
  pausedAuth;

  String get label => switch (this) {
        UploadStatus.queued => 'Queued',
        UploadStatus.converting => 'Converting → 320k M4A',
        UploadStatus.uploading => 'Uploading',
        UploadStatus.succeeded => 'Uploaded',
        UploadStatus.skippedDuplicate => 'Duplicate (Skipped)',
        UploadStatus.unsupported => 'Unsupported',
        UploadStatus.failed => 'Failed',
        UploadStatus.pausedAuth => 'Session Expired',
      };
}

class UploadItem {
  const UploadItem({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.sha256 = '',
    this.progress = 0.0,
    this.status = UploadStatus.queued,
    this.errorMessage = '',
    this.selected = true,
    this.inCloudLibrary = false,
    this.localPath = '',
  });

  final String path;
  final String fileName;
  final int sizeBytes;
  final String title;
  final String artist;
  final String album;
  final String sha256;
  final double progress;
  final UploadStatus status;
  final String errorMessage;
  final bool selected;
  final bool inCloudLibrary;
  final String localPath;

  String get displayTitle => title.isNotEmpty ? title : fileName;

  UploadItem copyWith({
    String? title,
    String? artist,
    String? album,
    String? sha256,
    double? progress,
    UploadStatus? status,
    String? errorMessage,
    bool? selected,
    bool? inCloudLibrary,
    String? localPath,
  }) =>
      UploadItem(
        path: path,
        fileName: fileName,
        sizeBytes: sizeBytes,
        title: title ?? this.title,
        artist: artist ?? this.artist,
        album: album ?? this.album,
        sha256: sha256 ?? this.sha256,
        progress: progress ?? this.progress,
        status: status ?? this.status,
        errorMessage: errorMessage ?? this.errorMessage,
        selected: selected ?? this.selected,
        inCloudLibrary: inCloudLibrary ?? this.inCloudLibrary,
        localPath: localPath ?? this.localPath,
      );
}

class CloudUploadedTrack {
  const CloudUploadedTrack({
    required this.entityId,
    required this.videoId,
    required this.title,
    this.artist = '',
    this.album = '',
    this.duration = '',
    this.thumbnailUrl = '',
  });

  final String entityId;
  final String videoId;
  final String title;
  final String artist;
  final String album;
  final String duration;
  final String thumbnailUrl;
}

class OAuthCredentials {
  const OAuthCredentials({
    required this.accessToken,
    this.refreshToken = '',
    required this.expiresAt,
    this.email = '',
    this.scopes = const [],
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String email;
  final List<String> scopes;

  bool get isExpired =>
      DateTime.now().toUtc().isAfter(expiresAt.subtract(const Duration(seconds: 60)));

  Map<String, Object?> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt.toUtc().toIso8601String(),
        'email': email,
        'scopes': scopes,
      };

  static OAuthCredentials fromJson(Map<String, Object?> json) => OAuthCredentials(
        accessToken: (json['accessToken'] as String?) ?? '',
        refreshToken: (json['refreshToken'] as String?) ?? '',
        expiresAt:
            _parseDate(json['expiresAt']) ?? DateTime.now().toUtc().add(const Duration(hours: 1)),
        email: (json['email'] as String?) ?? '',
        scopes: (json['scopes'] as List<Object?>?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
      );
}

class YtmBrowserAuth {
  const YtmBrowserAuth({
    required this.cookie,
    this.authUser = '0',
    this.origin = 'https://music.youtube.com',
    this.visitorId = '',
    this.userAgent =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:132.0) Gecko/20100101 Firefox/132.0',
  });

  final String cookie;
  final String authUser;
  final String origin;
  final String visitorId;
  final String userAgent;

  Map<String, Object?> toJson() => {
        'cookie': cookie,
        'authUser': authUser,
        'origin': origin,
        'visitorId': visitorId,
        'userAgent': userAgent,
      };

  static YtmBrowserAuth fromJson(Map<String, Object?> json) => YtmBrowserAuth(
        cookie: (json['cookie'] as String?) ?? '',
        authUser: (json['authUser'] as String?) ?? '0',
        origin: (json['origin'] as String?) ?? 'https://music.youtube.com',
        visitorId: (json['visitorId'] as String?) ?? '',
        userAgent: (json['userAgent'] as String?) ??
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:132.0) Gecko/20100101 Firefox/132.0',
      );
}

class FirebaseProjectInfo {
  const FirebaseProjectInfo({
    required this.projectId,
    required this.displayName,
    this.isFirebaseEnabled = true,
  });

  final String projectId;
  final String displayName;
  final bool isFirebaseEnabled;
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value.toUtc();
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toUtc();
  }
  return null;
}
