import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_quality.dart';
import '../models/playlist_model.dart';
import '../models/track_model.dart';
import '../services/audio_handler.dart';
import '../services/event_tracker.dart';
import '../services/qube_catalog_service.dart';
import '../services/recommendation_service.dart';
import '../services/saavn_match_service.dart';
import '../services/storage_service.dart';
import 'download_provider.dart';
import 'player_provider.dart';

class LibraryState {
  const LibraryState({
    this.likedTracks = const [],
    this.playlists = const [],
    this.searchHistory = const [],
    this.offlineMode = false,
    this.downloadOnLike = true,
    this.streamingQuality = AudioQuality.best,
    this.downloadQuality = AudioQuality.best,
    this.matchingProgress = const {},
  });

  final List<TrackModel> likedTracks;
  final List<PlaylistModel> playlists;
  final List<String> searchHistory;
  final bool offlineMode;
  final bool downloadOnLike;
  final AudioQuality streamingQuality;
  final AudioQuality downloadQuality;
  final Map<String, ({int done, int total})> matchingProgress;

  bool isLiked(String videoId) => likedTracks.any((t) => t.videoId == videoId);

  LibraryState copyWith({
    List<TrackModel>? likedTracks,
    List<PlaylistModel>? playlists,
    List<String>? searchHistory,
    bool? offlineMode,
    bool? downloadOnLike,
    AudioQuality? streamingQuality,
    AudioQuality? downloadQuality,
    Map<String, ({int done, int total})>? matchingProgress,
  }) {
    return LibraryState(
      likedTracks: likedTracks ?? this.likedTracks,
      playlists: playlists ?? this.playlists,
      searchHistory: searchHistory ?? this.searchHistory,
      offlineMode: offlineMode ?? this.offlineMode,
      downloadOnLike: downloadOnLike ?? this.downloadOnLike,
      streamingQuality: streamingQuality ?? this.streamingQuality,
      downloadQuality: downloadQuality ?? this.downloadQuality,
      matchingProgress: matchingProgress ?? this.matchingProgress,
    );
  }
}

class LibraryNotifier extends StateNotifier<LibraryState> {
  LibraryNotifier(
    this._storage,
    this._handler,
    this._downloadTrack,
    this._catalog,
    this._saavnMatcher,
  ) : super(
          LibraryState(
            likedTracks: _storage.getLikedTracks(),
            playlists: _storage.getPlaylists(),
            searchHistory: _storage.getSearchHistory(),
            offlineMode: _storage.offlineMode,
            downloadOnLike: _storage.downloadOnLike,
            streamingQuality: _storage.streamingQuality,
            downloadQuality: _storage.downloadQuality,
          ),
        );

  final StorageService _storage;
  final PulseAudioHandler _handler;
  final Future<void> Function(TrackModel) _downloadTrack;
  final QubeCatalogService _catalog;
  final SaavnMatchService _saavnMatcher;
  late final RecommendationService _recommender =
      RecommendationService(_storage);
  late final EventTracker _events =
      EventTracker(storage: _storage, catalog: _catalog);

  Future<void> toggleOfflineMode() => setOfflineMode(!state.offlineMode);

  Future<void> setOfflineMode(bool enabled) async {
    await _handler.setOfflineMode(enabled);
    if (mounted) state = state.copyWith(offlineMode: enabled);
  }

  Future<void> toggleLike(TrackModel track, {bool allowAutoDownload = true}) async {
    final wasLiked = _storage.isLiked(track.videoId);
    await _storage.toggleLike(track);
    if (!mounted) return;
    state = state.copyWith(likedTracks: _storage.getLikedTracks());
    final isLiked = state.isLiked(track.videoId);
    if (allowAutoDownload && !wasLiked && isLiked &&
        state.downloadOnLike && !state.offlineMode && track.canDownloadAudio) {
      unawaited(_downloadTrack(track));
    }
    if (!state.offlineMode && _catalog.signedIn && _storage.accountId == _catalog.account.value) {
      await _catalog.syncLike(track, isLiked).catchError((Object _) {});
    }
    if (isLiked) {
      unawaited(
        _recommender
            .recordFeedback(track, RecommendationFeedback.like)
            .catchError((Object _) {}),
      );
      unawaited(
        _events
            .track(track: track, event: 'like', liked: true, source: 'library')
            .catchError((Object _) {}),
      );
    }
  }

  void refreshLocalLibrary() {
    state = state.copyWith(
      likedTracks: _storage.getLikedTracks(),
      playlists: _storage.getPlaylists(),
    );
  }

  Future<void> saveImportedPlaylist(
    String id,
    String name,
    List<TrackModel> tracks,
  ) async {
    final playlist = PlaylistModel(
      id: id, name: name, tracks: tracks, createdAt: DateTime.now(),
    );
    await _storage.savePlaylist(playlist);
    if (mounted) state = state.copyWith(playlists: _storage.getPlaylists());
  }

  Future<void> saveYoutubePlaylist(PlaylistModel imported) async {
    final existing = _storage.getPlaylists()
        .where((playlist) => playlist.id == imported.id).firstOrNull;
    final previousByVideoId = <String, List<TrackModel>>{};
    if (existing != null) {
      for (final track in existing.tracks) {
        previousByVideoId.putIfAbsent(track.videoId, () => []).add(track);
      }
    }
    final consumedCount = <String, int>{};

    final mergedTracks = imported.tracks.map((track) {
      final list = previousByVideoId[track.videoId];
      final index = consumedCount[track.videoId] ?? 0;
      final prev = (list != null && index < list.length) ? list[index] : null;
      if (prev != null) {
        consumedCount[track.videoId] = index + 1;
      }
      final downloaded = _storage.getDownloadedTrack(track.videoId);
      final localAudio = prev?.localAudioPath ?? downloaded?.localAudioPath;
      final localCover = prev?.localCoverPath ?? downloaded?.localCoverPath;
      final downloadedAt = prev?.downloadedAt ?? downloaded?.downloadedAt;

      if (prev == null && downloaded == null) return track;
      return track.copyWith(
        matchedSaavnId: prev?.matchedSaavnId ?? downloaded?.matchedSaavnId,
        matchStatus: prev?.matchStatus ?? downloaded?.matchStatus,
        album: track.album ?? prev?.album ?? downloaded?.album,
        releaseYear:
            track.releaseYear ?? prev?.releaseYear ?? downloaded?.releaseYear,
        isrc: track.isrc ?? prev?.isrc ?? downloaded?.isrc,
        remotePlaybackAllowed:
            prev?.remotePlaybackAllowed ?? downloaded?.remotePlaybackAllowed,
        remoteDownloadAllowed:
            prev?.remoteDownloadAllowed ?? downloaded?.remoteDownloadAllowed,
        localAudioPath: localAudio,
        localCoverPath: localCover,
        downloadedAt: downloadedAt,
      );
    }).toList();

    await _storage.savePlaylist(
      imported.copyWith(
        tracks: mergedTracks,
        createdAt: existing?.createdAt,
      ),
    );
    if (mounted) state = state.copyWith(playlists: _storage.getPlaylists());
  }

  Future<void> setDownloadOnLike(bool enabled) async {
    await _storage.saveDownloadOnLike(enabled);
    if (mounted) state = state.copyWith(downloadOnLike: enabled);
  }

  Future<void> setStreamingQuality(AudioQuality quality) async {
    await _storage.saveStreamingQuality(quality);
    if (mounted) state = state.copyWith(streamingQuality: quality);
  }

  Future<void> setDownloadQuality(AudioQuality quality) async {
    await _storage.saveDownloadQuality(quality);
    if (mounted) state = state.copyWith(downloadQuality: quality);
  }

  Future<PlaylistModel> createPlaylist(String name) async {
    final trimmed = name.trim();
    final playlist = PlaylistModel(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed.isEmpty ? 'My Playlist' : trimmed,
      tracks: const [],
      createdAt: DateTime.now(),
    );
    await _storage.savePlaylist(playlist);
    state = state.copyWith(playlists: _storage.getPlaylists());
    return playlist;
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _storage.deletePlaylist(playlistId);
    state = state.copyWith(playlists: _storage.getPlaylists());
  }

  Future<void> addTrackToPlaylist(String playlistId, TrackModel track) async {
    final idx = state.playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final target = state.playlists[idx];
    if (target.tracks.any((t) => t.videoId == track.videoId)) return;

    final updated = target.copyWith(tracks: [...target.tracks, track]);
    await _storage.savePlaylist(updated);
    state = state.copyWith(playlists: _storage.getPlaylists());
    unawaited(
      _recommender
          .recordFeedback(track, RecommendationFeedback.save)
          .catchError((Object _) {}),
    );
    unawaited(
      _events
          .track(track: track, event: 'save', source: 'playlist_save')
          .catchError((Object _) {}),
    );
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String videoId,
  ) async {
    final idx = state.playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final target = state.playlists[idx];
    final updated = target.copyWith(
      tracks: target.tracks.where((t) => t.videoId != videoId).toList(),
    );
    await _storage.savePlaylist(updated);
    state = state.copyWith(playlists: _storage.getPlaylists());
  }

  Future<void> addSearchQuery(String query) async {
    await _storage.addSearchQuery(query);
    state = state.copyWith(searchHistory: _storage.getSearchHistory());
  }

  Future<void> clearSearchHistory() async {
    await _storage.clearSearchHistory();
    state = state.copyWith(searchHistory: const []);
  }

  /// Matches tracks in an imported playlist against Saavn recordings.
  Future<void> matchPlaylistTracks(
    String playlistId, {
    bool onlyUnmatched = true,
  }) async {
    if (state.matchingProgress.containsKey(playlistId)) return;
    final idx = state.playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;

    var playlist = state.playlists[idx];
    final tracks = List<TrackModel>.from(playlist.tracks);
    final indices = <int>[
      for (var i = 0; i < tracks.length; i++)
        if (!onlyUnmatched || tracks[i].matchStatus == MatchStatus.unmatched) i,
    ];
    if (indices.isEmpty) return;

    state = state.copyWith(
      matchingProgress: {
        ...state.matchingProgress,
        playlistId: (done: 0, total: indices.length),
      },
    );

    try {
      var done = 0;
      for (final i in indices) {
        if (!mounted) return;
        final current = tracks[i];
        try {
          final result = await _saavnMatcher.findMatch(current);
          final matchedId = result.matchedTrack?.saavnId;
          final isMatched =
              result.status == MatchStatus.matched && matchedId != null;
          final updated = current.copyWith(
            matchedSaavnId: matchedId,
            clearMatchedSaavnId: matchedId == null,
            matchStatus: result.status,
            remotePlaybackAllowed: isMatched,
            remoteDownloadAllowed: isMatched,
            album: result.matchedTrack?.album ?? current.album,
            releaseYear:
                result.matchedTrack?.releaseYear ?? current.releaseYear,
            isrc: result.matchedTrack?.isrc ?? current.isrc,
          );
          tracks[i] = updated;
          if (_storage.isLiked(updated.videoId)) {
            await _storage.saveLikedTrack(updated);
            if (state.downloadOnLike &&
                !state.offlineMode &&
                updated.canDownloadAudio &&
                !_storage.isDownloaded(updated.videoId)) {
              unawaited(_downloadTrack(updated));
            }
          }
        } catch (_) {
          // Keep existing status if provider temporarily fails.
        }
        done++;
        playlist = playlist.copyWith(tracks: List<TrackModel>.from(tracks));
        await _storage.savePlaylist(playlist);
        if (!mounted) return;
        state = state.copyWith(
          playlists: _storage.getPlaylists(),
          likedTracks: _storage.getLikedTracks(),
          matchingProgress: {
            ...state.matchingProgress,
            playlistId: (done: done, total: indices.length),
          },
        );
      }
    } finally {
      if (mounted) {
        final nextProgress = Map<String, ({int done, int total})>.from(
          state.matchingProgress,
        )..remove(playlistId);
        state = state.copyWith(matchingProgress: nextProgress);
      }
    }
  }

  /// Saves a manually selected Saavn candidate (or clears it as unavailable).
  Future<void> selectSaavnMatch(
    String playlistId,
    int trackIndex,
    TrackModel? candidate,
  ) async {
    final idx = state.playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final playlist = state.playlists[idx];
    if (trackIndex < 0 || trackIndex >= playlist.tracks.length) return;

    final tracks = List<TrackModel>.from(playlist.tracks);
    final current = tracks[trackIndex];
    final selectedId = candidate?.saavnId;
    final isMatched = selectedId != null;
    final updated = current.copyWith(
      matchedSaavnId: selectedId,
      clearMatchedSaavnId: !isMatched,
      matchStatus: isMatched ? MatchStatus.matched : MatchStatus.unavailable,
      remotePlaybackAllowed: isMatched,
      remoteDownloadAllowed: isMatched,
      album: candidate?.album ?? current.album,
      releaseYear: candidate?.releaseYear ?? current.releaseYear,
      isrc: candidate?.isrc ?? current.isrc,
    );
    tracks[trackIndex] = updated;
    if (_storage.isLiked(updated.videoId)) {
      await _storage.saveLikedTrack(updated);
      if (state.downloadOnLike &&
          !state.offlineMode &&
          updated.canDownloadAudio &&
          !_storage.isDownloaded(updated.videoId)) {
        unawaited(_downloadTrack(updated));
      }
    }
    await _storage.savePlaylist(playlist.copyWith(tracks: tracks));
    if (mounted) {
      state = state.copyWith(
        playlists: _storage.getPlaylists(),
        likedTracks: _storage.getLikedTracks(),
      );
    }
  }

  /// Merges cloud likes and playlists into local storage without overwriting
  /// existing local likes, Saavn matches, or downloaded files.
  Future<({int addedLikes, int addedPlaylists})> syncCloudLibrary({
    required List<TrackModel> cloudLikes,
    required List<PlaylistModel> cloudPlaylists,
  }) async {
    var addedLikes = 0;
    for (final track in cloudLikes) {
      if (!_storage.isLiked(track.videoId)) {
        final downloaded = _storage.getDownloadedTrack(track.videoId);
        await _storage.saveLikedTrack(
          downloaded == null
              ? track
              : track.copyWith(
                  localAudioPath: downloaded.localAudioPath,
                  localCoverPath: downloaded.localCoverPath,
                  downloadedAt: downloaded.downloadedAt,
                ),
        );
        addedLikes++;
      }
    }

    var addedPlaylists = 0;
    final existingById = {
      for (final playlist in _storage.getPlaylists()) playlist.id: playlist,
    };
    for (final playlist in cloudPlaylists) {
      if (playlist.tracks.isEmpty) continue;
      final sourceId = playlist.id.startsWith('cloud:')
          ? playlist.id.substring('cloud:'.length)
          : playlist.id;
      final existing = existingById[sourceId] ?? existingById[playlist.id];
      if (existing == null || existing.tracks.isEmpty) {
        final saved = existing?.copyWith(tracks: playlist.tracks) ?? playlist;
        await _storage.savePlaylist(saved);
        existingById[saved.id] = saved;
        addedPlaylists++;
      }
    }

    if (mounted) {
      state = state.copyWith(
        likedTracks: _storage.getLikedTracks(),
        playlists: _storage.getPlaylists(),
      );
    }
    return (addedLikes: addedLikes, addedPlaylists: addedPlaylists);
  }
}

final libraryProvider =
    StateNotifierProvider<LibraryNotifier, LibraryState>((ref) {
  return LibraryNotifier(
    ref.watch(storageServiceProvider),
    ref.watch(audioHandlerProvider),
    (track) => ref.read(downloadProvider.notifier).downloadTrack(track),
    ref.watch(youtubeServiceProvider).catalog,
    ref.watch(saavnMatchServiceProvider),
  );
});
