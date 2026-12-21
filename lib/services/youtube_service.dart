import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/audio_quality.dart';
import '../models/track_model.dart';
import 'qube_catalog_service.dart';
import 'saavn_match_service.dart';
import 'saavn_service.dart';

typedef AudioStreamSource = ({Uri url, String extension, int? bytes});

class YoutubeSearchPage {
  const YoutubeSearchPage(this.tracks, {this.nextPage});

  final List<TrackModel> tracks;
  final Future<YoutubeSearchPage?> Function()? nextPage;
}

/// Routes song and video searches and resolves playable audio when requested.
class YoutubeService {
  YoutubeService({
    YoutubeExplode? client,
    SaavnService? saavn,
    QubeCatalogService? catalogService,
  })
      : _yt = client ?? YoutubeExplode(),
        _saavn = saavn ?? SaavnService(),
        catalog = catalogService ?? QubeCatalogService();

  final YoutubeExplode _yt;
  final SaavnService _saavn;
  final QubeCatalogService catalog;

  SaavnService get saavn => _saavn;

  /// Returns the first page of songs or videos as normalized [TrackModel] items.
  Future<List<TrackModel>> searchTracks(
    String query, {
    int limit = 20,
    bool includeLive = false,
    bool musicOnly = false,
    bool audiusOnly = false,
  }) async {
    final page = await searchPage(
      query,
      includeLive: includeLive,
      musicOnly: musicOnly,
      audiusOnly: audiusOnly,
    );
    return page.tracks.take(limit).toList();
  }

  Future<YoutubeSearchPage> searchPage(
    String query, {
    bool includeLive = false,
    bool musicOnly = false,
    bool audiusOnly = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const YoutubeSearchPage([]);

    if (audiusOnly) return _searchAudius(trimmed, 0);
    final path = trimmed.split('?').first;
    final id = trimmed.contains('/')
        ? VideoId.parseVideoId(path.contains('/shorts/') ? path : trimmed)
        : null;
    if (id != null) {
      final video = await _yt.videos.get(id).timeout(_timeout);
      return YoutubeSearchPage([_videoToTrack(video)]);
    }
    if (musicOnly) {
      return catalog.configured
          ? _searchBackend(trimmed, 0)
          : _searchSaavn(trimmed, 0);
    }
    final results = await _yt.search.search(trimmed).timeout(_timeout);
    return _searchPage(results, includeLive);
  }

  Future<YoutubeSearchPage> _searchBackend(String query, int offset) async {
    final tracks = await catalog.search(query, offset);
    return YoutubeSearchPage(
      tracks,
      nextPage: tracks.length == 20 && offset < 500
          ? () => _searchBackend(query, offset + 20) : null,
    );
  }

  Future<YoutubeSearchPage> _searchAudius(String query, int offset) async {
    final page = await catalog.audiusSearchPage(query, offset: offset);
    return YoutubeSearchPage(
      page.tracks,
      nextPage: page.hasMore
          ? () => _searchAudius(query, offset + 20) : null,
    );
  }

  Future<YoutubeSearchPage> _searchSaavn(String query, int page) async {
    final result = await _saavn.search(query, page: page);
    return YoutubeSearchPage(
      result.tracks,
      nextPage: result.hasMore ? () => _searchSaavn(query, page + 1) : null,
    );
  }

  YoutubeSearchPage _searchPage(VideoSearchList videos, bool includeLive) {
    return YoutubeSearchPage(
      videos
          .where((video) => includeLive || !video.isLive)
          .map(_videoToTrack)
          .toList(),
      nextPage: videos.isEmpty
          ? null
          : () async {
              final next = await videos.nextPage().timeout(_timeout);
              return next == null ? null : _searchPage(next, includeLive);
            },
    );
  }

  static const _timeout = Duration(seconds: 20);

  Future<List<AudioStreamSource>> getTrackAudioSources(
    TrackModel track, {
    bool forDownload = false,
    AudioQuality quality = AudioQuality.best,
  }) async {
    if (track.backendId case final id?) {
      return catalog.sources(id, quality, download: forDownload);
    }
    if (track.audiusId case final id?) {
      return forDownload ? const [] : [catalog.audiusSource(id)];
    }
    if (track.saavnId case final id?) {
      final urls = await _saavn.getAudioUrls(id, quality);
      return [
        for (final url in urls)
          (
            url: url,
            extension: url.path.toLowerCase().endsWith('.mp3') ? 'mp3' : 'm4a',
            bytes: null,
          ),
      ];
    }
    final streams = await getAudioStreams(track.videoId, quality);
    return [
      for (final stream in streams)
        if (!forDownload || stream is AudioOnlyStreamInfo)
          (
            url: stream.url,
            extension: stream.container == StreamContainer.mp4
                ? 'm4a'
                : stream.container.name.toLowerCase(),
            bytes: stream.size.totalBytes,
          ),
    ];
  }

  Future<List<TrackModel>> getRecommendations(TrackModel track) async {
    final seedTitle = SaavnMatchService.normalize(track.title);
    final artists = track.artist
        .split(',')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty && a.toLowerCase() != 'unknown artist')
        .toList();
    final primaryArtist = artists.isNotEmpty ? artists.first : track.artist;

    bool isDifferentPlayable(TrackModel candidate) =>
        candidate.hasRemoteAudio &&
        !candidate.isLive &&
        candidate.videoId != track.videoId &&
        (candidate.saavnId == null || candidate.saavnId != track.saavnId) &&
        SaavnMatchService.normalize(candidate.title) != seedTitle;

    if (track.backendId != null) {
      final items = await catalog.home(primaryArtist);
      return items.where(isDifferentPlayable).toList();
    }
    if (track.audiusId != null) {
      final items = await catalog.audiusSearch(primaryArtist, offset: 0);
      return items.where(isDifferentPlayable).toList();
    }
    if (track.saavnId != null) {
      final firstBatch = await searchTracks(
        primaryArtist,
        musicOnly: true,
        limit: 15,
      );
      final combined = <TrackModel>[...firstBatch];
      if (artists.length > 1) {
        final secondBatch = await searchTracks(
          artists[1],
          musicOnly: true,
          limit: 10,
        );
        combined.addAll(secondBatch);
      }
      final seen = <String>{};
      return combined.where((candidate) {
        if (!isDifferentPlayable(candidate)) return false;
        return seen.add(candidate.saavnId ?? candidate.videoId);
      }).take(12).toList();
    }
    final related = await getRelatedTracks(track.videoId, limit: 6);
    final matcher = SaavnMatchService(saavnService: _saavn);
    final matched = <TrackModel>[];
    for (final candidate in related) {
      try {
        final result = await matcher.findMatch(candidate);
        final saavnId = result.matchedTrack?.saavnId;
        if (result.status == MatchStatus.matched && saavnId != null) {
          final resolved = candidate.copyWith(
            matchedSaavnId: saavnId,
            matchStatus: MatchStatus.matched,
            remotePlaybackAllowed: true,
            remoteDownloadAllowed: true,
            album: result.matchedTrack?.album ?? candidate.album,
            releaseYear:
                result.matchedTrack?.releaseYear ?? candidate.releaseYear,
            isrc: result.matchedTrack?.isrc ?? candidate.isrc,
          );
          if (isDifferentPlayable(resolved)) matched.add(resolved);
        }
      } catch (_) {
        // Skip candidates that fail matching.
      }
    }
    return matched;
  }

  Future<List<AudioStreamInfo>> getAudioStreams(
    String videoId, [
    AudioQuality quality = AudioQuality.best,
  ]) async {
    final manifest =
        await _yt.videos.streamsClient.getManifest(videoId).timeout(_timeout);
    final audio = manifest.audioOnly.toList()
      ..sort((a, b) {
        final byQuality = quality.compareBitrates(
          a.bitrate.bitsPerSecond ~/ 1000,
          b.bitrate.bitsPerSecond ~/ 1000,
        );
        if (byQuality != 0) return byQuality;
        final aIsMp4 = a.container == StreamContainer.mp4;
        final bIsMp4 = b.container == StreamContainer.mp4;
        if (aIsMp4 == bIsMp4) return 0;
        return aIsMp4 ? -1 : 1;
      });
    return [
      ...audio,
      ...manifest.muxed
          .where((stream) => stream.container == StreamContainer.mp4),
    ];
  }

  /// Fetches related tracks for Smart Autoplay when the queue finishes.
  Future<List<TrackModel>> getRelatedTracks(
    String videoId, {
    int limit = 10,
  }) async {
    final video = await _yt.videos.get(videoId).timeout(_timeout);
    final related = await _yt.videos.getRelatedVideos(video).timeout(_timeout);
    if (related == null || related.isEmpty) return const [];

    return related
        .where((v) => !v.isLive && (v.duration?.inSeconds ?? 0) > 0)
        .take(limit)
        .map(_videoToTrack)
        .toList();
  }

  TrackModel _videoToTrack(Video video) {
    return TrackModel(
      videoId: video.id.value,
      title: video.title,
      artist: video.author,
      thumbnailUrl: video.thumbnails.highResUrl,
      durationSeconds: video.duration?.inSeconds ?? 0,
      isLive: video.isLive,
    );
  }

  void dispose() {
    catalog.dispose();
    _saavn.dispose();
    _yt.close();
  }
}
