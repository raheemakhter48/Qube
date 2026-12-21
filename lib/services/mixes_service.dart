import '../models/playlist_model.dart';
import '../models/track_model.dart';
import 'recommendation_service.dart';
import 'youtube_service.dart';

/// Phase 02 local hybrid helper generating Daily Mixes, Discover, and
/// Song/Artist Radio with Phase 01 rule-based fallback when backend vectors
/// or interaction history are sparse.
class MixesService {
  MixesService({
    required RecommendationService recommender,
    required YoutubeService youtubeService,
  })  : _recommender = recommender,
        _youtube = youtubeService;

  final RecommendationService _recommender;
  final YoutubeService _youtube;

  /// Generates up to 4 artist-clustered Daily Mix playlists from eligible
  /// liked, downloaded, and playlist tracks.
  List<PlaylistModel> buildDailyMixes({
    required List<TrackModel> liked,
    required List<TrackModel> recent,
    required List<TrackModel> downloads,
  }) {
    final groups = <String, List<TrackModel>>{};
    final seenIds = <String>{};

    for (final track in [...liked, ...recent, ...downloads]) {
      if (track.isLive || (!track.hasRemoteAudio && !track.hasLocalAudio)) {
        continue;
      }
      if (!seenIds.add(track.videoId)) continue;
      final artistKey = RecommendationService.primaryArtistKey(track.artist);
      if (artistKey.isEmpty) continue;
      groups.putIfAbsent(artistKey, () => []).add(track);
    }

    final sorted = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    final mixes = <PlaylistModel>[];
    for (var i = 0; i < sorted.length && i < 4; i++) {
      final tracks = sorted[i].value.take(15).toList();
      final leadArtist = tracks.first.artist.split(',').first.trim();
      mixes.add(PlaylistModel(
        id: 'daily-mix:${i + 1}',
        name: 'Daily Mix ${i + 1} · $leadArtist',
        tracks: tracks,
        createdAt: DateTime.now(),
      ));
    }
    return mixes;
  }

  /// Generates a Song/Artist Radio queue using the existing recording-matching
  /// checks and Phase 01 rule-based ranker.
  Future<List<TrackModel>> buildSongRadio(
    TrackModel seed, {
    required List<TrackModel> liked,
    required List<TrackModel> recent,
    int limit = 15,
  }) async {
    final candidates = await _youtube.getRecommendations(seed);
    return _recommender.rankCandidates(
      candidates,
      liked: liked,
      recent: recent,
      excludeIds: {seed.videoId},
      excludeSaavnIds: {if (seed.saavnId != null) seed.saavnId!},
      limit: limit,
    );
  }
}
