import 'dart:developer' as developer;

import 'package:dio/dio.dart';

import '../models/audio_quality.dart';
import '../models/track_model.dart';

typedef SaavnArtist = ({String id, String name, String imageUrl});

/// Resolves JioSaavn song metadata and audio through a configurable API.
class SaavnService {
  SaavnService({Dio? client})
      : _client = client ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 8),
              headers: {'Accept': 'application/json'},
            )),
        _servers = client != null
            ? [client.options.baseUrl]
            : _configuredServer.isNotEmpty
                ? [_configuredServer]
                : [_primaryServer, _backupServer];

  static const _configuredServer = String.fromEnvironment('SAAVN_API_BASE_URL');
  static const _primaryServer = 'https://saavn.sumit.co';
  static const _backupServer = 'https://saavn.bycomsolutions.com';

  final Dio _client;
  final List<String> _servers;
  String? _lastWorkingServer;

  Future<({List<TrackModel> tracks, bool hasMore})> search(
    String query, {
    required int page,
  }) async {
    const limit = 20;
    final result = await _get(
      '/api/search/songs',
      queryParameters: {'query': query, 'page': page, 'limit': limit},
      decode: (data) {
        if (data is! Map<String, dynamic> || data['results'] is! List) {
          throw const FormatException('Invalid JioSaavn search response');
        }
        return data;
      },
    );
    final raw = result['results'] as List;
    final tracks = raw
        .whereType<Map<String, dynamic>>()
        .where((song) => _string(song['id']).isNotEmpty)
        .map(_toTrack)
        .toList();
    final total = _int(result['total']);
    return (
      tracks: tracks,
      hasMore: raw.length == limit &&
          (total == null || (page + 1) * limit < total),
    );
  }

  Future<List<SaavnArtist>> searchArtists(String query, {int page = 0}) async {
    final result = await _get(
      '/api/search/artists',
      queryParameters: {'query': query, 'page': page, 'limit': 20},
      decode: (data) {
        if (data is! Map<String, dynamic> || data['results'] is! List) {
          throw const FormatException('Invalid JioSaavn artist search response');
        }
        return data;
      },
    );
    final raw = result['results'] as List;
    return raw.whereType<Map<String, dynamic>>().where((artist) {
      return _string(artist['id']).isNotEmpty &&
          _string(artist['name']).isNotEmpty;
    }).map((artist) {
      final images = _urls(artist['image']).toList()
        ..sort((a, b) => _quality(b).compareTo(_quality(a)));
      return (
        id: _string(artist['id']),
        name: _string(artist['name']),
        imageUrl: images.firstOrNull?.url.toString() ?? '',
      );
    }).toList();
  }

  Future<List<TrackModel>> getArtistSongs(String artistId, {int page = 0}) async {
    try {
      final data = await _get(
        '/api/artists/${Uri.encodeComponent(artistId)}/songs',
        queryParameters: {'page': page},
        decode: (raw) => raw,
      );
      final list = switch (data) {
        final Map<String, dynamic> m when m['songs'] is List => m['songs'] as List,
        final List l => l,
        _ => const [],
      };
      final songs = list
          .whereType<Map<String, dynamic>>()
          .where((s) => _string(s['id']).isNotEmpty)
          .map(_toTrack)
          .toList();
      if (songs.isNotEmpty) return songs;
    } catch (_) {
      // Fall back to /api/artists/{id} topSongs below.
    }

    final detail = await _get(
      '/api/artists/${Uri.encodeComponent(artistId)}',
      decode: (raw) => raw is Map<String, dynamic> ? raw : const <String, dynamic>{},
    );
    final topSongs = detail['topSongs'];
    if (topSongs is! List) return const [];
    return topSongs
        .whereType<Map<String, dynamic>>()
        .where((s) => _string(s['id']).isNotEmpty)
        .map(_toTrack)
        .toList();
  }

  Future<List<Uri>> getAudioUrls(String id, AudioQuality quality) async {
    final songs = await _get(
      '/api/songs/${Uri.encodeComponent(id)}',
      decode: (data) => switch (data) {
        final List songs => songs,
        final Map<String, dynamic> song => [song],
        _ => throw const FormatException('Invalid JioSaavn song response'),
      },
    );
    final song = songs
        .whereType<Map<String, dynamic>>()
        .where((song) => _string(song['id']) == id)
        .firstOrNull;
    if (song == null) return const [];

    final entries = _urls(song['downloadUrl']).toList()
      ..sort((a, b) => quality.compareBitrates(_quality(a), _quality(b)));
    return {for (final entry in entries) entry.url}.toList();
  }

  Future<T> _get<T>(
    String path, {
    required T Function(Object?) decode,
    Map<String, dynamic>? queryParameters,
  }) async {
    final servers = {if (_lastWorkingServer case final server?) server, ..._servers};
    for (final server in servers) {
      try {
        final response = await _client.get<Object?>(
          '$server$path',
          queryParameters: queryParameters,
        );
        final body = response.data;
        if (body is! Map<String, dynamic> || body['success'] == false) {
          throw const FormatException('Invalid JioSaavn API response');
        }
        final result = decode(body['data']);
        _lastWorkingServer = server;
        return result;
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        developer.log(
          'Request failed (${status ?? error.type.name})',
          name: 'Qube.Saavn',
        );
        if (server == servers.last || CancelToken.isCancel(error)) rethrow;
      } on FormatException {
        developer.log('Response format was invalid', name: 'Qube.Saavn');
        if (server == servers.last) rethrow;
      }
    }
    throw StateError('No JioSaavn server configured');
  }

  TrackModel _toTrack(Map<String, dynamic> song) {
    final artists = song['artists'];
    final primary = artists is Map ? artists['primary'] : null;
    final names = primary is List
        ? primary
            .whereType<Map>()
            .map((artist) => _string(artist['name']))
            .where((name) => name.isNotEmpty)
            .join(', ')
        : _string(song['primaryArtists']);
    final rawImage = song['image'];
    final images = _urls(rawImage is List ? rawImage : [rawImage], artwork: true).toList()
      ..sort((a, b) => _quality(b).compareTo(_quality(a)));
    final albumObj = song['album'];
    final albumName = albumObj is Map
        ? _string(albumObj['name'])
        : _string(song['album']);
    final year = _int(song['year']);
    final isrc = _string(song['isrc']);

    return TrackModel(
      videoId: 'jiosaavn:${_string(song['id'])}',
      title: _string(song['name']),
      artist: names.isEmpty ? 'Unknown artist' : names,
      thumbnailUrl: images.firstOrNull?.url.toString() ?? '',
      durationSeconds: _int(song['duration']) ?? 0,
      album: albumName.isEmpty ? null : albumName,
      releaseYear: year,
      isrc: isrc.isEmpty ? null : isrc,
    );
  }

  Iterable<({String quality, Uri url})> _urls(Object? values, {bool artwork = false}) sync* {
    if (values is! List) return;
    for (final entry in values) {
      final raw = entry is Map ? _string(entry['url'] ?? entry['link']) : _string(entry);
      if (entry is! Map && !artwork) continue;
      final uri = Uri.tryParse(artwork && raw.startsWith('//') ? 'https:$raw' : raw);
      if (uri != null && (uri.scheme == 'https' || (artwork && uri.scheme == 'http')) &&
          uri.host.isNotEmpty) {
        yield (quality: entry is Map ? _string(entry['quality']) : '', url: uri);
      }
    }
  }

  int _quality(({String quality, Uri url}) entry) =>
      int.tryParse(RegExp(r'^\d+').stringMatch(entry.quality) ?? '') ?? 0;

  int? _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');

  String _string(Object? value) => value is String ? value.trim() : '';

  void dispose() => _client.close();
}
