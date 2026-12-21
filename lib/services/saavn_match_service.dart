import 'dart:math' as math;

import '../models/track_model.dart';
import 'saavn_service.dart';

typedef SaavnCandidate = ({TrackModel track, double score});

typedef SaavnMatchResult = ({
  MatchStatus status,
  TrackModel? matchedTrack,
  List<SaavnCandidate> candidates,
});

/// Matches imported YouTube Music tracks to Saavn recordings using ISRC,
/// normalized title/artist similarity, duration, album, release year, and
/// version qualifiers (studio vs live/remix/cover/acoustic/etc.).
class SaavnMatchService {
  SaavnMatchService({SaavnService? saavnService})
      : _saavn = saavnService ?? SaavnService();

  final SaavnService _saavn;

  static const _versionFlags = <String>[
    'live',
    'cover',
    'remix',
    'remaster',
    'acoustic',
    'instrumental',
    'sped up',
    'slowed',
    'demo',
    'karaoke',
    'radio edit',
    'lofi',
    'unplugged',
    'mashup',
    'reprise',
  ];

  static final RegExp _qualifierRegex = RegExp(r'\(([^)]*)\)|\[([^\]]*)\]');
  static final RegExp _nonAlnumRegex = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// Normalizes text for comparison (lowercase, stripped punctuation).
  static String normalize(String value) {
    return value
        .toLowerCase()
        .replaceAll(_nonAlnumRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Extracts a canonical version signature (empty string for studio).
  static String versionSignature(String title) {
    final qualifiers = _qualifierRegex
        .allMatches(title)
        .map((m) => m.group(1) ?? m.group(2) ?? '')
        .join(' ');
    final suffixParts = title.split(RegExp(r'\s[-–]\s'));
    final suffix = suffixParts.length > 1 ? suffixParts.sublist(1).join(' ') : '';
    final combined = ' ${normalize('$qualifiers $suffix')} ';
    return _versionFlags
        .where((flag) => combined.contains(' $flag '))
        .join(',');
  }

  static String _stripNoiseForSearch(String title) {
    return title
        .replaceAll(
          RegExp(
            r'[\(\[](official|audio|video|lyrics|hd|4k|mv|visualizer)[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  static double _spellingSimilarity(String first, String second) {
    final a = normalize(first).runes.toList();
    final b = normalize(second).runes.toList();
    if (a.isEmpty || b.isEmpty) return 0;

    var costs = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 0; i < a.length; i++) {
      final next = <int>[i + 1];
      for (var j = 0; j < b.length; j++) {
        final subCost = costs[j] + (a[i] == b[j] ? 0 : 1);
        final insCost = next[j] + 1;
        final delCost = costs[j + 1] + 1;
        next.add(math.min(subCost, math.min(insCost, delCost)));
      }
      costs = next;
    }
    return 1.0 - costs[b.length] / math.max(a.length, b.length);
  }

  static double _similarity(String first, String second) {
    final a = normalize(first).split(' ').where((w) => w.isNotEmpty).toSet();
    final b = normalize(second).split(' ').where((w) => w.isNotEmpty).toSet();
    if (a.isEmpty || b.isEmpty) return 0;
    var shared = 0;
    for (final word in a) {
      if (b.contains(word)) shared++;
    }
    final dice = (2.0 * shared) / (a.length + b.length);
    return math.max(dice, _spellingSimilarity(first, second));
  }

  static String _cleanIsrc(String id) =>
      id.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Scores [candidate] against [target]. Returns `2.0` for exact ISRC match,
  /// `0.0` for version/ISRC/duration/threshold mismatch, or `0.0..1.0` otherwise.
  static double scoreCandidate(TrackModel target, TrackModel candidate) {
    if (versionSignature(target.title) != versionSignature(candidate.title)) {
      return 0.0;
    }

    if (target.isrc != null && candidate.isrc != null) {
      final targetIsrc = _cleanIsrc(target.isrc!);
      final candIsrc = _cleanIsrc(candidate.isrc!);
      if (targetIsrc.length == 12 && candIsrc.length == 12) {
        return targetIsrc == candIsrc ? 2.0 : 0.0;
      }
    }

    if (target.durationSeconds <= 0 || candidate.durationSeconds <= 0) {
      return 0.0;
    }
    final delta = (target.durationSeconds - candidate.durationSeconds).abs();
    if (delta > 8) return 0.0;

    final titleSim = _similarity(target.title, candidate.title);
    final artistSim = _similarity(target.artist, candidate.artist);
    if (titleSim < 0.85 || artistSim < 0.75) return 0.0;

    final hasAlbum = target.album != null &&
        target.album!.isNotEmpty &&
        candidate.album != null &&
        candidate.album!.isNotEmpty;
    final hasYear = target.releaseYear != null && candidate.releaseYear != null;

    final albumSim = hasAlbum ? _similarity(target.album!, candidate.album!) : 0.0;
    final yearSim =
        hasYear && target.releaseYear == candidate.releaseYear ? 1.0 : 0.0;

    final weight = 0.85 + (hasAlbum ? 0.10 : 0.0) + (hasYear ? 0.05 : 0.0);
    return (0.40 * titleSim +
            0.30 * artistSim +
            0.15 * (1.0 - delta / 16.0) +
            0.10 * albumSim +
            0.05 * yearSim) /
        weight;
  }

  /// Evaluates a list of Saavn [candidates] against [target].
  static SaavnMatchResult evaluate(
    TrackModel target,
    List<TrackModel> candidates,
  ) {
    final ranked = candidates
        .map((c) => (track: c, score: scoreCandidate(target, c)))
        .where((entry) => entry.score >= 0.65)
        .toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    if (ranked.isEmpty) {
      return (
        status: MatchStatus.unavailable,
        matchedTrack: null,
        candidates: const [],
      );
    }

    final first = ranked.first;
    final second = ranked.length > 1 ? ranked[1] : null;
    final isAmbiguous = first.score < 0.88 ||
        (second != null &&
            first.score < 2.0 &&
            (first.score - second.score) < 0.04);

    if (isAmbiguous) {
      return (
        status: MatchStatus.ambiguous,
        matchedTrack: null,
        candidates: ranked.take(8).toList(),
      );
    }

    return (
      status: MatchStatus.matched,
      matchedTrack: first.track,
      candidates: ranked.take(8).toList(),
    );
  }

  /// Searches Saavn by title & artist and returns the evaluated match result
  /// along with credible candidates for manual selection.
  Future<SaavnMatchResult> findMatch(TrackModel target) async {
    final cleanTitle = _stripNoiseForSearch(target.title);
    final query = '$cleanTitle ${target.artist}'.trim();
    final page0 = await _saavn.search(query, page: 0);
    var candidates = page0.tracks;

    if (candidates.isEmpty && cleanTitle.isNotEmpty) {
      final fallback = await _saavn.search(cleanTitle, page: 0);
      candidates = fallback.tracks;
    }

    final evaluated = evaluate(target, candidates);
    if (evaluated.candidates.isNotEmpty) {
      return evaluated;
    }

    // Also surface raw Saavn results with >= 0.45 title similarity as fallback
    // manual candidates if strict scoring filtered everything out.
    final fallbackManual = candidates
        .where((c) => versionSignature(target.title) == versionSignature(c.title))
        .map((c) => (track: c, score: _similarity(target.title, c.title)))
        .where((e) => e.score >= 0.50)
        .toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    if (fallbackManual.isNotEmpty) {
      return (
        status: MatchStatus.ambiguous,
        matchedTrack: null,
        candidates: fallbackManual.take(8).toList(),
      );
    }

    return evaluated;
  }

  Future<SaavnMatchResult> findCsvRecording(TrackModel target) async {
    final primary = target.artist.split(';').first.trim();
    final queryTrack = target.copyWith(artist: primary);
    final result = await findMatch(queryTrack);
    if (result.matchedTrack != null || target.durationSeconds > 0) return result;

    Set<String> artists(String value) => value
        .split(RegExp(r'[,;]')).map(normalize).where((artist) => artist.isNotEmpty).toSet();
    final wantedArtists = artists(target.artist);
    final exact = result.candidates.where((candidate) {
      final found = artists(candidate.track.artist);
      return normalize(candidate.track.title) == normalize(target.title) &&
          found.isNotEmpty && found.length == wantedArtists.length &&
          found.containsAll(wantedArtists);
    }).toList();
    if (exact.length != 1) return result;
    return (status: MatchStatus.matched, matchedTrack: exact.single.track, candidates: result.candidates);
  }
}
