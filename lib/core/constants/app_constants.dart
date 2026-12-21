/// Application-wide constants for Hive boxes, APIs, and storage folders.
class AppConstants {
  AppConstants._();

  // Hive box names
  static const String downloadsBox = 'downloads_box';
  static const String playlistsBox = 'playlists_box';
  static const String likedBox = 'liked_box';
  static const String searchHistoryBox = 'search_history_box';
  static const String settingsBox = 'settings_box';

  // LRCLIB API
  static const String lrclibBaseUrl = 'https://lrclib.net/api';

  // Private app storage subdirectories (inside getApplicationDocumentsDirectory)
  static const String audioSubdir = 'offline_audio';
  static const String coversSubdir = 'offline_covers';

  // Search debounce duration
  static const Duration searchDebounce = Duration(milliseconds: 400);

  // AudioService notification channel
  static const String notificationChannelId = 'com.pulseplay.music.audio';
  static const String notificationChannelName = 'Music Playback';
}
