import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
// The public playlist iterator deduplicates entries and skips unavailable rows.
// ignore: implementation_imports
import 'package:youtube_explode_dart/src/reverse_engineering/pages/playlist_page.dart';

import '../models/playlist_model.dart';
import '../models/track_model.dart';

class YoutubePlaylistImport {
  static String playlistId(String input) {
    final id = anyPlaylistId(input);
    if (id == 'WL' || id == 'LL' || id.startsWith('RD')) {
      throw const FormatException('Paste a public YouTube Music playlist link.');
    }
    return id;
  }

  static String anyPlaylistId(String input) {
    final uri = Uri.tryParse(input.trim());
    const hosts = {
      'youtube.com',
      'www.youtube.com',
      'music.youtube.com',
      'm.youtube.com',
      'youtu.be',
    };
    final id = uri?.queryParameters['list'];
    if (uri?.scheme != 'https' ||
        !hosts.contains(uri?.host) ||
        id == null ||
        !PlaylistId.validatePlaylistId(id)) {
      throw const FormatException('Paste a valid YouTube Music playlist link.');
    }
    return id;
  }

  Future<PlaylistModel> fetch(
    String link, {
    required void Function(int) onProgress,
  }) async {
    final id = playlistId(link);
    final client = YoutubeHttpClient();
    const timeout = Duration(seconds: 20);
    try {
      var page = await PlaylistPage.get(client, id).timeout(timeout);
      final name = page.title?.trim();
      if (name == null || name.isEmpty) {
        throw StateError('YouTube did not return a public playlist.');
      }
      final expectedCount = page.videoCount;
      final tracks = <TrackModel>[];
      final seenContinuations = <String>{};
      while (true) {
        for (final entry in page.videos) {
          final rawId = entry.root['videoId'];
          final videoId = rawId is String ? rawId : '';
          tracks.add(TrackModel(
            videoId: videoId,
            title: entry.title.isEmpty ? 'Unavailable video' : entry.title,
            artist: entry.author,
            thumbnailUrl: VideoId.validateVideoId(videoId)
                ? ThumbnailSet(videoId).highResUrl : '',
            durationSeconds: entry.duration?.inSeconds ?? 0,
            remotePlaybackAllowed: false,
            remoteDownloadAllowed: false,
          ));
        }
        onProgress(tracks.length);
        final continuation = page.initialData.continuationToken;
        if (continuation == null || continuation.isEmpty) break;
        if (!seenContinuations.add(continuation)) {
          throw StateError('YouTube repeated a playlist page.');
        }
        final next = await page.nextPage(client).timeout(timeout);
        if (next == null) throw StateError('YouTube did not complete the playlist.');
        page = next;
      }
      if (expectedCount != null && tracks.length < expectedCount) {
        throw StateError('YouTube did not expose every playlist entry.');
      }
      return PlaylistModel(
        id: 'youtube-playlist:$id',
        name: name,
        tracks: tracks,
        createdAt: DateTime.now(),
      );
    } finally {
      client.close();
    }
  }

  /// Imports a user-authorized private YouTube Music playlist using an OAuth
  /// bearer [accessToken] via YouTube Data API v3.
  Future<PlaylistModel> fetchAuthorizedPrivate(
    String link, {
    required String accessToken,
    required void Function(int) onProgress,
    Dio? dio,
  }) async {
    final token = accessToken.trim();
    if (token.isEmpty) {
      throw StateError(
        'Authorize YouTube account access before importing a private playlist.',
      );
    }
    final id = anyPlaylistId(link);
    final http = dio ??
        Dio(BaseOptions(
          baseUrl: 'https://www.googleapis.com/youtube/v3',
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 20),
          followRedirects: false,
        ));
    final authorization = Options(
      headers: {'Authorization': 'Bearer $token'},
      followRedirects: false,
    );

    try {
      final metaResponse = await http.get<Map<String, dynamic>>(
        '/playlists',
        queryParameters: {'part': 'snippet,contentDetails', 'id': id},
        options: authorization,
      );
      final metaItems = metaResponse.data?['items'];
      final firstMeta = metaItems is List && metaItems.isNotEmpty
          ? metaItems.first as Map<String, dynamic>?
          : null;
      final metaSnippet = firstMeta?['snippet'] as Map<String, dynamic>?;
      final name = (metaSnippet?['title'] as String?)?.trim();
      if (name == null || name.isEmpty) {
        throw StateError('Authorized account could not access this playlist.');
      }

      final tracks = <TrackModel>[];
      final expectedCount = (firstMeta?['contentDetails'] as Map?)?['itemCount'];
      String? pageToken;
      final seenTokens = <String>{};
      while (true) {
        final response = await http.get<Map<String, dynamic>>(
          '/playlistItems',
          options: authorization,
          queryParameters: {
            'part': 'snippet,contentDetails',
            'playlistId': id,
            'maxResults': 50,
            if (pageToken != null) 'pageToken': pageToken,
          },
        );
        final items = response.data?['items'];
        if (items is! List) throw StateError('YouTube did not return playlist items.');
        {
          final ids = items.whereType<Map>().map((item) {
            final details = item['contentDetails'];
            return details is Map ? details['videoId'] : null;
          }).whereType<String>().where(VideoId.validateVideoId).toSet();
          final durations = <String, int>{};
          if (ids.isNotEmpty) {
            final videos = await http.get<Map<String, dynamic>>(
              '/videos', options: authorization,
              queryParameters: {'part': 'contentDetails', 'id': ids.join(',')},
            );
            final details = videos.data?['items'];
            if (details is List) {
              for (final video in details.whereType<Map>()) {
                final videoId = video['id'];
                final info = video['contentDetails'];
                if (videoId is String && info is Map) {
                  durations[videoId] = parseYoutubeDuration(info['duration']);
                }
              }
            }
          }
          for (final item in items.whereType<Map<String, dynamic>>()) {
            final snippet = item['snippet'] as Map<String, dynamic>?;
            final resource = snippet?['resourceId'] as Map<String, dynamic>?;
            final videoId = (resource?['videoId'] as String?) ?? '';
            final title = (snippet?['title'] as String?) ?? 'Unavailable video';
            final artist =
                (snippet?['videoOwnerChannelTitle'] as String?) ?? '';
            final thumbs = snippet?['thumbnails'] as Map<String, dynamic>?;
            final high = (thumbs?['high'] ?? thumbs?['medium'])
                as Map<String, dynamic>?;
            final thumbUrl = (high?['url'] as String?) ??
                (VideoId.validateVideoId(videoId)
                    ? ThumbnailSet(videoId).highResUrl
                    : '');
            tracks.add(TrackModel(
              videoId: videoId,
              title: title,
              artist: artist,
              thumbnailUrl: thumbUrl,
              durationSeconds: durations[videoId] ?? 0,
              remotePlaybackAllowed: false,
              remoteDownloadAllowed: false,
            ));
          }
        }
        onProgress(tracks.length);

        final nextToken = response.data?['nextPageToken'] as String?;
        if (nextToken == null || nextToken.isEmpty) break;
        if (!seenTokens.add(nextToken)) {
          throw StateError('YouTube repeated a private playlist page.');
        }
        pageToken = nextToken;
      }

      if (expectedCount is int && tracks.length < expectedCount) {
        throw StateError('YouTube did not expose every playlist entry.');
      }
      return PlaylistModel(
        id: 'youtube-playlist:$id',
        name: name,
        tracks: tracks,
        createdAt: DateTime.now(),
      );
    } finally {
      if (dio == null) http.close();
    }
  }

  static int parseYoutubeDuration(Object? value) {
    if (value is! String) return 0;
    final match = RegExp(r'^P(?:(\d+)D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$')
        .firstMatch(value);
    if (match == null) return 0;
    int part(int index) => int.tryParse(match[index] ?? '') ?? 0;
    return part(1) * 86400 + part(2) * 3600 + part(3) * 60 + part(4);
  }
}
