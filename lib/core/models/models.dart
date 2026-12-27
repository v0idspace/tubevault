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

class RawPlaylistItem {
  const RawPlaylistItem({
    required this.videoId,
    required this.position,
    required this.title,
    required this.description,
    required this.privacyStatus,
    this.channelTitle = '',
    this.channelId = '',
    this.addedAt,
    this.durationSeconds = 0,
    this.isUnplayable = false,
    this.unplayableReason = '',
    this.thumbnailUrls = const [],
  });

  final String videoId;
  final int position;
  final String title;
  final String description;
  final String privacyStatus;
  final String channelTitle;
  final String channelId;
  final DateTime? addedAt;
  final int durationSeconds;
  final bool isUnplayable;
  final String unplayableReason;
  final List<String> thumbnailUrls;
}

class RawVideoDetails {
  const RawVideoDetails({
    required this.videoId,
    required this.title,
    required this.description,
    required this.channelTitle,
    required this.channelId,
    this.publishedAt,
    this.durationIso = '',
    this.durationSeconds = 0,
    this.viewCount = 0,
    this.likeCount = 0,
    this.tags = const [],
    this.categoryId = '',
    this.license = '',
    this.privacyStatus = 'public',
    this.playabilityStatus = 'OK',
    this.playabilityReason = '',
    this.thumbnailUrls = const [],
  });

  final String videoId;
  final String title;
  final String description;
  final String channelTitle;
  final String channelId;
  final DateTime? publishedAt;
  final String durationIso;
  final int durationSeconds;
  final int viewCount;
  final int likeCount;
  final List<String> tags;
  final String categoryId;
  final String license;
  final String privacyStatus;
  final String playabilityStatus;
  final String playabilityReason;
  final List<String> thumbnailUrls;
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

  /// True when the snapshot holds real video metadata rather than a tombstone stub.
  bool get hasRichMetadata {
    final lt = title.trim().toLowerCase();
    if (lt.isEmpty ||
        lt == 'deleted video' ||
        lt == 'private video' ||
        lt == 'unavailable' ||
        lt == 'deleted' ||
        lt == 'private') {
      return false;
    }
    return description.isNotEmpty ||
        publishedAt != null ||
        thumbnailSha256.isNotEmpty ||
        channelTitle.isNotEmpty;
  }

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
    required this.semanticHash,
    required this.changed,
  });

  final String playlistId;
  final String playlistTitle;
  final int totalVideos;
  final int newVideos;
  final int updatedVideos;
  final int newlyDowned;
  final int thumbnailsSaved;
  final String semanticHash;
  final bool changed;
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

/// Unified browser session powering ALL TubeVault v2.0 features from a single login:
/// - `musicCookie`: `https://music.youtube.com` (YT Music uploads & cloud library dedup)
/// - `youtubeCookie`: `https://www.youtube.com` (InnerTube playlist archiving; falls back to `musicCookie`)
/// - `driveCookie`: `https://drive.google.com` (optional Drive backend sync; separate `driveAuthUser`)
class GoogleBrowserSession {
  const GoogleBrowserSession({
    required this.musicCookie,
    this.youtubeCookie = '',
    this.driveCookie = '',
    this.driveApiKey = '',
    this.ytmAuthUser = '0',
    this.driveAuthUser = '0',
    this.origin = 'https://music.youtube.com',
    this.visitorId = '',
    this.userAgent = defaultUserAgent,
    this.capturedAt,
  });

  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:132.0) Gecko/20100101 Firefox/132.0';

  final String musicCookie;
  final String youtubeCookie;
  final String driveCookie;
  final String driveApiKey;
  final String ytmAuthUser;
  final String driveAuthUser;
  final String origin;
  final String visitorId;
  final String userAgent;
  final DateTime? capturedAt;

  /// Effective cookie jar for `www.youtube.com` InnerTube calls.
  String get effectiveYoutubeCookie => youtubeCookie.isNotEmpty ? youtubeCookie : musicCookie;

  bool get hasMusic => musicCookie.isNotEmpty;
  bool get hasYoutube => effectiveYoutubeCookie.isNotEmpty;
  bool get hasDrive => driveCookie.isNotEmpty;

  GoogleBrowserSession copyWith({
    String? musicCookie,
    String? youtubeCookie,
    String? driveCookie,
    String? driveApiKey,
    String? ytmAuthUser,
    String? driveAuthUser,
    String? origin,
    String? visitorId,
    String? userAgent,
    DateTime? capturedAt,
  }) =>
      GoogleBrowserSession(
        musicCookie: musicCookie ?? this.musicCookie,
        youtubeCookie: youtubeCookie ?? this.youtubeCookie,
        driveCookie: driveCookie ?? this.driveCookie,
        driveApiKey: driveApiKey ?? this.driveApiKey,
        ytmAuthUser: ytmAuthUser ?? this.ytmAuthUser,
        driveAuthUser: driveAuthUser ?? this.driveAuthUser,
        origin: origin ?? this.origin,
        visitorId: visitorId ?? this.visitorId,
        userAgent: userAgent ?? this.userAgent,
        capturedAt: capturedAt ?? this.capturedAt,
      );

  Map<String, Object?> toJson() => {
        'musicCookie': musicCookie,
        'youtubeCookie': youtubeCookie,
        'driveCookie': driveCookie,
        'driveApiKey': driveApiKey,
        'ytmAuthUser': ytmAuthUser,
        'driveAuthUser': driveAuthUser,
        'origin': origin,
        'visitorId': visitorId,
        'userAgent': userAgent,
        'capturedAt': capturedAt?.toUtc().toIso8601String(),
      };

  /// Transparently reads both v2 `GoogleBrowserSession` JSON and v1 `YtmBrowserAuth` JSON.
  static GoogleBrowserSession fromJson(Map<String, Object?> json) {
    final music = (json['musicCookie'] as String?) ?? (json['cookie'] as String?) ?? '';
    final ytmUser = (json['ytmAuthUser'] as String?) ?? (json['authUser'] as String?) ?? '0';
    return GoogleBrowserSession(
      musicCookie: music,
      youtubeCookie: (json['youtubeCookie'] as String?) ?? '',
      driveCookie: (json['driveCookie'] as String?) ?? '',
      driveApiKey: (json['driveApiKey'] as String?) ?? '',
      ytmAuthUser: ytmUser.trim().isEmpty ? '0' : ytmUser.trim(),
      driveAuthUser: ((json['driveAuthUser'] as String?) ?? '0').trim().isEmpty
          ? '0'
          : ((json['driveAuthUser'] as String?) ?? '0').trim(),
      origin: (json['origin'] as String?) ?? 'https://music.youtube.com',
      visitorId: (json['visitorId'] as String?) ?? '',
      userAgent: ((json['userAgent'] as String?) ?? '').isNotEmpty
          ? (json['userAgent'] as String)
          : defaultUserAgent,
      capturedAt: _parseDate(json['capturedAt']),
    );
  }
}

class BackupConfig {
  const BackupConfig({
    this.localArchivePath = '',
    this.localArchiveUri = '',
    this.localArchiveSizeBytes = 0,
    this.localSemanticHash = '',
    this.localUpdatedAt,
    this.driveSyncEnabled = false,
    this.driveFolderId = '',
    this.driveFileId = '',
    this.driveSyncedSemanticHash = '',
    this.driveSyncedModifiedTime = '',
    this.driveLastSyncedAt,
  });

  final String localArchivePath;
  final String localArchiveUri;
  final int localArchiveSizeBytes;
  final String localSemanticHash;
  final DateTime? localUpdatedAt;
  final bool driveSyncEnabled;
  final String driveFolderId;
  final String driveFileId;
  final String driveSyncedSemanticHash;
  final String driveSyncedModifiedTime;
  final DateTime? driveLastSyncedAt;

  BackupConfig copyWith({
    String? localArchivePath,
    String? localArchiveUri,
    int? localArchiveSizeBytes,
    String? localSemanticHash,
    DateTime? localUpdatedAt,
    bool? driveSyncEnabled,
    String? driveFolderId,
    String? driveFileId,
    String? driveSyncedSemanticHash,
    String? driveSyncedModifiedTime,
    DateTime? driveLastSyncedAt,
  }) =>
      BackupConfig(
        localArchivePath: localArchivePath ?? this.localArchivePath,
        localArchiveUri: localArchiveUri ?? this.localArchiveUri,
        localArchiveSizeBytes: localArchiveSizeBytes ?? this.localArchiveSizeBytes,
        localSemanticHash: localSemanticHash ?? this.localSemanticHash,
        localUpdatedAt: localUpdatedAt ?? this.localUpdatedAt,
        driveSyncEnabled: driveSyncEnabled ?? this.driveSyncEnabled,
        driveFolderId: driveFolderId ?? this.driveFolderId,
        driveFileId: driveFileId ?? this.driveFileId,
        driveSyncedSemanticHash: driveSyncedSemanticHash ?? this.driveSyncedSemanticHash,
        driveSyncedModifiedTime: driveSyncedModifiedTime ?? this.driveSyncedModifiedTime,
        driveLastSyncedAt: driveLastSyncedAt ?? this.driveLastSyncedAt,
      );

  Map<String, Object?> toJson() => {
        'localArchivePath': localArchivePath,
        'localArchiveUri': localArchiveUri,
        'localArchiveSizeBytes': localArchiveSizeBytes,
        'localSemanticHash': localSemanticHash,
        'localUpdatedAt': localUpdatedAt?.toUtc().toIso8601String(),
        'driveSyncEnabled': driveSyncEnabled,
        'driveFolderId': driveFolderId,
        'driveFileId': driveFileId,
        'driveSyncedSemanticHash': driveSyncedSemanticHash,
        'driveSyncedModifiedTime': driveSyncedModifiedTime,
        'driveLastSyncedAt': driveLastSyncedAt?.toUtc().toIso8601String(),
      };

  static BackupConfig fromJson(Map<String, Object?> json) => BackupConfig(
        localArchivePath: (json['localArchivePath'] as String?) ?? '',
        localArchiveUri: (json['localArchiveUri'] as String?) ?? '',
        localArchiveSizeBytes: (json['localArchiveSizeBytes'] as num?)?.toInt() ?? 0,
        localSemanticHash: (json['localSemanticHash'] as String?) ?? '',
        localUpdatedAt: _parseDate(json['localUpdatedAt']),
        driveSyncEnabled: (json['driveSyncEnabled'] as bool?) ?? false,
        driveFolderId: (json['driveFolderId'] as String?) ?? '',
        driveFileId: (json['driveFileId'] as String?) ?? '',
        driveSyncedSemanticHash: (json['driveSyncedSemanticHash'] as String?) ?? '',
        driveSyncedModifiedTime: (json['driveSyncedModifiedTime'] as String?) ?? '',
        driveLastSyncedAt: _parseDate(json['driveLastSyncedAt']),
      );
}

class ArchiveManifest {
  const ArchiveManifest({
    required this.schemaVersion,
    required this.appVersion,
    required this.semanticHash,
    required this.exportedAt,
    required this.playlistCount,
    required this.videoCount,
    required this.thumbCount,
    required this.missingThumbCount,
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String appVersion;
  final String semanticHash;
  final DateTime exportedAt;
  final int playlistCount;
  final int videoCount;
  final int thumbCount;
  final int missingThumbCount;

  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'appVersion': appVersion,
        'semanticHash': semanticHash,
        'exportedAt': exportedAt.toUtc().toIso8601String(),
        'playlistCount': playlistCount,
        'videoCount': videoCount,
        'thumbCount': thumbCount,
        'missingThumbCount': missingThumbCount,
      };

  static ArchiveManifest fromJson(Map<String, Object?> json) {
    final schema = (json['schemaVersion'] as num?)?.toInt() ?? 0;
    if (schema != currentSchemaVersion) {
      throw FormatException('Unsupported archive schemaVersion: $schema');
    }
    return ArchiveManifest(
      schemaVersion: schema,
      appVersion: (json['appVersion'] as String?) ?? '',
      semanticHash: (json['semanticHash'] as String?) ?? '',
      exportedAt: _parseDate(json['exportedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      playlistCount: (json['playlistCount'] as num?)?.toInt() ?? 0,
      videoCount: (json['videoCount'] as num?)?.toInt() ?? 0,
      thumbCount: (json['thumbCount'] as num?)?.toInt() ?? 0,
      missingThumbCount: (json['missingThumbCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class DriveFileInfo {
  const DriveFileInfo({
    required this.fileId,
    required this.name,
    this.sizeBytes = 0,
    this.modifiedTime = '',
    this.md5Checksum = '',
  });

  final String fileId;
  final String name;
  final int sizeBytes;
  final String modifiedTime;
  final String md5Checksum;
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value.toUtc();
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toUtc();
  }
  return null;
}
