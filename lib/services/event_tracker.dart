import 'dart:async';
import 'dart:math';

import '../models/track_model.dart';
import 'qube_catalog_service.dart';
import 'storage_service.dart';

enum SkipReason {
  user,
  streamError('stream_error'),
  interruption,
  buffering;

  const SkipReason([String? wire]) : _wire = wire;
  final String? _wire;
  String get wireValue => _wire ?? name;
}

/// Phase 00 versioned (`v1`) listening event tracker for Flutter.
///
/// Matches the backend `POST /api/events` contract:
/// - Idempotent `event_id` so retries never duplicate events.
/// - Listener identity is derived from auth on the server (never sent in body).
/// - Strict opt-in/opt-out consent check: stops collection immediately when off.
/// - Failed streams, interruptions, and buffering NEVER count as user skips.
class EventTracker {
  EventTracker({
    required StorageService storage,
    required QubeCatalogService catalog,
  })  : _storage = storage,
        _catalog = catalog,
        _sessionId = _generateId('sess');

  static const String schemaVersion = 'v1';
  static const String modelVersion = 'v1';
  static const int maxBufferedEvents = 200;

  final StorageService _storage;
  final QubeCatalogService _catalog;
  final String _sessionId;
  final List<Map<String, dynamic>> _pendingBuffer = [];

  static final Random _random = Random();

  static String _generateId(String prefix) {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = _random.nextInt(1 << 30).toRadixString(36);
    return '${prefix}_${ts}_$rand';
  }

  bool get consentEnabled => _storage.analyticsConsent;
  bool get _accountMatches => _storage.accountId == _catalog.account.value;

  Future<void> setConsent(bool enabled) async {
    await _storage.saveAnalyticsConsent(enabled);
    if (!enabled) {
      _pendingBuffer.clear();
      if (_catalog.signedIn && _accountMatches) {
        unawaited(_catalog.deleteEvents().catchError((Object _) {}));
      }
    }
  }

  void clearBuffer() => _pendingBuffer.clear();

  /// Builds a versioned v1 event payload adhering to the shared client contract.
  Map<String, dynamic> buildPayload({
    required TrackModel track,
    required String event,
    Duration? duration,
    Duration? played,
    bool? liked,
    SkipReason? skipReason,
    String source = 'player',
    String? impressionId,
    int? queuePosition,
    String? language,
  }) {
    final durationMs = duration?.inMilliseconds ?? track.duration.inMilliseconds;
    final playedMs = played?.inMilliseconds ?? 0;
    final ratio = durationMs > 0
        ? (playedMs / durationMs).clamp(0.0, 1.0).toDouble()
        : 0.0;

    final isNonSkipFailure = event == 'stream_error' ||
        event == 'interruption' ||
        event == 'buffering' ||
        skipReason == SkipReason.streamError ||
        skipReason == SkipReason.interruption ||
        skipReason == SkipReason.buffering;

    return <String, dynamic>{
      'schema_version': schemaVersion,
      'event_id': _generateId('evt'),
      'session_id': _sessionId,
      'track_id': track.videoId,
      'event': event,
      'duration_ms': durationMs > 0 ? durationMs : null,
      'played_ms': playedMs >= 0 ? playedMs : 0,
      'completion_ratio': ratio,
      'liked': liked,
      'skipped': isNonSkipFailure ? false : event == 'skip',
      'skip_reason': skipReason?.wireValue,
      'source': source,
      'impression_id': impressionId,
      'queue_position': queuePosition,
      'device': 'mobile',
      'local_hour': DateTime.now().hour,
      'language': language,
      'model_version': modelVersion,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
  }

  Future<void> track({
    required TrackModel track,
    required String event,
    Duration? duration,
    Duration? played,
    bool? liked,
    SkipReason? skipReason,
    String source = 'player',
    String? impressionId,
    int? queuePosition,
    String? language,
  }) async {
    // Opt-out immediately stops all event collection.
    if (!consentEnabled || !_accountMatches) return;

    final payload = buildPayload(
      track: track,
      event: event,
      duration: duration,
      played: played,
      liked: liked,
      skipReason: skipReason,
      source: source,
      impressionId: impressionId,
      queuePosition: queuePosition,
      language: language,
    );

    if (_catalog.configured && _catalog.signedIn) {
      try {
        await _catalog.sendEvent(payload);
        await _flushPending();
      } catch (_) {
        _enqueue(payload);
      }
    } else {
      _enqueue(payload);
    }
  }

  void _enqueue(Map<String, dynamic> payload) {
    _pendingBuffer.add(payload);
    while (_pendingBuffer.length > maxBufferedEvents) {
      _pendingBuffer.removeAt(0);
    }
  }

  Future<void> _flushPending() async {
    if (_pendingBuffer.isEmpty || !_catalog.configured || !_catalog.signedIn || !_accountMatches) {
      return;
    }
    final batch = List<Map<String, dynamic>>.from(_pendingBuffer);
    _pendingBuffer.clear();
    for (final payload in batch) {
      if (!_accountMatches || !consentEnabled) break;
      try {
        await _catalog.sendEvent(payload);
      } catch (_) {
        _enqueue(payload);
        break;
      }
    }
  }
}
