import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/utils/track_artwork.dart';
import '../models/track_model.dart';
import 'event_tracker.dart';
import 'recommendation_service.dart';
import 'storage_service.dart';
import 'youtube_service.dart';

enum RepeatModeOption { off, all, one }

enum PlaybackFailureKind {
  noMatch,
  streamFailed,
  providerOutage,
  offlineUnavailable,
}

typedef PlaybackFailure = ({
  PlaybackFailureKind kind,
  String message,
  TrackModel? video,
  bool canRetry,
});

/// Background-capable audio engine combining `just_audio`, `audio_service`, and
/// `audio_session`, with Smart Offline/Online Routing and Autoplay.
class PulseAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  PulseAudioHandler({
    required YoutubeService youtubeService,
    required StorageService storageService,
  })  : _youtubeService = youtubeService,
        _storageService = storageService,
        _offlineMode = storageService.offlineMode,
        _autoplayEnabled = storageService.autoplay {
    _init();
  }

  final YoutubeService _youtubeService;
  StorageService _storageService;
  late RecommendationService _recommender =
      RecommendationService(_storageService);
  late EventTracker _events = EventTracker(
    storage: _storageService,
    catalog: _youtubeService.catalog,
  );
  final AudioPlayer _player = AudioPlayer();

  final List<TrackModel> _queueTracks = [];
  List<TrackModel> _publishedTracks = const [];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  RepeatModeOption _repeatMode = RepeatModeOption.off;
  bool _autoplayEnabled;
  bool _offlineMode;
  bool _loading = false;
  bool _sourceReady = false;
  bool _usingLocalSource = false;
  bool _playWhenReady = false;
  String? _milestoneTrackId;
  bool _sentM50 = false;
  bool _sentM90 = false;
  int _loadRequest = 0;
  final Random _random = Random();
  final Set<String> _playedInShuffle = {};

  final StreamController<void> _queueChangedController =
      StreamController<void>.broadcast();
  final StreamController<PlaybackFailure> _errorController =
      StreamController<PlaybackFailure>.broadcast();

  Stream<void> get queueChangedStream => _queueChangedController.stream;
  Stream<PlaybackFailure> get errorStream => _errorController.stream;

  AudioPlayer get player => _player;
  Duration get duration =>
      (_sourceReady ? _player.duration : null) ??
      currentTrack?.duration ??
      Duration.zero;
  List<TrackModel> get tracks => _publishedTracks;
  int get currentIndex => _currentIndex;
  TrackModel? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queueTracks.length)
          ? _queueTracks[_currentIndex]
          : null;
  bool get shuffleEnabled => _shuffleEnabled;
  RepeatModeOption get repeatMode => _repeatMode;
  bool get autoplayEnabled => _autoplayEnabled;

  Future<void> switchAccount(StorageService storage) async {
    if (identical(storage, _storageService)) return;
    _queueTracks.clear();
    _currentIndex = -1;
    _playedInShuffle.clear();
    _shuffleEnabled = false;
    _repeatMode = RepeatModeOption.off;
    _milestoneTrackId = null;
    _events.clearBuffer();
    _publishQueue();
    await stop();
    _storageService = storage;
    _offlineMode = storage.offlineMode;
    _autoplayEnabled = storage.autoplay;
    _recommender = RecommendationService(storage);
    _events = EventTracker(storage: storage, catalog: _youtubeService.catalog);
    _notifySelection();
  }

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    session.becomingNoisyEventStream.listen((_) {
      pause();
    });

    session.interruptionEventStream.listen((event) {
      if (event.begin) {
        final track = currentTrack;
        if (track != null && _sourceReady) {
          unawaited(
            _events
                .track(
                  track: track,
                  event: 'interruption',
                  skipReason: SkipReason.interruption,
                  duration: duration,
                  played: _player.position,
                )
                .catchError((Object _) {}),
          );
        }
        pause();
      }
    });

    _player.positionStream.listen((pos) {
      final track = currentTrack;
      if (track == null || !_sourceReady) return;
      final totalMs = duration.inMilliseconds;
      if (totalMs <= 0) return;
      if (_milestoneTrackId != track.videoId) {
        _milestoneTrackId = track.videoId;
        _sentM50 = false;
        _sentM90 = false;
      }
      final ratio = pos.inMilliseconds / totalMs;
      if (!_sentM50 && ratio >= 0.5) {
        _sentM50 = true;
        unawaited(
          _recommender
              .recordFeedback(track, RecommendationFeedback.complete50)
              .catchError((Object _) {}),
        );
        unawaited(
          _events
              .track(
                track: track,
                event: 'milestone_50',
                duration: duration,
                played: pos,
              )
              .catchError((Object _) {}),
        );
      }
      if (!_sentM90 && ratio >= 0.9) {
        _sentM90 = true;
        unawaited(
          _recommender
              .recordFeedback(track, RecommendationFeedback.complete90)
              .catchError((Object _) {}),
        );
        unawaited(
          _events
              .track(
                track: track,
                event: 'milestone_90',
                duration: duration,
                played: pos,
              )
              .catchError((Object _) {}),
        );
      }
    });

    _player.playbackEventStream.listen(
      (_) => _broadcastPlaybackState(),
      onError: (Object error, StackTrace stack) {
        if (!_loading && _sourceReady) {
          _sourceReady = false;
          unawaited(_player.pause());
          _reportPlaybackFailure();
        }
      },
    );

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed &&
          !_loading &&
          _sourceReady &&
          _playWhenReady) {
        unawaited(_advance(fromCompletion: true));
      }
    });

    _player.playingStream.listen((playing) {
      final track = currentTrack;
      if (playing && _sourceReady && track != null) {
        unawaited(_storageService.recordPlay(track).catchError((Object _) {}));
        final catalog = _youtubeService.catalog;
        final id = track.backendId;
        if (!_offlineMode && catalog.signedIn && id != null) {
          unawaited(catalog.recordPlay(id).catchError((Object _) {}));
        }
      }
    });
  }

  static const _widgetChannel = MethodChannel('com.qube.music/widget');
  final Dio _artDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 8),
  ));
  final Map<String, String> _cachedArtPaths = {};
  final Set<String> _loadingArt = {};
  DateTime _lastWidgetSync = DateTime.fromMillisecondsSinceEpoch(0);

  void _syncHomeWidget({bool force = false}) {
    if (!Platform.isAndroid) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastWidgetSync).inMilliseconds < 900) return;
    _lastWidgetSync = now;
    final track = currentTrack;
    final resolved = track == null ? null : _localTrack(track) ?? track;
    final coverPath = resolved == null
        ? null
        : resolved.hasLocalCover
            ? resolved.localCoverPath
            : _cachedArtPath(resolved);
    unawaited(
      _widgetChannel.invokeMethod<void>('updateWidget', <String, dynamic>{
        'title': track?.title ?? 'Not Playing',
        'artist': track?.artist ?? 'Tap to open Qube',
        'isPlaying': _loading ? _playWhenReady : _player.playing,
        'positionMs': _sourceReady ? _player.position.inMilliseconds : 0,
        'durationMs': duration.inMilliseconds,
        'coverPath': coverPath,
      }).catchError((Object _) {}),
    );
  }

  String _artKey(TrackModel track) => '${track.videoId}\n${track.thumbnailUrl}';

  String? _cachedArtPath(TrackModel track) {
    final path = _cachedArtPaths[_artKey(track)];
    return path != null && File(path).existsSync() ? path : null;
  }

  Future<void> _cacheCoverForSystemUi(TrackModel track) async {
    if (track.hasLocalCover || _cachedArtPath(track) != null || _offlineMode) return;
    final key = _artKey(track);
    if (!_loadingArt.add(key)) return;
    try {
      for (final uri in trackArtworkUris(track)) {
        try {
          final response = await _artDio.get<Uint8List>(
            uri.toString(), options: Options(responseType: ResponseType.bytes),
          );
          final bytes = response.data;
          if (bytes == null || bytes.isEmpty || bytes.length > 8 * 1024 * 1024) continue;
          final path = await _writeSystemArtwork(bytes);
          _cachedArtPaths[key] = path;
          _applyCachedArt(track, path);
          return;
        } catch (_) {
          // Try the next cover variant if download or decoding failed.
        }
      }
    } finally {
      _loadingArt.remove(key);
    }
  }

  Future<String> _writeSystemArtwork(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes, targetWidth: 320, allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('Could not encode artwork.');
        final temp = await getTemporaryDirectory();
        final dir = await temp.createTemp('qube-cover-');
        final file = File('${dir.path}${Platform.pathSeparator}cover.png');
        await file.writeAsBytes(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
        return file.path;
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  void _applyCachedArt(TrackModel track, String filePath) {
    final selected = currentTrack;
    if (selected == null || _artKey(_localTrack(selected) ?? selected) != _artKey(track)) return;
    final current = mediaItem.value;
    if (current != null && current.id == track.videoId) {
      mediaItem.add(current.copyWith(artUri: Uri.file(filePath)));
    }
    _syncHomeWidget(force: true);
  }

  void _broadcastPlaybackState() {
    final playing = _loading ? _playWhenReady : _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _loading
            ? AudioProcessingState.loading
            : switch (_player.processingState) {
                ProcessingState.idle => AudioProcessingState.idle,
                ProcessingState.loading => AudioProcessingState.loading,
                ProcessingState.buffering => AudioProcessingState.buffering,
                ProcessingState.ready => AudioProcessingState.ready,
                ProcessingState.completed => AudioProcessingState.completed,
              },
        playing: playing,
        updatePosition: _sourceReady ? _player.position : Duration.zero,
        bufferedPosition:
            _sourceReady ? _player.bufferedPosition : Duration.zero,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
      ),
    );
    _syncHomeWidget();
  }

  MediaItem _toMediaItem(TrackModel track, {bool queueItem = false}) {
    final coverPath = track.hasLocalCover ? track.localCoverPath : _cachedArtPath(track);
    final artUri = coverPath != null
        ? Uri.file(coverPath)
        : queueItem
            ? trackArtworkUris(track).firstOrNull
            : null;

    return MediaItem(
      id: track.videoId,
      title: track.title,
      artist: track.artist,
      duration: track.duration,
      artUri: artUri,
    );
  }

  void _publishQueue() {
    _publishedTracks = List.unmodifiable(_queueTracks);
    queue.add(_publishedTracks.map((track) => _toMediaItem(track, queueItem: true)).toList());
  }

  void _notifySelection() {
    _broadcastPlaybackState();
    _queueChangedController.add(null);
  }

  bool _isTrackPlayable(TrackModel track) {
    if (track.isLive) return false;
    if (_localTrack(track) != null) return true;
    return !_offlineMode && track.hasRemoteAudio;
  }

  /// Replaces the current queue and starts playing [tracks] at [initialIndex],
  /// preserving playlist order while skipping unavailable entries.
  Future<void> playTracks(
    List<TrackModel> tracks, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) return;
    final playableIndices = <int>[
      for (var i = 0; i < tracks.length; i++)
        if (_isTrackPlayable(tracks[i])) i,
    ];
    if (playableIndices.isEmpty) {
      if (_offlineMode) {
        _reportError(
          'Download tracks before playing them offline.',
          kind: PlaybackFailureKind.offlineUnavailable,
        );
      } else {
        _reportError(
          'No matched Saavn tracks available to play in this playlist.',
          kind: PlaybackFailureKind.noMatch,
        );
      }
      return;
    }

    final clamped = initialIndex.clamp(0, tracks.length - 1);
    final selected = tracks[clamped];
    if (!shuffle && !_isTrackPlayable(selected)) {
      _reportError(
        _offlineMode
            ? '"${selected.title}" is unavailable offline.'
            : 'No Saavn match for "${selected.title}".',
        kind: _offlineMode
            ? PlaybackFailureKind.offlineUnavailable
            : PlaybackFailureKind.noMatch,
      );
      return;
    }
    if (shuffle) _shuffleEnabled = true;
    _playedInShuffle.clear();
    _queueTracks
      ..clear()
      ..addAll(tracks);
    _publishQueue();
    final startIndex = shuffle
        ? playableIndices[_random.nextInt(playableIndices.length)]
        : clamped;
    await _loadAndPlayIndex(startIndex);
  }

  /// Plays a single track immediately (inserting into queue if absent).
  Future<void> playSingleTrack(TrackModel track) async {
    if (track.isLive ||
        (_offlineMode || !track.hasRemoteAudio) && _localTrack(track) == null) {
      _reportError(
        _offlineMode
            ? '"${track.title}" is unavailable offline.'
            : 'No Saavn match for "${track.title}".',
        kind: _offlineMode
            ? PlaybackFailureKind.offlineUnavailable
            : PlaybackFailureKind.noMatch,
      );
      return;
    }
    final existingIdx =
        _queueTracks.indexWhere((t) => t.videoId == track.videoId);
    if (existingIdx != -1) {
      _currentIndex = existingIdx;
    } else {
      _queueTracks.add(track);
      _currentIndex = _queueTracks.length - 1;
      _publishQueue();
    }
    await _loadAndPlayIndex(_currentIndex);
  }

  /// Appends [track] to the end of the Up Next queue.
  void addToQueue(TrackModel track) {
    if (track.isLive ||
        !track.hasRemoteAudio && _localTrack(track) == null ||
        _queueTracks.contains(track)) {
      return;
    }
    _queueTracks.add(track);
    _publishQueue();
    _notifySelection();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _queueTracks.length) return;
    _queueTracks.removeAt(index);
    _publishQueue();
    if (_queueTracks.isEmpty) {
      _currentIndex = -1;
      unawaited(stop());
    } else if (index < _currentIndex) {
      _currentIndex--;
    } else if (index == _currentIndex) {
      _currentIndex = _currentIndex.clamp(0, _queueTracks.length - 1);
      unawaited(_loadAndPlayIndex(_currentIndex));
      return;
    }
    _notifySelection();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queueTracks.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= _queueTracks.length) return;

    final moved = _queueTracks.removeAt(oldIndex);
    _queueTracks.insert(newIndex, moved);

    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    _publishQueue();
    _notifySelection();
  }

  void toggleShuffle() {
    _shuffleEnabled = !_shuffleEnabled;
    _playedInShuffle.clear();
    if (currentTrack case final track?) _playedInShuffle.add(track.videoId);
    _queueChangedController.add(null);
  }

  void cycleRepeatMode() {
    _repeatMode = switch (_repeatMode) {
      RepeatModeOption.off => RepeatModeOption.all,
      RepeatModeOption.all => RepeatModeOption.one,
      RepeatModeOption.one => RepeatModeOption.off,
    };
    _queueChangedController.add(null);
  }

  Future<void> setAutoplay(bool enabled) async {
    await _storageService.saveAutoplay(enabled);
    _autoplayEnabled = enabled;
    _queueChangedController.add(null);
  }

  Future<void> setOfflineMode(bool enabled) async {
    await _storageService.saveOfflineMode(enabled);
    _offlineMode = enabled;
    final track = currentTrack;
    if (enabled && track != null && !_usingLocalSource) {
      if (_localTrack(track) == null) {
        unawaited(stop());
      } else {
        unawaited(_loadAndPlayIndex(
          _currentIndex,
          startAt: _sourceReady ? _player.position : Duration.zero,
          autoPlay: _playWhenReady,
        ));
      }
    }
  }

  TrackModel? _localTrack(TrackModel track) {
    final saved = _storageService.getDownloadedTrack(track.videoId);
    if (saved != null &&
        saved.hasLocalAudio &&
        saved.saavnId == track.saavnId) {
      return saved;
    }
    return saved == null && track.hasLocalAudio ? track : null;
  }

  Future<void> _loadAndPlayIndex(
    int index, {
    Duration startAt = Duration.zero,
    bool autoPlay = true,
  }) async {
    if (index < 0 || index >= _queueTracks.length) return;
    final request = ++_loadRequest;
    _currentIndex = index;
    final track = _queueTracks[index];
    if (_shuffleEnabled) _playedInShuffle.add(track.videoId);
    final local = _localTrack(track);
    final resolved = local ?? track;
    final item = _toMediaItem(resolved);
    _loading = true;
    _sourceReady = false;
    _usingLocalSource = false;
    _playWhenReady = autoPlay;
    mediaItem.add(item);
    unawaited(_cacheCoverForSystemUi(resolved));
    _notifySelection();

    PlaybackFailureKind failureKind = PlaybackFailureKind.streamFailed;
    try {
      await _player.pause();
      if (request != _loadRequest) return;
      if (local != null) {
        if (await _trySource(
          AudioSource.file(local.localAudioPath!, tag: item),
          request,
          startAt: startAt,
          local: true,
        )) {
          return;
        }
      }
      if (request != _loadRequest) return;
      if (_offlineMode) {
        failureKind = PlaybackFailureKind.offlineUnavailable;
      } else if (!track.hasRemoteAudio) {
        failureKind = PlaybackFailureKind.noMatch;
      } else {
        final streams = await _youtubeService.getTrackAudioSources(
          track,
          quality: _storageService.streamingQuality,
        );
        for (final stream in streams) {
          if (request != _loadRequest || _offlineMode) return;
          if (await _trySource(
              AudioSource.uri(stream.url, tag: item), request)) {
            return;
          }
        }
        failureKind = PlaybackFailureKind.streamFailed;
      }
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final isOutage = error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError ||
          status == 429 ||
          (status != null && status >= 500);
      failureKind = isOutage
          ? PlaybackFailureKind.providerOutage
          : PlaybackFailureKind.streamFailed;
    } on SocketException catch (_) {
      failureKind = PlaybackFailureKind.providerOutage;
    } on TimeoutException catch (_) {
      failureKind = PlaybackFailureKind.providerOutage;
    } on StateError catch (_) {
      failureKind = PlaybackFailureKind.providerOutage;
    } catch (_) {
      failureKind = PlaybackFailureKind.streamFailed;
    } finally {
      if (request == _loadRequest) {
        _loading = false;
        _broadcastPlaybackState();
        if (!_sourceReady) _reportPlaybackFailure(kind: failureKind);
      }
    }
  }

  Future<bool> _trySource(
    AudioSource source,
    int request, {
    Duration startAt = Duration.zero,
    bool local = false,
  }) async {
    try {
      await _player
          .setAudioSource(source, initialPosition: startAt)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      return false;
    }
    if (request != _loadRequest) return false;
    _sourceReady = true;
    _usingLocalSource = local;
    final current = mediaItem.value;
    final resolvedDuration = _player.duration;
    if (current != null &&
        resolvedDuration != null &&
        resolvedDuration > Duration.zero &&
        current.duration != resolvedDuration) {
      mediaItem.add(current.copyWith(duration: resolvedDuration));
    }
    _syncHomeWidget(force: true);
    if (_playWhenReady) unawaited(_startPlayback(request));
    final seed = currentTrack;
    if (seed != null) {
      unawaited(
        _recommender
            .recordFeedback(seed, RecommendationFeedback.play)
            .catchError((Object _) {}),
      );
      unawaited(
        _events
            .track(
              track: seed,
              event: 'play',
              duration: duration,
              queuePosition: _currentIndex >= 0 ? _currentIndex : null,
            )
            .catchError((Object _) {}),
      );
    }
    if (_queueTracks.length == 1 &&
        _autoplayEnabled &&
        !_offlineMode &&
        seed != null &&
        seed.hasRemoteAudio) {
      unawaited(_prefetchUpNext(seed, request));
    }
    return true;
  }

  Future<void> _prefetchUpNext(TrackModel seed, int request) async {
    try {
      final related = await _youtubeService.getRecommendations(seed);
      if (request != _loadRequest ||
          _queueTracks.length != 1 ||
          !_autoplayEnabled ||
          _offlineMode) {
        return;
      }
      final ranked = _recommender.rankCandidates(
        related,
        liked: _storageService.getLikedTracks(),
        recent: _storageService.getRecentlyPlayed(),
        excludeIds: _queueTracks.map((t) => t.videoId).toSet(),
        excludeSaavnIds: _queueTracks
            .map((t) => t.saavnId)
            .whereType<String>()
            .toSet(),
        limit: 8,
      );
      if (ranked.isEmpty) return;
      _queueTracks.addAll(ranked);
      _publishQueue();
      _notifySelection();
    } catch (_) {
      // Non-fatal: Up Next stays single-track if recommendations fail.
    }
  }

  Future<void> _startPlayback(int request) async {
    try {
      await _player.play();
    } catch (_) {
      if (request == _loadRequest && _sourceReady) {
        _sourceReady = false;
        await _player.pause();
        if (request == _loadRequest) _reportPlaybackFailure();
      }
    }
  }

  /// Retries loading the current track without losing the queue.
  Future<void> retryCurrentTrack() async {
    if (_currentIndex < 0 || _currentIndex >= _queueTracks.length) return;
    await _loadAndPlayIndex(_currentIndex);
  }

  void _reportPlaybackFailure({
    PlaybackFailureKind kind = PlaybackFailureKind.streamFailed,
  }) {
    final track = currentTrack;
    if (track == null) return;
    final resolvedKind = _offlineMode
        ? PlaybackFailureKind.offlineUnavailable
        : (!track.hasRemoteAudio && _localTrack(track) == null)
            ? PlaybackFailureKind.noMatch
            : kind;
    final message = switch (resolvedKind) {
      PlaybackFailureKind.offlineUnavailable =>
        '"${track.title}" is unavailable offline.',
      PlaybackFailureKind.noMatch =>
        'No Saavn match for "${track.title}". Select a recording first.',
      PlaybackFailureKind.providerOutage =>
        'Provider temporarily unavailable for "${track.title}". Tap Retry.',
      PlaybackFailureKind.streamFailed =>
        'Stream failed for "${track.title}". Tap Retry.',
    };
    _reportError(
      message,
      kind: resolvedKind,
      canRetry: resolvedKind == PlaybackFailureKind.streamFailed ||
          resolvedKind == PlaybackFailureKind.providerOutage,
      video: !_offlineMode && track.hasYouTubeId && track.saavnId == null
          ? track
          : null,
    );
    if (resolvedKind == PlaybackFailureKind.streamFailed ||
        resolvedKind == PlaybackFailureKind.providerOutage) {
      // Failed streams NEVER count as user skips.
      unawaited(
        _events
            .track(
              track: track,
              event: 'stream_error',
              skipReason: SkipReason.streamError,
              duration: duration,
              queuePosition: _currentIndex >= 0 ? _currentIndex : null,
            )
            .catchError((Object _) {}),
      );
    }
  }

  void _reportError(
    String message, {
    PlaybackFailureKind kind = PlaybackFailureKind.streamFailed,
    bool canRetry = false,
    TrackModel? video,
  }) {
    _errorController.add((
      kind: kind,
      message: message,
      video: video,
      canRetry: canRetry,
    ));
  }

  Future<void> _advance({required bool fromCompletion}) async {
    if (_queueTracks.isEmpty) return;
    if (fromCompletion && _repeatMode == RepeatModeOption.one) {
      final track = currentTrack;
      if (track != null) {
        unawaited(
          _recommender
              .recordFeedback(track, RecommendationFeedback.repeat)
              .catchError((Object _) {}),
        );
        unawaited(
          _events
              .track(
                track: track,
                event: 'repeat',
                duration: duration,
                played: duration,
              )
              .catchError((Object _) {}),
        );
      }
      await _player.seek(Duration.zero);
      unawaited(_startPlayback(_loadRequest));
      return;
    }
    if (fromCompletion) {
      final track = currentTrack;
      if (track != null) {
        unawaited(
          _events
              .track(
                track: track,
                event: 'playback_completed',
                duration: duration,
                played: duration,
              )
              .catchError((Object _) {}),
        );
      }
    }

    final eligible = [
      for (var i = 0; i < _queueTracks.length; i++)
        if (_isTrackPlayable(_queueTracks[i])) i,
    ];
    if (_shuffleEnabled) {
      var remaining = eligible
          .where((index) =>
              !_playedInShuffle.contains(_queueTracks[index].videoId))
          .toList();
      if (remaining.isEmpty && _repeatMode == RepeatModeOption.all) {
        _playedInShuffle.clear();
        remaining = eligible.where((index) => index != _currentIndex).toList();
        if (remaining.isEmpty) remaining = eligible;
      }
      if (remaining.isNotEmpty) {
        await _loadAndPlayIndex(remaining[_random.nextInt(remaining.length)]);
        return;
      }
    } else {
      final next = eligible.where((i) => i > _currentIndex).firstOrNull;
      final index = next ??
          (_repeatMode == RepeatModeOption.all ? eligible.firstOrNull : null);
      if (index != null) {
        await _loadAndPlayIndex(index);
        return;
      }
    }

    final track = currentTrack;
    final request = _loadRequest;
    if (fromCompletion) await _player.pause();
    if (request != _loadRequest) return;
    if (_autoplayEnabled &&
        !_offlineMode &&
        track != null &&
        track.hasRemoteAudio) {
      try {
        final related = await _youtubeService.getRecommendations(track);
        if (request != _loadRequest || !_autoplayEnabled || _offlineMode) {
          return;
        }
        final nextCandidate = related
            .where((candidate) =>
                !_queueTracks.contains(candidate) &&
                (candidate.saavnId == null ||
                    !_queueTracks.any((q) => q.saavnId == candidate.saavnId)))
            .firstOrNull;
        if (nextCandidate == null) return;
        _queueTracks.add(nextCandidate);
        _publishQueue();
        await _loadAndPlayIndex(_queueTracks.length - 1);
      } catch (_) {
        // Offline or network error: stop gracefully at queue end.
      }
    }
  }

  @override
  Future<void> play() async {
    _playWhenReady = true;
    if (_loading) {
      _broadcastPlaybackState();
      return;
    }
    if (!_sourceReady) {
      await _loadAndPlayIndex(_currentIndex);
      return;
    }
    final request = ++_loadRequest;
    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    if (request == _loadRequest) unawaited(_startPlayback(request));
  }

  @override
  Future<void> pause() async {
    if (!_loading) ++_loadRequest;
    _playWhenReady = false;
    await _player.pause();
    _broadcastPlaybackState();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_sourceReady) {
      await _player.seek(position);
      _syncHomeWidget(force: true);
    }
  }

  @override
  Future<void> fastForward() async {
    if (!_sourceReady) return;
    final maxDur = duration;
    final target = _player.position + const Duration(seconds: 15);
    await seek(maxDur > Duration.zero && target > maxDur ? maxDur : target);
  }

  @override
  Future<void> rewind() async {
    if (!_sourceReady) return;
    final target = _player.position - const Duration(seconds: 15);
    await seek(target.isNegative ? Duration.zero : target);
  }

  @override
  Future<void> skipToNext() {
    final track = currentTrack;
    if (track != null && _sourceReady) {
      final seconds = _player.position.inSeconds;
      if (seconds < 5) {
        unawaited(
          _recommender
              .recordFeedback(track, RecommendationFeedback.skipEarly)
              .catchError((Object _) {}),
        );
      } else if (seconds < 30) {
        unawaited(
          _recommender
              .recordFeedback(track, RecommendationFeedback.skipMid)
              .catchError((Object _) {}),
        );
      }
      unawaited(
        _events
            .track(
              track: track,
              event: 'skip',
              skipReason: SkipReason.user,
              duration: duration,
              played: _player.position,
              queuePosition: _currentIndex >= 0 ? _currentIndex : null,
            )
            .catchError((Object _) {}),
      );
    }
    return _advance(fromCompletion: false);
  }

  @override
  Future<void> skipToPrevious({bool restartCurrent = true}) async {
    if (_queueTracks.isEmpty) return;
    if (restartCurrent && _sourceReady && _player.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final previous = [
      for (var i = _queueTracks.length - 1; i >= 0; i--)
        if (_isTrackPlayable(_queueTracks[i])) i,
    ];
    final index = previous.where((i) => i < _currentIndex).firstOrNull;
    if (index != null) {
      await _loadAndPlayIndex(index);
    } else if (_repeatMode == RepeatModeOption.all && previous.isNotEmpty) {
      await _loadAndPlayIndex(previous.first);
    } else if (restartCurrent) {
      await seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queueTracks.length) return;
    final target = _queueTracks[index];
    if (!_isTrackPlayable(target)) {
      _reportError(
        _offlineMode
            ? '"${target.title}" is unavailable offline.'
            : 'No Saavn match for "${target.title}".',
        kind: _offlineMode
            ? PlaybackFailureKind.offlineUnavailable
            : PlaybackFailureKind.noMatch,
      );
      _notifySelection();
      return;
    }
    await _loadAndPlayIndex(index);
  }

  @override
  Future<void> stop() async {
    final request = ++_loadRequest;
    _loading = false;
    _sourceReady = false;
    _usingLocalSource = false;
    _playWhenReady = false;
    if (_currentIndex < 0) mediaItem.add(null);
    await _player.pause();
    if (request != _loadRequest) return;
    await _player.stop();
    if (request == _loadRequest) await super.stop();
  }

  Future<void> disposeHandler() async {
    _artDio.close(force: true);
    await _queueChangedController.close();
    await _errorController.close();
    await _player.dispose();
  }
}
