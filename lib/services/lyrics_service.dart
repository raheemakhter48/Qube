import 'package:dio/dio.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/lrc_parser.dart';
import 'qube_catalog_service.dart';

/// Fetches time-synced `.lrc` lyrics from the free LRCLIB API.
class LyricsService {
  LyricsService({Dio? dio, QubeCatalogService? catalog})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: AppConstants.lrclibBaseUrl,
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 8),
              ),
            ),
        _catalog = catalog;

  final Dio _dio;
  final QubeCatalogService? _catalog;
  final Map<String, List<LyricLine>> _memoryCache = {};

  /// Strips common YouTube suffixes like `(Official Video)` or `[Lyrics]`
  /// to improve LRCLIB match rates.
  String _cleanTitle(String raw) {
    return raw
        .replaceAll(
          RegExp(
            r'[\(\[](official|lyrics|audio|video|hd|4k|mv|visualizer)[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  Future<List<LyricLine>> fetchSyncedLyrics({
    required String videoId,
    required String title,
    required String artist,
    int? durationSeconds,
  }) async {
    if (_memoryCache.containsKey(videoId)) {
      return _memoryCache[videoId]!;
    }
    if (videoId.startsWith('qube:')) {
      try {
        final lyrics = await _catalog?.lyrics(videoId.substring(5));
        if (lyrics == null || lyrics.trim().isEmpty) return const [];
        return _memoryCache[videoId] = LrcParser.parse(lyrics);
      } catch (_) {
        return const [];
      }
    }

    final cleanedTitle = _cleanTitle(title);

    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/get',
        queryParameters: <String, dynamic>{
          'track_name': cleanedTitle,
          'artist_name': artist,
          if (durationSeconds != null && durationSeconds > 0)
            'duration': durationSeconds,
        },
      );

      final synced = response.data?['syncedLyrics'] as String?;
      if (synced != null && synced.trim().isNotEmpty) {
        final parsed = LrcParser.parse(synced);
        _memoryCache[videoId] = parsed;
        return parsed;
      }
    } catch (_) {
      // Fallback to search endpoint below.
    }

    try {
      final searchResponse = await _dio.get<List<dynamic>>(
        '/search',
        queryParameters: <String, dynamic>{
          'q': '$cleanedTitle $artist',
        },
      );

      final items = searchResponse.data ?? const [];
      for (final item in items) {
        if (item is Map<String, dynamic>) {
          final synced = item['syncedLyrics'] as String?;
          if (synced != null && synced.trim().isNotEmpty) {
            final parsed = LrcParser.parse(synced);
            _memoryCache[videoId] = parsed;
            return parsed;
          }
        }
      }
    } catch (_) {
      // Offline or no lyrics found.
    }

    return const [];
  }
}
