import 'dart:io';

/// Matching state for imported YouTube Music tracks resolved against Saavn.
enum MatchStatus {
  unmatched,
  matched,
  ambiguous,
  unavailable;

  static MatchStatus fromName(String? raw) {
    return MatchStatus.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => MatchStatus.unmatched,
    );
  }
}

/// Stores a media ID and optional offline files. JioSaavn IDs are namespaced
/// in [videoId] or stored independently in [matchedSaavnId] so imported
/// YouTube Music entries keep both IDs separate.
class TrackModel {
  const TrackModel({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    required this.durationSeconds,
    this.isLive = false,
    this.remotePlaybackAllowed = true,
    this.remoteDownloadAllowed = true,
    this.artistId,
    this.albumId,
    this.album,
    this.releaseYear,
    this.isrc,
    this.matchedSaavnId,
    this.matchStatus = MatchStatus.unmatched,
    this.localAudioPath,
    this.localCoverPath,
    this.downloadedAt,
  });

  final String videoId;
  final String title;
  final String artist;
  final String thumbnailUrl;
  final int durationSeconds;
  final bool isLive;
  final bool remotePlaybackAllowed;
  final bool remoteDownloadAllowed;
  final String? artistId;
  final String? albumId;
  final String? album;
  final int? releaseYear;
  final String? isrc;
  final String? matchedSaavnId;
  final MatchStatus matchStatus;

  bool get hasYouTubeId => RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId);

  String? get saavnId {
    if (matchedSaavnId != null && matchedSaavnId!.isNotEmpty) {
      return matchedSaavnId;
    }
    const prefix = 'jiosaavn:';
    if (!videoId.startsWith(prefix) || videoId.length == prefix.length) {
      return null;
    }
    return videoId.substring(prefix.length);
  }

  String? get backendId =>
      videoId.startsWith('qube:') ? videoId.substring(5) : null;

  String? get audiusId =>
      videoId.startsWith('audius:') ? videoId.substring(7) : null;

  bool get hasRemoteAudio => !isLive && remotePlaybackAllowed &&
      (saavnId != null || hasYouTubeId || backendId != null || audiusId != null);

  bool get canDownloadAudio =>
      hasRemoteAudio && remoteDownloadAllowed && audiusId == null;
  final String? localAudioPath;
  final String? localCoverPath;
  final DateTime? downloadedAt;

  Duration get duration => Duration(seconds: durationSeconds);

  /// True if a local audio file path is recorded and exists on disk.
  bool get hasLocalAudio =>
      localAudioPath != null &&
      localAudioPath!.isNotEmpty &&
      File(localAudioPath!).existsSync();

  /// True if a local cover image file exists on disk.
  bool get hasLocalCover =>
      localCoverPath != null &&
      localCoverPath!.isNotEmpty &&
      File(localCoverPath!).existsSync();

  TrackModel copyWith({
    String? videoId,
    String? title,
    String? artist,
    String? thumbnailUrl,
    int? durationSeconds,
    bool? remotePlaybackAllowed,
    bool? remoteDownloadAllowed,
    String? album,
    int? releaseYear,
    String? isrc,
    String? matchedSaavnId,
    bool clearMatchedSaavnId = false,
    MatchStatus? matchStatus,
    String? localAudioPath,
    String? localCoverPath,
    DateTime? downloadedAt,
    bool clearLocalPaths = false,
  }) {
    return TrackModel(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      isLive: isLive,
      remotePlaybackAllowed:
          remotePlaybackAllowed ?? this.remotePlaybackAllowed,
      remoteDownloadAllowed:
          remoteDownloadAllowed ?? this.remoteDownloadAllowed,
      artistId: artistId,
      albumId: albumId,
      album: album ?? this.album,
      releaseYear: releaseYear ?? this.releaseYear,
      isrc: isrc ?? this.isrc,
      matchedSaavnId: clearMatchedSaavnId
          ? null
          : (matchedSaavnId ?? this.matchedSaavnId),
      matchStatus: matchStatus ?? this.matchStatus,
      localAudioPath:
          clearLocalPaths ? null : (localAudioPath ?? this.localAudioPath),
      localCoverPath:
          clearLocalPaths ? null : (localCoverPath ?? this.localCoverPath),
      downloadedAt:
          clearLocalPaths ? null : (downloadedAt ?? this.downloadedAt),
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'videoId': videoId,
      'title': title,
      'artist': artist,
      'thumbnailUrl': thumbnailUrl,
      'durationSeconds': durationSeconds,
      'isLive': isLive,
      'remotePlaybackAllowed': remotePlaybackAllowed,
      'remoteDownloadAllowed': remoteDownloadAllowed,
      'artistId': artistId,
      'albumId': albumId,
      'album': album,
      'releaseYear': releaseYear,
      'isrc': isrc,
      'matchedSaavnId': matchedSaavnId,
      'matchStatus': matchStatus.name,
      'localAudioPath': localAudioPath,
      'localCoverPath': localCoverPath,
      'downloadedAt': downloadedAt?.toIso8601String(),
    };
  }

  factory TrackModel.fromMap(Map<dynamic, dynamic> map) {
    final downloadedAtRaw = map['downloadedAt'] as String?;
    return TrackModel(
      videoId: map['videoId'] as String? ?? '',
      title: map['title'] as String? ?? 'Unknown Title',
      artist: map['artist'] as String? ?? 'Unknown Artist',
      thumbnailUrl: map['thumbnailUrl'] as String? ?? '',
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      isLive: map['isLive'] == true,
      remotePlaybackAllowed: map['remotePlaybackAllowed'] != false,
      remoteDownloadAllowed: map['remoteDownloadAllowed'] != false,
      artistId: map['artistId'] as String?,
      albumId: map['albumId'] as String?,
      album: map['album'] as String?,
      releaseYear: (map['releaseYear'] as num?)?.toInt(),
      isrc: map['isrc'] as String?,
      matchedSaavnId: map['matchedSaavnId'] as String?,
      matchStatus: MatchStatus.fromName(map['matchStatus'] as String?),
      localAudioPath: map['localAudioPath'] as String?,
      localCoverPath: map['localCoverPath'] as String?,
      downloadedAt:
          downloadedAtRaw != null ? DateTime.tryParse(downloadedAtRaw) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrackModel &&
          runtimeType == other.runtimeType &&
          videoId == other.videoId;

  @override
  int get hashCode => videoId.hashCode;
}
