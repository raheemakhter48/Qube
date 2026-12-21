import '../models/track_model.dart';
import 'saavn_match_service.dart';
import 'storage_service.dart';

enum RecommendationFeedback {
  play(1),
  complete50(3),
  complete90(5),
  repeat(7),
  save(8),
  like(10),
  skipEarly(-6),
  skipMid(-3),
  dislike(-10),
  blockArtist(-10);

  const RecommendationFeedback(this.reward);
  final int reward;
}

class TastePreferences {
  const TastePreferences({
    this.languages = const [],
    this.genres = const [],
    this.favoriteArtists = const [],
    this.blockedArtists = const [],
  });

  final List<String> languages;
  final List<String> genres;
  final List<String> favoriteArtists;
  final List<String> blockedArtists;

  TastePreferences copyWith({
    List<String>? languages,
    List<String>? genres,
    List<String>? favoriteArtists,
    List<String>? blockedArtists,
  }) {
    return TastePreferences(
      languages: languages ?? this.languages,
      genres: genres ?? this.genres,
      favoriteArtists: favoriteArtists ?? this.favoriteArtists,
      blockedArtists: blockedArtists ?? this.blockedArtists,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'languages': languages,
        'genres': genres,
        'favoriteArtists': favoriteArtists,
        'blockedArtists': blockedArtists,
      };

  factory TastePreferences.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const TastePreferences();
    List<String> readList(String key) {
      final raw = map[key];
      if (raw is! List) return const [];
      return raw.whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    }

    return TastePreferences(
      languages: readList('languages'),
      genres: readList('genres'),
      favoriteArtists: readList('favoriteArtists'),
      blockedArtists: readList('blockedArtists'),
    );
  }
}

class RecommendationMetrics {
  const RecommendationMetrics({
    this.plays = 0,
    this.skips = 0,
    this.completions = 0,
    this.lastLatencyMs = 0,
    this.lastDiversity = 1.0,
  });

  final int plays;
  final int skips;
  final int completions;
  final int lastLatencyMs;
  final double lastDiversity;

  double get skipRate => plays == 0 ? 0.0 : (skips / plays).clamp(0.0, 1.0);
  double get completionRate =>
      plays == 0 ? 0.0 : (completions / plays).clamp(0.0, 1.0);
}

/// Phase 01 Rule-Based Recommendation Engine (MVP).
///
/// Uses dual EMA profiles (short-term alpha = 0.30, long-term alpha = 0.02)
/// and the blueprint ranking formula:
///   S = 0.30U + 0.25C + 0.20A + 0.10M + 0.10T + 0.05N - P
class RecommendationService {
  RecommendationService(this._storage);

  static const double shortTermAlpha = 0.30;
  static const double longTermAlpha = 0.02;

  final StorageService _storage;
  final Map<String, double> _sessionWeights = {};
  Map<String, double>? _longTermWeights;
  Set<String>? _dislikedTrackIds;
  RecommendationMetrics _metrics = const RecommendationMetrics();

  RecommendationMetrics get metrics => _metrics;

  TastePreferences get preferences => _storage.getTastePreferences();

  Future<void> savePreferences(TastePreferences prefs) async {
    await _storage.saveTastePreferences(prefs);
  }

  Map<String, double> _loadLongTerm() {
    return _longTermWeights ??= _storage.getLongTermTasteWeights();
  }

  Set<String> _loadDisliked() {
    return _dislikedTrackIds ??= _storage.getDislikedTrackIds();
  }

  static String primaryArtistKey(String artist) {
    final first = artist.split(',').first.trim();
    return SaavnMatchService.normalize(first);
  }

  double _clamp01(double value) => value.clamp(0.0, 1.0).toDouble();

  Future<void> recordFeedback(
    TrackModel track,
    RecommendationFeedback feedback,
  ) async {
    final artistKey = primaryArtistKey(track.artist);
    final featureKeys = <String>[
      if (artistKey.isNotEmpty) 'artist:$artistKey',
    ];
    final signal = _clamp01((feedback.reward + 10) / 20.0);

    for (final key in featureKeys) {
      final prevSession = _sessionWeights[key] ?? 0.0;
      _sessionWeights[key] =
          (1 - shortTermAlpha) * prevSession + shortTermAlpha * signal;
    }

    final longTerm = _loadLongTerm();
    for (final key in featureKeys) {
      final prevLong = longTerm[key] ?? 0.0;
      longTerm[key] =
          (1 - longTermAlpha) * prevLong + longTermAlpha * signal;
    }
    await _storage.saveLongTermTasteWeights(longTerm);

    final disliked = _loadDisliked();
    if (feedback == RecommendationFeedback.dislike) {
      disliked.add(track.videoId);
      await _storage.saveDislikedTrackIds(disliked);
    } else if (feedback == RecommendationFeedback.like) {
      if (disliked.remove(track.videoId)) {
        await _storage.saveDislikedTrackIds(disliked);
      }
    } else if (feedback == RecommendationFeedback.blockArtist) {
      final artistName = track.artist.split(',').first.trim();
      final current = preferences;
      final exists = current.blockedArtists
          .any((a) => primaryArtistKey(a) == artistKey);
      if (artistName.isNotEmpty && !exists) {
        await savePreferences(
          current.copyWith(blockedArtists: [...current.blockedArtists, artistName]),
        );
      }
    }

    // Update lightweight Phase 01 evaluation metrics.
    _metrics = RecommendationMetrics(
      plays: _metrics.plays +
          (feedback == RecommendationFeedback.play ? 1 : 0),
      skips: _metrics.skips +
          (feedback == RecommendationFeedback.skipEarly ||
                  feedback == RecommendationFeedback.skipMid
              ? 1
              : 0),
      completions: _metrics.completions +
          (feedback == RecommendationFeedback.complete90 ? 1 : 0),
      lastLatencyMs: _metrics.lastLatencyMs,
      lastDiversity: _metrics.lastDiversity,
    );
  }

  Future<void> resetPersonalization() async {
    _sessionWeights.clear();
    _longTermWeights = {};
    _dislikedTrackIds = {};
    _metrics = const RecommendationMetrics();
    await _storage.resetPersonalization();
  }

  /// Picks the best cold-start seed query from preferences, recent plays,
  /// liked artists, or regional trending fallback.
  String resolveSeed({
    required List<TrackModel> recent,
    required List<TrackModel> liked,
    required List<TrackModel> playlistTracks,
  }) {
    final prefs = preferences;
    final blocked = prefs.blockedArtists.map(primaryArtistKey).toSet();

    for (final track in [...recent, ...liked.reversed, ...playlistTracks]) {
      final artist = track.artist.split(',').first.trim();
      if (artist.isNotEmpty &&
          artist.toLowerCase() != 'unknown artist' &&
          !blocked.contains(primaryArtistKey(artist))) {
        return artist;
      }
    }
    if (prefs.favoriteArtists.isNotEmpty) return prefs.favoriteArtists.first;
    if (prefs.languages.isNotEmpty) return '${prefs.languages.first} hits';
    if (prefs.genres.isNotEmpty) return '${prefs.genres.first} music';
    return 'Punjabi hits';
  }

  /// Filters unavailable, blocked, disliked, and repeated tracks, then ranks
  /// using `S = 0.30U + 0.25C + 0.20A + 0.10M + 0.10T + 0.05N - P`.
  List<TrackModel> rankCandidates(
    List<TrackModel> candidates, {
    required List<TrackModel> liked,
    required List<TrackModel> recent,
    Set<String> excludeIds = const {},
    Set<String> excludeSaavnIds = const {},
    String? mood,
    int limit = 12,
  }) {
    final stopwatch = Stopwatch()..start();
    final prefs = preferences;
    final longTerm = _loadLongTerm();
    final disliked = _loadDisliked();
    final blocked = prefs.blockedArtists.map(primaryArtistKey).toSet();

    final favoriteArtists = <String>{
      ...prefs.favoriteArtists.map(primaryArtistKey),
      ...liked.map((t) => primaryArtistKey(t.artist)),
    };

    final recentArtistCounts = <String, int>{};
    for (final track in recent.take(12)) {
      final key = primaryArtistKey(track.artist);
      recentArtistCounts[key] = (recentArtistCounts[key] ?? 0) + 1;
    }

    final hour = DateTime.now().hour;
    final isNight = hour >= 22 || hour <= 5;
    final moodKey = mood == null ? '' : SaavnMatchService.normalize(mood);

    final seenKeys = <String>{};
    final scored = <({TrackModel track, double score})>[];

    for (final track in candidates) {
      if (track.isLive || !track.hasRemoteAudio) continue;
      if (excludeIds.contains(track.videoId)) continue;
      if (track.saavnId != null && excludeSaavnIds.contains(track.saavnId)) {
        continue;
      }
      if (disliked.contains(track.videoId)) continue;
      final artistKey = primaryArtistKey(track.artist);
      if (blocked.contains(artistKey)) continue;

      final uniqueKey = track.saavnId ?? track.videoId;
      if (!seenKeys.add(uniqueKey)) continue;

      final uLong = _clamp01(longTerm['artist:$artistKey'] ?? 0.0);
      final cSession = _clamp01(_sessionWeights['artist:$artistKey'] ?? 0.0);
      final aPref = favoriteArtists.contains(artistKey) ? 1.0 : 0.2;
      final titleNorm = SaavnMatchService.normalize(track.title);
      final moodCompat =
          moodKey.isEmpty ? 0.5 : (titleNorm.contains(moodKey) ? 1.0 : 0.5);
      final timeCompat = isNight
          ? (titleNorm.contains('acoustic') ||
                  titleNorm.contains('lofi') ||
                  titleNorm.contains('slowed')
              ? 0.9
              : 0.5)
          : 0.6;
      final artistCount = recentArtistCounts[artistKey] ?? 0;
      final novelty = artistCount == 0 ? 1.0 : 0.25;
      final repeatPenalty = (artistCount * 0.12).clamp(0.0, 0.40).toDouble();

      final score = 0.30 * uLong +
          0.25 * cSession +
          0.20 * aPref +
          0.10 * moodCompat +
          0.10 * timeCompat +
          0.05 * novelty -
          repeatPenalty;

      scored.add((track: track, score: score));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    // Diversity guard: avoid >2 consecutive songs from the same primary artist.
    final ranked = <TrackModel>[];
    final overflow = <TrackModel>[];
    for (final entry in scored) {
      final artistKey = primaryArtistKey(entry.track.artist);
      if (ranked.length >= 2 &&
          primaryArtistKey(ranked[ranked.length - 1].artist) == artistKey &&
          primaryArtistKey(ranked[ranked.length - 2].artist) == artistKey) {
        overflow.add(entry.track);
      } else {
        ranked.add(entry.track);
      }
      if (ranked.length >= limit) break;
    }
    for (final track in overflow) {
      if (ranked.length >= limit) break;
      ranked.add(track);
    }

    stopwatch.stop();
    final uniqueArtists =
        ranked.map((t) => primaryArtistKey(t.artist)).toSet().length;
    final diversity =
        ranked.isEmpty ? 1.0 : (uniqueArtists / ranked.length).clamp(0.0, 1.0);
    _metrics = RecommendationMetrics(
      plays: _metrics.plays,
      skips: _metrics.skips,
      completions: _metrics.completions,
      lastLatencyMs: stopwatch.elapsedMilliseconds,
      lastDiversity: diversity,
    );

    return ranked;
  }
}
