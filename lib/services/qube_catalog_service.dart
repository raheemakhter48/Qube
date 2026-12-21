import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/audio_quality.dart';
import '../models/track_model.dart';
import 'storage_service.dart';

typedef CatalogAudioSource = ({Uri url, String extension, int? bytes});
typedef ImportedSongs = ({
  List<TrackModel> tracks,
  Map<String, TrackModel> recordings,
  Set<String> reviewed,
  Set<String> pending,
  bool enabled,
});

class QubeCatalogService {
  QubeCatalogService({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 12),
            ));

  static const _configuredServer = String.fromEnvironment('QUBE_API_BASE_URL');
  static final _server = _configuredServer.trim().isNotEmpty
      ? _configuredServer.trim()
      : kDebugMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? 'http://10.0.2.2:3000'
          : '';
  static const _audius = 'https://api.audius.co/v1';
  final Dio _dio;
  String? _session;
  final ValueNotifier<String?> _account = ValueNotifier(null);
  ValueListenable<String?> get account => _account;

  void _clearSession() {
    _session = null;
    _account.value = null;
    StorageService.instance.clearAuthSession();
  }

  void restoreSession({required String token, required String accountId}) {
    if (token.isEmpty || !RegExp(r'^[a-f0-9-]{36}$').hasMatch(accountId)) {
      return;
    }
    _session = token;
    _account.value = accountId;
  }

  Uri? get _serverUri {
    final uri = Uri.tryParse(_server);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment ||
        (uri.scheme != 'https' && !(kDebugMode && uri.scheme == 'http'))) {
      return null;
    }
    return uri;
  }

  bool get configured => _serverUri != null;
  bool get signedIn => _session != null;

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    String method = 'GET',
  }) async {
    final server = _serverUri;
    if (server == null) throw StateError('Configure a valid Qube backend URL.');
    final token = _session;
    try {
      final response = await _dio.request<Map<String, dynamic>>(
        '${server.toString().replaceFirst(RegExp(r"/$"), "")}/api$path',
        queryParameters: query,
        data: body,
        options: Options(
          method: method,
          followRedirects: false,
          headers: {if (token != null) 'Authorization': 'Bearer $token'},
        ),
      );
      return response.data ?? const {};
    } on DioException catch (error) {
      if (error.response?.statusCode == 401 && token != null && token == _session) {
        _clearSession();
      }
      rethrow;
    }
  }

  List<TrackModel> decodeTracks(Object? body) {
    if (body is! List) return const [];
    return body.whereType<Map<String, dynamic>>().where((item) {
      final id = item['id'];
      return id is String && id.isNotEmpty;
    }).map((item) => TrackModel(
      videoId: 'qube:${item['id']}',
      title: _string(item['title']),
      artist: _string(item['artist']),
      thumbnailUrl: _string(item['artwork']),
      durationSeconds: (item['durationSeconds'] as num?)?.toInt() ?? 0,
      album: item['album'] is String ? item['album'] as String : null,
      isrc: item['isrc'] is String ? item['isrc'] as String : null,
      remotePlaybackAllowed: item['unavailable'] != true &&
          (item['streamable'] == true || item['provider'] == 'import'),
      remoteDownloadAllowed: item['downloadable'] == true,
      artistId: item['provider'] == 'import' ? null : item['artistId'] as String?,
      albumId: item['provider'] == 'import' ? null : item['albumId'] as String?,
    )).toList();
  }

  String _string(Object? value) => value is String ? value : '';

  Future<List<TrackModel>> search(String query, int offset) async {
    final body = await _request('/search', query: {'q': query, 'offset': offset});
    return decodeTracks(body['tracks']);
  }

  Future<List<TrackModel>> home(String? artist) async {
    final body = await _request(
      '/home', query: {if (artist != null) 'artist': artist},
    );
    return decodeTracks(body['recommendations']);
  }

  Future<List<TrackModel>> trending() async {
    final body = await _request('/trending');
    return decodeTracks(body['tracks']);
  }

  Future<Map<String, dynamic>> collection(String id, {required bool album}) {
    return _request('/${album ? 'albums' : 'artists'}/${Uri.encodeComponent(id)}');
  }

  Future<String?> lyrics(String id) async {
    final body = await _request('/lyrics/${Uri.encodeComponent(id)}');
    return body['syncedLyrics'] as String?;
  }

  Future<List<CatalogAudioSource>> sources(
    String id,
    AudioQuality quality, {
    required bool download,
  }) async {
    final body = await _request(
      '/playback/resolve', method: 'POST',
      body: {'trackId': id, 'mode': download ? 'download' : 'stream'},
    );
    final raw = body['sources'];
    if (raw is! List) return const [];
    final items = raw.whereType<Map<String, dynamic>>().toList()
      ..sort((a, b) => quality.compareBitrates(
        (a['kbps'] as num?)?.toInt() ?? 0,
        (b['kbps'] as num?)?.toInt() ?? 0,
      ));
    final sources = <CatalogAudioSource>[];
    for (final item in items) {
      final url = Uri.tryParse(_string(item['url']));
      final extension = _string(item['extension']);
      if (url != null &&
          (url.scheme == 'https' || url.scheme == 'http') &&
          url.host.isNotEmpty &&
          const {'mp3', 'm4a', 'aac', 'opus'}.contains(extension)) {
        sources.add((url: url, extension: extension, bytes: null));
      }
    }
    return sources;
  }

  Future<({List<TrackModel> tracks, bool hasMore})> audiusSearchPage(
    String query, {
    required int offset,
  }) => _audiusTracks('/tracks/search', {'query': query, 'offset': offset});

  Future<List<TrackModel>> audiusSearch(String query, {required int offset}) async =>
      (await audiusSearchPage(query, offset: offset)).tracks;

  Future<List<TrackModel>> audiusTrending() async =>
      (await _audiusTracks('/tracks/trending', const {})).tracks;

  Future<({List<TrackModel> tracks, bool hasMore})> _audiusTracks(
    String path, Map<String, dynamic> parameters,
  ) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '$_audius$path',
      queryParameters: {...parameters, 'limit': 20, 'app_name': 'Qube'},
    );
    final raw = response.data?['data'];
    if (raw is! List) return (tracks: const <TrackModel>[], hasMore: false);
    final tracks = raw.whereType<Map<String, dynamic>>().where((item) =>
        RegExp(r'^[A-Za-z0-9]{1,32}$').hasMatch(_string(item['id'])) &&
        item['is_streamable'] != false && item['is_stream_gated'] != true &&
        (item['access'] is! Map || (item['access'] as Map)['stream'] != false)
    ).map((item) {
      final owner = item['user'];
      final artwork = item['artwork'];
      return TrackModel(
        videoId: 'audius:${item['id']}',
        title: _string(item['title']),
        artist: owner is Map ? _string(owner['name']) : '',
        thumbnailUrl: artwork is Map ? _string(artwork['480x480'] ?? artwork['150x150']) : '',
        durationSeconds: (item['duration'] as num?)?.toInt() ?? 0,
        remoteDownloadAllowed: false,
      );
    }).toList();
    return (tracks: tracks, hasMore: raw.length == 20);
  }

  CatalogAudioSource audiusSource(String id) {
    if (!RegExp(r'^[A-Za-z0-9]{1,32}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid Audius recording ID');
    }
    final url = Uri.parse('$_audius/tracks/$id/stream?app_name=Qube');
    return (url: url, extension: 'mp3', bytes: null);
  }

  Future<void> signIn(String email, String password, {required bool register}) async {
    final body = await _request(
      register ? '/auth/register' : '/auth/login',
      method: 'POST', body: {'email': email, 'password': password},
    );
    final token = body['token'];
    final id = body['accountId'];
    if (token is! String || token.isEmpty || id is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) {
      throw StateError('Update and restart the Qube backend, then sign in again.');
    }
    _session = token;
    _account.value = id;
    await StorageService.instance.saveAuthSession(token, id);
  }

  Future<void> signOut() async {
    final token = _session;
    try {
      await _request('/auth/logout', method: 'POST');
    } finally {
      if (_session == token) _clearSession();
    }
  }

  Future<Map<String, dynamic>> library() => _request('/library');

  Future<ImportedSongs?> importedLikes() async {
    final body = await _request('/library/imported-likes');
    final playlist = body['playlist'];
    if (playlist is! Map || playlist['name'] is! String || playlist['tracks'] is! List) {
      return null;
    }
    final rows = (playlist['tracks'] as List).whereType<Map<String, dynamic>>();
    final matching = body['matching'];
    final rawJobs = matching is Map ? matching['jobs'] : null;
    final jobs = rawJobs is List ? rawJobs.whereType<Map<String, dynamic>>() : const <Map<String, dynamic>>[];
    final recordings = <String, TrackModel>{};
    final reviewed = <String>{};
    final pending = <String>{};
    for (final job in jobs) {
      final id = job['trackId'];
      if (id is! String) continue;
      final key = 'qube:$id';
      if (job['status'] == 'pending') pending.add(key);
      if (job['status'] == 'review') reviewed.add(key);
      final raw = job['recording'];
      if (raw is Map && raw['videoId'] is String) recordings[key] = TrackModel.fromMap(raw);
    }
    return (
      recordings: recordings,
      reviewed: reviewed,
      pending: pending,
      enabled: matching is Map && matching['enabled'] == true,
      tracks: [
        for (final row in rows)
          for (final track in decodeTracks([row]))
            row['provider'] == 'import' ? track.copyWith(remotePlaybackAllowed: false) : track,
      ],
    );
  }
  Future<void> setImportedMatching(bool enabled) async {
    await _request('/library/imported-likes/matching', method: 'PUT', body: {'enabled': enabled});
  }
  Future<Map<String, dynamic>> queue() => _request('/queue');

  Future<void> saveQueue(List<String> ids, int index) async {
    await _request('/queue', method: 'PUT', body: {'trackIds': ids, 'currentIndex': index});
  }

  Future<void> like(String id, bool liked) async {
    await _request('/likes', method: 'POST', body: {'trackId': id, 'liked': liked});
  }

  Map<String, Object?> _cloudTrack(TrackModel track) {
    final id = track.backendId ?? (track.audiusId == null ? null : 'audius:${track.audiusId}');
    if (id != null) return {'trackId': id};
    return {
      'title': track.title,
      'artist': track.artist.trim().isEmpty ? 'Unknown artist' : track.artist,
      'durationSeconds': track.durationSeconds,
      if (track.album != null) 'album': track.album,
      if (track.isrc != null) 'isrc': track.isrc,
      if (track.hasYouTubeId) 'providerIds': {'youtube': track.videoId},
    };
  }

  Future<void> syncLike(TrackModel track, bool liked) async {
    final data = _cloudTrack(track);
    await _request('/likes', method: 'POST', body: {
      'liked': liked,
      if (data.containsKey('trackId')) ...data else 'track': data,
    });
  }

  Future<void> publishPlaylist(String key, String name, List<TrackModel> tracks) async {
    await _request('/library/import', method: 'POST', body: {
      'name': name,
      'sourceKey': key,
      'tracks': tracks.map(_cloudTrack).toList(),
    });
  }

  Future<void> recordPlay(String id) async {
    await _request('/history', method: 'POST', body: {'trackId': id});
  }

  Future<void> sendEvent(Map<String, dynamic> eventPayload) async {
    await _request('/events', method: 'POST', body: eventPayload);
  }

  Future<void> deleteEvents() async {
    await _request('/events', method: 'DELETE');
  }

  Future<Map<String, dynamic>> importPlaylist(String name, List<Object?> tracks) {
    return _request('/library/import', method: 'POST', body: {'name': name, 'tracks': tracks});
  }

  void dispose() {
    _dio.close();
    _account.dispose();
  }
}
