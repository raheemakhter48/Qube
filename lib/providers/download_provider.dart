import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track_model.dart';
import '../services/download_service.dart';
import '../services/storage_service.dart';
import 'player_provider.dart';

final downloadServiceProvider = Provider<DownloadService>((ref) {
  final service = DownloadService(
    youtubeService: ref.watch(youtubeServiceProvider),
    storageService: ref.watch(storageServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

class DownloadState {
  const DownloadState({
    this.downloads = const [],
    this.progressById = const {},
    this.errorMessage,
  });

  final List<TrackModel> downloads;
  final Map<String, double> progressById;
  final String? errorMessage;

  bool isDownloading(String videoId) => progressById.containsKey(videoId);
  double? progressFor(String videoId) => progressById[videoId];
  bool isDownloaded(String videoId) =>
      downloads.any((t) => t.videoId == videoId && t.hasLocalAudio);
  bool isTrackDownloaded(TrackModel track) => downloads.any(
        (t) =>
            t.videoId == track.videoId &&
            t.hasLocalAudio &&
            t.saavnId == track.saavnId,
      );

  DownloadState copyWith({
    List<TrackModel>? downloads,
    Map<String, double>? progressById,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadState(
      downloads: downloads ?? this.downloads,
      progressById: progressById ?? this.progressById,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class DownloadNotifier extends StateNotifier<DownloadState> {
  DownloadNotifier(this._downloadService, this._storageService)
      : super(
          DownloadState(downloads: _storageService.getDownloadedTracks()),
        );

  final DownloadService _downloadService;
  final StorageService _storageService;

  void refresh() {
    state = state.copyWith(downloads: _storageService.getDownloadedTracks());
  }

  Future<void> downloadTrack(TrackModel track) async {
    final alreadySaved = state.downloads.any(
      (t) =>
          t.videoId == track.videoId &&
          t.hasLocalAudio &&
          t.saavnId == track.saavnId,
    );
    if (state.isDownloading(track.videoId) || alreadySaved) {
      return;
    }

    final updatedProgress = Map<String, double>.from(state.progressById)
      ..[track.videoId] = 0.0;
    state = state.copyWith(progressById: updatedProgress, clearError: true);

    try {
      await _downloadService.downloadTrack(
        track,
        onProgress: (progress) {
          if (!mounted) return;
          final nextMap = Map<String, double>.from(state.progressById)
            ..[track.videoId] = progress;
          state = state.copyWith(progressById: nextMap);
        },
      );
      if (!mounted) return;
      final doneMap = Map<String, double>.from(state.progressById)
        ..remove(track.videoId);
      state = state.copyWith(
        downloads: _storageService.getDownloadedTracks(),
        progressById: doneMap,
      );
    } catch (e) {
      if (!mounted) return;
      final errMap = Map<String, double>.from(state.progressById)
        ..remove(track.videoId);
      state = state.copyWith(
        progressById: errMap,
        errorMessage: e is DioException && CancelToken.isCancel(e)
            ? null
            : 'Download failed for "${track.title}".',
      );
    }
  }

  Future<void> downloadAll(List<TrackModel> tracks) async {
    for (final track in tracks) {
      if (!mounted) return;
      if (track.canDownloadAudio && !state.isTrackDownloaded(track)) {
        await downloadTrack(track);
      }
    }
  }

  Future<void> deleteDownload(String videoId) async {
    if (state.isDownloading(videoId)) return;
    try {
      await _downloadService.deleteDownload(videoId);
      if (!mounted) return;
      refresh();
    } catch (_) {
      if (!mounted) return;
      refresh();
      state = state.copyWith(errorMessage: 'Could not delete the download.');
    }
  }

  void cancelDownload(String videoId) {
    _downloadService.cancelDownload(videoId);
  }
}

final downloadProvider =
    StateNotifierProvider<DownloadNotifier, DownloadState>((ref) {
  return DownloadNotifier(
    ref.watch(downloadServiceProvider),
    ref.watch(storageServiceProvider),
  );
});
