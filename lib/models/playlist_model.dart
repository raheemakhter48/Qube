import 'track_model.dart';

/// Represents a user-created playlist stored locally in Hive.
class PlaylistModel {
  const PlaylistModel({
    required this.id,
    required this.name,
    required this.tracks,
    required this.createdAt,
  });

  final String id;
  final String name;
  final List<TrackModel> tracks;
  final DateTime createdAt;

  bool get isYoutubeImport => id.startsWith('youtube-playlist:');

  PlaylistModel copyWith({
    String? id,
    String? name,
    List<TrackModel>? tracks,
    DateTime? createdAt,
  }) {
    return PlaylistModel(
      id: id ?? this.id,
      name: name ?? this.name,
      tracks: tracks ?? this.tracks,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'tracks': tracks.map((t) => t.toMap()).toList(),
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory PlaylistModel.fromMap(Map<dynamic, dynamic> map) {
    final rawTracks = map['tracks'] as List<dynamic>? ?? const [];
    final createdAtRaw = map['createdAt'] as String?;
    return PlaylistModel(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Untitled Playlist',
      tracks: rawTracks
          .whereType<Map<dynamic, dynamic>>()
          .map(TrackModel.fromMap)
          .toList(),
      createdAt: createdAtRaw != null
          ? (DateTime.tryParse(createdAtRaw) ?? DateTime.now())
          : DateTime.now(),
    );
  }
}
