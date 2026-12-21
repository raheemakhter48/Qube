import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';
import '../models/track_model.dart';
import 'storage_service.dart';
import 'youtube_service.dart';

/// Downloads audio-only streams and cover artwork into private app storage
/// (`getApplicationDocumentsDirectory`) with live progress callbacks.
class DownloadService {
  DownloadService({
    required YoutubeService youtubeService,
    required StorageService storageService,
    Dio? dio,
  })  : _youtubeService = youtubeService,
        _storageService = storageService,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ));

  final YoutubeService _youtubeService;
  final StorageService _storageService;
  final Dio _dio;

  final Map<String, CancelToken> _activeTokens = {};

  Future<Directory> _ensureSubdir(String subdir) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final sep = Platform.pathSeparator;
    final account = _storageService.accountId;
    final root = account == null ? docsDir.path : '${docsDir.path}${sep}accounts$sep$account';
    final target = Directory('$root$sep$subdir');
    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    return target;
  }

  /// Downloads [track] at the preferred available quality with its cover,
  /// updating [onProgress] in `[0.0, 1.0]`.
  Future<TrackModel> downloadTrack(
    TrackModel track, {
    required void Function(double progress) onProgress,
  }) async {
    final existing = _storageService.getDownloadedTrack(track.videoId);
    if (existing != null &&
        existing.hasLocalAudio &&
        existing.saavnId == track.saavnId) {
      onProgress(1.0);
      return existing;
    }

    final cancelToken = CancelToken();
    if (_activeTokens.containsKey(track.videoId)) {
      throw StateError('This track is already downloading.');
    }
    if (!track.canDownloadAudio) {
      throw StateError('This track is unavailable for download.');
    }
    _activeTokens[track.videoId] = cancelToken;
    File? partialAudio;
    File? partialCover;
    File? savedAudio;
    File? savedCover;
    var committed = false;

    try {
      final streams = await _youtubeService.getTrackAudioSources(
        track,
        forDownload: true,
        quality: _storageService.downloadQuality,
      );
      final audioDir = await _ensureSubdir(AppConstants.audioSubdir);
      final coverDir = await _ensureSubdir(AppConstants.coversSubdir);
      final fileName = Uri.encodeComponent(track.videoId);
      final coverPath =
          '${coverDir.path}${Platform.pathSeparator}$fileName.jpg';

      for (final stream in streams) {
        if (cancelToken.isCancelled) throw cancelToken.cancelError!;
        if (Platform.isIOS && stream.extension == 'webm') continue;
        final path =
            '${audioDir.path}${Platform.pathSeparator}$fileName.${stream.extension}';
        partialAudio = File('$path.part');
        try {
          final response = await _dio.download(
            stream.url.toString(),
            partialAudio.path,
            cancelToken: cancelToken,
            onReceiveProgress: (received, total) {
              if (total > 0) {
                onProgress((received / total).clamp(0.0, 0.95));
              }
            },
          );
          if (cancelToken.isCancelled) throw cancelToken.cancelError!;
          final bytes = await partialAudio.length();
          final expectedSize = stream.bytes ?? 0;
          final contentType =
              response.headers.value(Headers.contentTypeHeader) ?? '';
          if (bytes == 0 ||
              (expectedSize > 0 && bytes != expectedSize) ||
              contentType.startsWith('text/') ||
              contentType.contains('json')) {
            continue;
          }
          savedAudio = await partialAudio.rename(path);
          break;
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) rethrow;
        } finally {
          await _removeFile(partialAudio);
          partialAudio = null;
        }
      }
      if (savedAudio == null) throw StateError('No downloadable audio stream.');

      if (track.thumbnailUrl.isNotEmpty) {
        partialCover = File('$coverPath.part');
        try {
          await _dio.download(
            track.thumbnailUrl,
            partialCover.path,
            cancelToken: cancelToken,
          );
          savedCover = await partialCover.rename(coverPath);
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) rethrow;
        } on FileSystemException {
          // Audio can be used without artwork.
        }
      }

      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
      final downloadedTrack = track.copyWith(
        localAudioPath: savedAudio.path,
        localCoverPath: savedCover?.path,
        downloadedAt: DateTime.now(),
      );

      await _storageService.saveDownloadedTrack(downloadedTrack);
      committed = true;
      onProgress(1.0);
      return downloadedTrack;
    } finally {
      try {
        await _removeFile(partialAudio);
        await _removeFile(partialCover);
        if (!committed) {
          await _removeFile(savedAudio);
          await _removeFile(savedCover);
        }
      } finally {
        _activeTokens.remove(track.videoId);
      }
    }
  }

  void cancelDownload(String videoId) {
    _activeTokens[videoId]?.cancel('Cancelled by user');
  }

  void dispose() {
    for (final token in _activeTokens.values) {
      token.cancel('Download session closed');
    }
    _dio.close(force: true);
  }

  Future<void> _removeFile(File? file) async {
    if (file != null && await file.exists()) await file.delete();
  }

  /// Removes downloaded audio/cover files from disk and cleans Hive record.
  Future<void> deleteDownload(String videoId) async {
    final track = _storageService.getDownloadedTrack(videoId);
    if (track != null) {
      if (track.localAudioPath != null) {
        final audioFile = File(track.localAudioPath!);
        if (await audioFile.exists()) {
          await audioFile.delete();
        }
      }
      if (track.localCoverPath != null) {
        final coverFile = File(track.localCoverPath!);
        if (await coverFile.exists()) {
          await coverFile.delete();
        }
      }
    }
    await _storageService.removeDownloadedTrack(videoId);
  }
}
