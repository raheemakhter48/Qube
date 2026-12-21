import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/lrc_parser.dart';
import '../models/track_model.dart';
import '../services/audio_handler.dart';
import '../services/event_tracker.dart';
import '../services/lyrics_service.dart';
import '../services/recommendation_service.dart';
import '../services/saavn_match_service.dart';
import '../services/storage_service.dart';
import '../services/youtube_service.dart';

final youtubeServiceProvider = Provider<YoutubeService>((ref) {
  final service = YoutubeService();
  ref.onDispose(service.dispose);
  return service;
});

final storageServiceProvider = Provider<StorageService>((ref) {
  return StorageService.instance;
});

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  return LyricsService(catalog: ref.watch(youtubeServiceProvider).catalog);
});

final saavnMatchServiceProvider = Provider<SaavnMatchService>((ref) {
  return SaavnMatchService();
});

final recommendationServiceProvider = Provider<RecommendationService>((ref) {
  return RecommendationService(ref.watch(storageServiceProvider));
});

final eventTrackerProvider = Provider<EventTracker>((ref) {
  return EventTracker(
    storage: ref.watch(storageServiceProvider),
    catalog: ref.watch(youtubeServiceProvider).catalog,
  );
});

/// Must be overridden in `ProviderScope` inside `main.dart` after
/// `AudioService.init(...)` completes.
final audioHandlerProvider = Provider<PulseAudioHandler>((ref) {
  throw UnimplementedError('audioHandlerProvider must be overridden in main');
});

class PlayerUiState {
  const PlayerUiState({
    this.currentTrack,
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.isBuffering = false,
    this.position = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = RepeatModeOption.off,
    this.autoplayEnabled = true,
    this.failure,
  });

  final TrackModel? currentTrack;
  final List<TrackModel> queue;
  final int currentIndex;
  final bool isPlaying;
  final bool isBuffering;
  final Duration position;
  final Duration bufferedPosition;
  final Duration duration;
  final bool shuffleEnabled;
  final RepeatModeOption repeatMode;
  final bool autoplayEnabled;
  final PlaybackFailure? failure;

  PlayerUiState copyWith({
    TrackModel? currentTrack,
    bool clearTrack = false,
    List<TrackModel>? queue,
    int? currentIndex,
    bool? isPlaying,
    bool? isBuffering,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    bool? shuffleEnabled,
    RepeatModeOption? repeatMode,
    bool? autoplayEnabled,
    PlaybackFailure? failure,
    bool clearError = false,
  }) {
    return PlayerUiState(
      currentTrack: clearTrack ? null : (currentTrack ?? this.currentTrack),
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      position: position ?? this.position,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
      failure: clearError ? null : (failure ?? this.failure),
    );
  }
}

class PlayerNotifier extends StateNotifier<PlayerUiState> {
  PlayerNotifier(this._handler) : super(const PlayerUiState()) {
    _listen();
  }

  final PulseAudioHandler _handler;
  final List<StreamSubscription<dynamic>> _subs = [];

  void _listen() {
    final player = _handler.player;

    _subs.add(
      _handler.playbackState.listen((ps) {
        final buffering = ps.processingState == AudioProcessingState.loading ||
            ps.processingState == AudioProcessingState.buffering;
        state = state.copyWith(
          isPlaying: ps.playing,
          isBuffering: buffering,
          position: ps.updatePosition,
          bufferedPosition: ps.bufferedPosition,
          duration: _handler.duration,
          clearError: ps.playing,
        );
      }),
    );

    _subs.add(
      player.positionStream.listen((pos) {
        if (!state.isBuffering) state = state.copyWith(position: pos);
      }),
    );

    _subs.add(
      player.bufferedPositionStream.listen((buf) {
        if (!state.isBuffering) state = state.copyWith(bufferedPosition: buf);
      }),
    );

    _subs.add(
      player.durationStream.listen((dur) {
        state = state.copyWith(duration: _handler.duration);
      }),
    );

    _subs.add(
      _handler.queueChangedStream.listen((_) {
        _syncFromHandler();
      }),
    );

    _subs.add(
      _handler.errorStream.listen((failure) {
        state = state.copyWith(failure: failure);
      }),
    );

    _syncFromHandler();
  }

  void _syncFromHandler() {
    final track = _handler.currentTrack;
    state = state.copyWith(
      currentTrack: track,
      clearTrack: track == null,
      queue: _handler.tracks,
      currentIndex: _handler.currentIndex,
      shuffleEnabled: _handler.shuffleEnabled,
      repeatMode: _handler.repeatMode,
      autoplayEnabled: _handler.autoplayEnabled,
      duration: _handler.duration,
    );
  }

  Future<void> playTrack(TrackModel track) async {
    state = state.copyWith(clearError: true);
    await _handler.playSingleTrack(track);
  }

  Future<void> playQueue(
    List<TrackModel> tracks, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    state = state.copyWith(clearError: true);
    await _handler.playTracks(tracks,
        initialIndex: initialIndex, shuffle: shuffle);
  }

  void addToQueue(TrackModel track) => _handler.addToQueue(track);
  void removeFromQueue(int index) => _handler.removeFromQueue(index);
  void reorderQueue(int oldIndex, int newIndex) =>
      _handler.reorderQueue(oldIndex, newIndex);

  Future<void> togglePlayPause() async {
    if (state.isPlaying) {
      await _handler.pause();
    } else {
      await _handler.play();
    }
  }

  Future<void> seek(Duration position) => _handler.seek(position);
  Future<void> pause() => _handler.pause();
  Future<void> skipToNext() => _handler.skipToNext();
  Future<void> skipToPrevious({bool restartCurrent = true}) =>
      _handler.skipToPrevious(restartCurrent: restartCurrent);
  Future<void> skipToIndex(int index) => _handler.skipToQueueItem(index);
  Future<void> retryCurrentTrack() {
    state = state.copyWith(clearError: true);
    return _handler.retryCurrentTrack();
  }
  void toggleShuffle() => _handler.toggleShuffle();
  void cycleRepeatMode() => _handler.cycleRepeatMode();
  Future<void> setAutoplay(bool enabled) => _handler.setAutoplay(enabled);

  void clearError() => state = state.copyWith(clearError: true);

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }
}

final playerStateProvider =
    StateNotifierProvider<PlayerNotifier, PlayerUiState>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  return PlayerNotifier(handler);
});

final syncedLyricsProvider = FutureProvider.autoDispose
    .family<List<LyricLine>, TrackModel>((ref, track) {
  final lyricsService = ref.watch(lyricsServiceProvider);
  return lyricsService.fetchSyncedLyrics(
    videoId: track.videoId,
    title: track.title,
    artist: track.artist,
    durationSeconds: track.durationSeconds,
  );
});
