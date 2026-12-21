import 'package:flutter_test/flutter_test.dart';

import 'package:music_app/models/track_model.dart';
import 'package:music_app/services/saavn_match_service.dart';

void main() {
  group('SaavnMatchService', () {
    test('prefers exact ISRC match over metadata differences', () {
      const target = TrackModel(
        videoId: 'dQw4w9WgXcQ',
        title: 'Never Gonna Give You Up',
        artist: 'Rick Astley',
        thumbnailUrl: '',
        durationSeconds: 213,
        isrc: 'GBARL8700052',
      );
      const exactIsrc = TrackModel(
        videoId: 'jiosaavn:101',
        title: 'Never Gonna Give You Up',
        artist: 'Rick Astley',
        thumbnailUrl: '',
        durationSeconds: 215,
        isrc: 'GBARL8700052',
      );
      const wrongIsrc = TrackModel(
        videoId: 'jiosaavn:102',
        title: 'Never Gonna Give You Up',
        artist: 'Rick Astley',
        thumbnailUrl: '',
        durationSeconds: 213,
        isrc: 'USRC11111111',
      );

      final result = SaavnMatchService.evaluate(target, [wrongIsrc, exactIsrc]);
      expect(result.status, MatchStatus.matched);
      expect(result.matchedTrack?.saavnId, '101');
    });

    test('rejects live, remix, and cover versions when matching studio track', () {
      const studioTarget = TrackModel(
        videoId: 'abc123def45',
        title: 'Pasoori',
        artist: 'Ali Sethi, Shae Gill',
        thumbnailUrl: '',
        durationSeconds: 224,
      );
      const liveCandidate = TrackModel(
        videoId: 'jiosaavn:201',
        title: 'Pasoori (Live)',
        artist: 'Ali Sethi, Shae Gill',
        thumbnailUrl: '',
        durationSeconds: 224,
      );
      const remixCandidate = TrackModel(
        videoId: 'jiosaavn:202',
        title: 'Pasoori [Remix]',
        artist: 'Ali Sethi, Shae Gill',
        thumbnailUrl: '',
        durationSeconds: 224,
      );
      const coverCandidate = TrackModel(
        videoId: 'jiosaavn:203',
        title: 'Pasoori - Cover',
        artist: 'Ali Sethi, Shae Gill',
        thumbnailUrl: '',
        durationSeconds: 224,
      );

      final result = SaavnMatchService.evaluate(
        studioTarget,
        [liveCandidate, remixCandidate, coverCandidate],
      );
      expect(result.status, MatchStatus.unavailable);
      expect(result.matchedTrack, isNull);
    });

    test('marks close competing candidates as ambiguous for manual selection', () {
      const target = TrackModel(
        videoId: 'xyz987uvw65',
        title: 'Kesariya',
        artist: 'Arijit Singh',
        thumbnailUrl: '',
        durationSeconds: 268,
      );
      const cand1 = TrackModel(
        videoId: 'jiosaavn:301',
        title: 'Kesariya',
        artist: 'Arijit Singh',
        thumbnailUrl: '',
        durationSeconds: 268,
        album: 'Brahmastra',
      );
      const cand2 = TrackModel(
        videoId: 'jiosaavn:302',
        title: 'Kesariya',
        artist: 'Arijit Singh',
        thumbnailUrl: '',
        durationSeconds: 268,
        album: 'Brahmastra (Hindi)',
      );

      final result = SaavnMatchService.evaluate(target, [cand1, cand2]);
      expect(result.status, MatchStatus.ambiguous);
      expect(result.matchedTrack, isNull);
      expect(result.candidates.length, 2);
    });
  });

  group('TrackModel Phase 2 persistence', () {
    test('persists matchedSaavnId and matchStatus independently of videoId', () {
      const track = TrackModel(
        videoId: 'dQw4w9WgXcQ',
        title: 'Song',
        artist: 'Artist',
        thumbnailUrl: '',
        durationSeconds: 200,
        matchedSaavnId: 's999',
        matchStatus: MatchStatus.matched,
        album: 'Album X',
        releaseYear: 2024,
        isrc: 'IN1234567890',
      );

      expect(track.saavnId, 's999');
      expect(track.hasYouTubeId, isTrue);

      final restored = TrackModel.fromMap(track.toMap());
      expect(restored.videoId, 'dQw4w9WgXcQ');
      expect(restored.matchedSaavnId, 's999');
      expect(restored.saavnId, 's999');
      expect(restored.matchStatus, MatchStatus.matched);
      expect(restored.album, 'Album X');
      expect(restored.releaseYear, 2024);
      expect(restored.isrc, 'IN1234567890');
    });
  });
}
