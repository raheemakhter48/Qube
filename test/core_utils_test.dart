import 'package:flutter_test/flutter_test.dart';

import 'package:music_app/core/utils/duration_formatter.dart';
import 'package:music_app/core/utils/lrc_parser.dart';
import 'package:music_app/models/playlist_model.dart';
import 'package:music_app/models/track_model.dart';

void main() {
  group('formatDuration', () {
    test('formats null and negative durations as 0:00', () {
      expect(formatDuration(null), '0:00');
      expect(formatDuration(const Duration(seconds: -5)), '0:00');
    });

    test('formats mm:ss and hh:mm:ss', () {
      expect(formatDuration(const Duration(minutes: 3, seconds: 7)), '3:07');
      expect(
        formatDuration(const Duration(hours: 1, minutes: 4, seconds: 9)),
        '1:04:09',
      );
    });
  });

  group('LrcParser', () {
    test('parses timestamps and resolves active line index', () {
      const lrc = '''
[00:12.50]First line
[00:25.00]Second line
[01:02.100]Third line
''';
      final lines = LrcParser.parse(lrc);
      expect(lines.length, 3);
      expect(lines[0].text, 'First line');
      expect(lines[1].timestamp, const Duration(seconds: 25));
      expect(
        LrcParser.activeIndexForPosition(lines, const Duration(seconds: 10)),
        -1,
      );
      expect(
        LrcParser.activeIndexForPosition(lines, const Duration(seconds: 26)),
        1,
      );
      expect(
        LrcParser.activeIndexForPosition(lines, const Duration(minutes: 2)),
        2,
      );
    });
  });

  group('Models', () {
    test('TrackModel round-trips without persisting stream URLs', () {
      const track = TrackModel(
        videoId: 'dQw4w9WgXcQ',
        title: 'Test Track',
        artist: 'Test Artist',
        thumbnailUrl: 'https://example.com/thumb.jpg',
        durationSeconds: 213,
      );
      final map = track.toMap();
      expect(map.containsKey('streamUrl'), isFalse);
      final restored = TrackModel.fromMap(map);
      expect(restored.videoId, track.videoId);
      expect(restored.title, track.title);
      expect(restored.durationSeconds, 213);
    });

    test('PlaylistModel round-trips tracks', () {
      final playlist = PlaylistModel(
        id: 'p1',
        name: 'Roadtrip',
        tracks: const [
          TrackModel(
            videoId: 'abc123',
            title: 'Song A',
            artist: 'Artist A',
            thumbnailUrl: '',
            durationSeconds: 180,
          ),
        ],
        createdAt: DateTime(2026, 1, 1),
      );
      final restored = PlaylistModel.fromMap(playlist.toMap());
      expect(restored.id, 'p1');
      expect(restored.name, 'Roadtrip');
      expect(restored.tracks.length, 1);
      expect(restored.tracks.first.videoId, 'abc123');
    });

    test('Live tracks stay live and older saved songs still load', () {
      const live = TrackModel(
        videoId: 'dQw4w9WgXcQ',
        title: 'Live stream',
        artist: 'Artist',
        thumbnailUrl: '',
        durationSeconds: 0,
        isLive: true,
      );
      expect(live.hasYouTubeId, isTrue);
      expect(TrackModel.fromMap(live.toMap()).isLive, isTrue);
      final oldData = live.toMap()..remove('isLive');
      expect(TrackModel.fromMap(oldData).isLive, isFalse);
      expect(live.copyWith(videoId: 'midnight').hasYouTubeId, isFalse);
    });
  });
}
