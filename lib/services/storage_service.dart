import 'package:hive_flutter/hive_flutter.dart';

import '../core/constants/app_constants.dart';
import '../models/audio_quality.dart';
import '../models/playlist_model.dart';
import '../models/track_model.dart';
import 'recommendation_service.dart';

/// Local NoSQL persistence layer backed by Hive boxes:
/// `downloads_box`, `playlists_box`, `liked_box`, and `search_history_box`.
class StorageService {
  StorageService._([this.accountId]);

  static final StorageService instance = StorageService._();
  final String? accountId;
  static final Map<String, Future<StorageService>> _accounts = {};

  static Future<StorageService> forAccount(String id) => _accounts.putIfAbsent(id, () async {
    final storage = StorageService._(id);
    try {
      await storage.init();
      return storage;
    } catch (_) {
      _accounts.remove(id);
      rethrow;
    }
  });

  late Box<dynamic> _downloadsBox;
  late Box<dynamic> _playlistsBox;
  late Box<dynamic> _likedBox;
  late Box<dynamic> _searchHistoryBox;
  late Box<dynamic> _settingsBox;

  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    if (accountId == null) await Hive.initFlutter();
    String boxName(String name) => accountId == null ? name : '${accountId}_$name';
    _downloadsBox = await Hive.openBox<dynamic>(boxName(AppConstants.downloadsBox));
    _playlistsBox = await Hive.openBox<dynamic>(boxName(AppConstants.playlistsBox));
    _likedBox = await Hive.openBox<dynamic>(boxName(AppConstants.likedBox));
    _searchHistoryBox =
        await Hive.openBox<dynamic>(boxName(AppConstants.searchHistoryBox));
    _settingsBox = await Hive.openBox<dynamic>(boxName(AppConstants.settingsBox));
    _initialized = true;
  }

  bool get canImportPreviousDeviceLibrary {
    if (accountId == null) return false;
    final previous = StorageService.instance;
    final owner = previous._settingsBox.get('legacyLibraryOwner');
    if (owner != null && owner != accountId) return false;
    if (_settingsBox.get('legacyLibraryImported') == true) return false;
    return previous._likedBox.isNotEmpty ||
        previous._playlistsBox.isNotEmpty ||
        previous._downloadsBox.isNotEmpty ||
        previous.getRecentlyPlayed().isNotEmpty;
  }

  Future<void> importPreviousDeviceLibrary() async {
    if (!canImportPreviousDeviceLibrary) return;
    final previous = StorageService.instance;
    await previous._settingsBox.put('legacyLibraryOwner', accountId);
    for (final (source, target) in [
      (previous._likedBox, _likedBox),
      (previous._playlistsBox, _playlistsBox),
      (previous._downloadsBox, _downloadsBox),
    ]) {
      await target.putAll({
        for (final key in source.keys)
          if (!target.containsKey(key)) key: source.get(key),
      });
    }
    final recent = <String, TrackModel>{};
    for (final track in [...getRecentlyPlayed(), ...previous.getRecentlyPlayed()]) {
      recent.putIfAbsent(track.videoId, () => track);
    }
    await _settingsBox.put('recentlyPlayed', recent.values.take(20).map((track) => track.toMap()).toList());
    await _settingsBox.put('legacyLibraryImported', true);
  }

  bool get offlineMode => _settingsBox.get('offlineMode') == true;
  bool get autoplay => _settingsBox.get('autoplay') != false;
  bool get downloadOnLike => _settingsBox.get('downloadOnLike') != false;
  bool get analyticsConsent => _settingsBox.get('analyticsConsent') == true;
  AudioQuality get streamingQuality => _readQuality('streamingQuality');
  AudioQuality get downloadQuality => _readQuality('downloadQuality');

  AudioQuality _readQuality(String key) {
    final saved = _settingsBox.get(key);
    return AudioQuality.values.where((quality) => quality.name == saved)
            .firstOrNull ??
        AudioQuality.best;
  }

  Future<void> saveOfflineMode(bool enabled) =>
      _settingsBox.put('offlineMode', enabled);

  Future<void> saveAutoplay(bool enabled) =>
      _settingsBox.put('autoplay', enabled);

  Future<void> saveDownloadOnLike(bool enabled) =>
      _settingsBox.put('downloadOnLike', enabled);

  Future<void> saveAnalyticsConsent(bool enabled) =>
      _settingsBox.put('analyticsConsent', enabled);

  Future<void> saveStreamingQuality(AudioQuality quality) =>
      _settingsBox.put('streamingQuality', quality.name);

  Future<void> saveDownloadQuality(AudioQuality quality) =>
      _settingsBox.put('downloadQuality', quality.name);

  String? get savedAuthToken => _settingsBox.get('authToken') as String?;
  String? get savedAccountId => _settingsBox.get('authAccountId') as String?;

  Future<void> saveAuthSession(String token, String accountId) async {
    await _settingsBox.put('authToken', token);
    await _settingsBox.put('authAccountId', accountId);
  }

  Future<void> clearAuthSession() async {
    await _settingsBox.delete('authToken');
    await _settingsBox.delete('authAccountId');
  }

  TastePreferences getTastePreferences() {
    final raw = _settingsBox.get('tastePreferences');
    return TastePreferences.fromMap(raw is Map<dynamic, dynamic> ? raw : null);
  }

  Future<void> saveTastePreferences(TastePreferences prefs) =>
      _settingsBox.put('tastePreferences', prefs.toMap());

  Map<String, double> getLongTermTasteWeights() {
    final raw = _settingsBox.get('longTermTasteWeights');
    if (raw is! Map) return {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is num)
          entry.key as String: (entry.value as num).toDouble(),
    };
  }

  Future<void> saveLongTermTasteWeights(Map<String, double> weights) =>
      _settingsBox.put('longTermTasteWeights', weights);

  Set<String> getDislikedTrackIds() {
    final raw = _settingsBox.get('dislikedTrackIds');
    if (raw is! List) return {};
    return raw.whereType<String>().toSet();
  }

  Future<void> saveDislikedTrackIds(Set<String> ids) =>
      _settingsBox.put('dislikedTrackIds', ids.toList());

  Future<void> resetPersonalization() async {
    await _settingsBox.delete('tastePreferences');
    await _settingsBox.delete('longTermTasteWeights');
    await _settingsBox.delete('dislikedTrackIds');
  }

  TrackModel? getImportedRecording(String importedId) {
    final raw = _settingsBox.get('importedRecording:$importedId');
    return raw is Map<dynamic, dynamic> ? TrackModel.fromMap(raw) : null;
  }

  Future<void> saveImportedRecording(String importedId, TrackModel recording) =>
      _settingsBox.put('importedRecording:$importedId', recording.toMap());

  List<TrackModel> getRecentlyPlayed() {
    final saved = _settingsBox.get('recentlyPlayed');
    if (saved is! List) return const [];
    return saved
        .whereType<Map<dynamic, dynamic>>()
        .map(TrackModel.fromMap)
        .toList();
  }

  Stream<List<TrackModel>> watchRecentlyPlayed() async* {
    yield getRecentlyPlayed();
    yield* _settingsBox.watch(key: 'recentlyPlayed').map((_) => getRecentlyPlayed());
  }

  Future<void> recordPlay(TrackModel track) {
    final recent = getRecentlyPlayed();
    if (recent.firstOrNull?.videoId == track.videoId) {
      return Future<void>.value();
    }
    return _settingsBox.put('recentlyPlayed', [
      track.toMap(),
      ...recent
          .where((item) => item.videoId != track.videoId)
          .take(19)
          .map((item) => item.toMap()),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Downloads
  // ---------------------------------------------------------------------------

  List<TrackModel> getDownloadedTracks() {
    final byId = <String, TrackModel>{};
    if (accountId != null && StorageService.instance._initialized) {
      for (final raw in StorageService.instance._downloadsBox.values) {
        if (raw is Map<dynamic, dynamic>) {
          final track = TrackModel.fromMap(raw);
          if (track.hasLocalAudio) byId[track.videoId] = track;
        }
      }
    }
    for (final raw in _downloadsBox.values) {
      if (raw is Map<dynamic, dynamic>) {
        final track = TrackModel.fromMap(raw);
        if (track.hasLocalAudio) byId[track.videoId] = track;
      }
    }
    return byId.values.toList()
      ..sort(
        (a, b) => (b.downloadedAt ?? DateTime(0))
            .compareTo(a.downloadedAt ?? DateTime(0)),
      );
  }

  TrackModel? getDownloadedTrack(String videoId) {
    final raw = _downloadsBox.get(videoId);
    if (raw is Map<dynamic, dynamic>) {
      return TrackModel.fromMap(raw);
    }
    if (accountId != null && StorageService.instance._initialized) {
      final sharedRaw = StorageService.instance._downloadsBox.get(videoId);
      if (sharedRaw is Map<dynamic, dynamic>) {
        return TrackModel.fromMap(sharedRaw);
      }
    }
    return null;
  }

  bool isDownloaded(String videoId) =>
      _downloadsBox.containsKey(videoId) ||
      (accountId != null &&
          StorageService.instance._initialized &&
          StorageService.instance._downloadsBox.containsKey(videoId));

  Future<void> saveDownloadedTrack(TrackModel track) async {
    await _downloadsBox.put(track.videoId, track.toMap());
  }

  Future<void> removeDownloadedTrack(String videoId) async {
    await _downloadsBox.delete(videoId);
    if (accountId != null && StorageService.instance._initialized) {
      await StorageService.instance._downloadsBox.delete(videoId);
    }
  }

  // ---------------------------------------------------------------------------
  // Liked Songs
  // ---------------------------------------------------------------------------

  List<TrackModel> getLikedTracks() {
    return _likedBox.values
        .whereType<Map<dynamic, dynamic>>()
        .map(TrackModel.fromMap)
        .where((track) =>
            track.hasRemoteAudio || track.hasYouTubeId || track.hasLocalAudio ||
            track.backendId != null || track.audiusId != null)
        .toList();
  }

  bool isLiked(String videoId) => _likedBox.containsKey(videoId);

  Future<void> saveLikedTrack(TrackModel track) async {
    await _likedBox.put(track.videoId, track.toMap());
  }

  Future<void> toggleLike(TrackModel track) async {
    if (isLiked(track.videoId)) {
      await _likedBox.delete(track.videoId);
    } else {
      await _likedBox.put(track.videoId, track.toMap());
    }
  }

  // ---------------------------------------------------------------------------
  // Playlists
  // ---------------------------------------------------------------------------

  List<PlaylistModel> getPlaylists() {
    return _playlistsBox.values
        .whereType<Map<dynamic, dynamic>>()
        .map(PlaylistModel.fromMap)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<void> savePlaylist(PlaylistModel playlist) async {
    await _playlistsBox.put(playlist.id, playlist.toMap());
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _playlistsBox.delete(playlistId);
  }

  // ---------------------------------------------------------------------------
  // Search History
  // ---------------------------------------------------------------------------

  List<String> getSearchHistory() {
    return _searchHistoryBox.values
        .whereType<String>()
        .toList()
        .reversed
        .toList();
  }

  Future<void> addSearchQuery(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return;

    final existingKey = _searchHistoryBox.keys.firstWhere(
      (k) => _searchHistoryBox.get(k) == normalized,
      orElse: () => null,
    );
    if (existingKey != null) {
      await _searchHistoryBox.delete(existingKey);
    }
    await _searchHistoryBox.add(normalized);

    // Keep last 15 queries
    while (_searchHistoryBox.length > 15) {
      await _searchHistoryBox.deleteAt(0);
    }
  }

  Future<void> clearSearchHistory() async {
    await _searchHistoryBox.clear();
  }
}
