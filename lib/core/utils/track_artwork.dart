import '../../models/track_model.dart';

Iterable<Uri> trackArtworkUris(TrackModel track) sync* {
  final primary = Uri.tryParse(track.thumbnailUrl.trim());
  if (primary != null &&
      (primary.scheme == 'https' || primary.scheme == 'http') &&
      primary.host.isNotEmpty &&
      primary.userInfo.isEmpty) {
    yield primary;
    if (primary.host.endsWith('.saavncdn.com') &&
        primary.path.endsWith('-500x500.jpg')) {
      yield primary.replace(
        path: primary.path.replaceFirst('-500x500.jpg', '-150x150.jpg'),
      );
    }
  }
  if (track.hasYouTubeId) {
    final fallback = Uri.https('i.ytimg.com', '/vi/${track.videoId}/hqdefault.jpg');
    if (primary != fallback) yield fallback;
  }
}
