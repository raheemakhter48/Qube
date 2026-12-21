import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../library/liked_songs_screen.dart';
import '../settings/settings_screen.dart';
import '../widgets/track_tile.dart';

final _recentTracksProvider = StreamProvider.autoDispose<List<TrackModel>>(
  (ref) => ref.watch(storageServiceProvider).watchRecentlyPlayed(),
);
final _trendingTracksProvider = FutureProvider.autoDispose<List<TrackModel>>((ref) {
  final catalog = ref.watch(youtubeServiceProvider).catalog;
  return catalog.configured ? catalog.trending() : catalog.audiusTrending();
});

final _quickPicksProvider = FutureProvider.autoDispose<List<TrackModel>>((ref) async {
  final liked = ref.watch(libraryProvider.select((state) => state.likedTracks));
  final playlists =
      ref.watch(libraryProvider.select((state) => state.playlists));
  final recent = ref.watch(storageServiceProvider).getRecentlyPlayed();
  final service = ref.watch(youtubeServiceProvider);
  final recommender = ref.watch(recommendationServiceProvider);
  final eligiblePlaylistTracks = playlists
      .expand((p) => p.tracks)
      .where((t) => !t.isLive && (t.hasRemoteAudio || t.hasLocalAudio))
      .toList();
  final seed = recommender.resolveSeed(
    recent: recent,
    liked: liked,
    playlistTracks: eligiblePlaylistTracks,
  );
  final knownIds = {
    ...liked,
    ...recent,
    ...eligiblePlaylistTracks,
  }.map((track) => track.videoId).toSet();

  if (service.catalog.configured) {
    final recommendations = await service.catalog.home(seed);
    final ranked = recommender.rankCandidates(
      recommendations,
      liked: liked,
      recent: recent,
      excludeIds: knownIds,
      limit: 12,
    );
    if (ranked.isNotEmpty) return ranked;
  }

  final tracks = await service.searchTracks(
    seed,
    limit: 25,
    musicOnly: true,
  );
  final ranked = recommender.rankCandidates(
    tracks,
    liked: liked,
    recent: recent,
    excludeIds: knownIds,
    limit: 12,
  );
  if (ranked.isNotEmpty) return ranked;

  final fallback =
      await service.searchTracks('Punjabi hits', limit: 15, musicOnly: true);
  return recommender.rankCandidates(
    fallback,
    liked: liked,
    recent: recent,
    limit: 12,
  );
});

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, required this.onSearch});

  final ValueChanged<String> onSearch;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (mounted && !ref.read(libraryProvider).offlineMode) {
        ref.invalidate(_quickPicksProvider);
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  @override
  Widget build(BuildContext context) {
    final offlineMode =
        ref.watch(libraryProvider.select((state) => state.offlineMode));
    final downloads =
        ref.watch(downloadProvider.select((state) => state.downloads));
    final picks = offlineMode
        ? AsyncData(downloads)
        : ref.watch(_quickPicksProvider);
    final tracks = picks.valueOrNull ?? downloads;
    final recent = ref.watch(_recentTracksProvider).valueOrNull ?? const <TrackModel>[];
    final localIds = downloads.map((track) => track.videoId).toSet();
    final playableRecent = offlineMode
        ? recent.where((track) => localIds.contains(track.videoId)).toList()
        : recent;
    final trending = offlineMode ? const <TrackModel>[] :
        (ref.watch(_trendingTracksProvider).valueOrNull ?? const <TrackModel>[]);

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // Header: Greeting + Offline Chip + Profile Avatar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _getGreeting(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                    // Offline Mode Pill Badge
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => ref
                          .read(libraryProvider.notifier)
                          .toggleOfflineMode(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: offlineMode
                              ? AppTheme.accent
                              : AppTheme.surfaceCard,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color:
                                offlineMode ? AppTheme.accent : Colors.white12,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: offlineMode
                                    ? Colors.black
                                    : AppTheme.accent,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              offlineMode ? 'Offline Mode' : 'Online',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: offlineMode
                                    ? Colors.black
                                    : AppTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => SettingsScreen.open(context),
                    ),
                  ],
                ),
              ),
            ),

            // 2x3 Quick Grid Cards
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  childAspectRatio: 3.1,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  children: [
                    _buildQuickTile(
                      title: 'Liked Songs',
                      icon: Icons.favorite_rounded,
                      iconColor: AppTheme.accent,
                      onTap: () => LikedSongsScreen.open(context),
                    ),
                    _buildQuickTile(
                      title: 'Downloads',
                      icon: Icons.download_rounded,
                      iconColor: AppTheme.accent,
                      onTap: downloads.isEmpty
                          ? null
                          : () => ref
                              .read(playerStateProvider.notifier)
                              .playQueue(downloads),
                    ),
                    _buildQuickTile(
                      title: 'Midnight Drive',
                      icon: Icons.directions_car_rounded,
                      iconColor: Colors.deepOrangeAccent,
                      onTap: offlineMode
                          ? null
                          : () => widget.onSearch('night drive music'),
                    ),
                    _buildQuickTile(
                      title: 'Cardio Pulse',
                      icon: Icons.bolt_rounded,
                      iconColor: Colors.redAccent,
                      onTap:
                          offlineMode ? null : () => widget.onSearch('workout music'),
                    ),
                    _buildQuickTile(
                      title: 'Deep Focus',
                      icon: Icons.center_focus_strong_rounded,
                      iconColor: Colors.amberAccent,
                      onTap: offlineMode
                          ? null
                          : () => widget.onSearch('deep focus music'),
                    ),
                    _buildQuickTile(
                      title: 'Neon Synth',
                      icon: Icons.graphic_eq_rounded,
                      iconColor: Colors.cyanAccent,
                      onTap: offlineMode
                          ? null
                          : () => widget.onSearch('synthwave music'),
                    ),
                  ],
                ),
              ),
            ),

            // Section: Quick Picks
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          offlineMode ? 'Ready to play offline' : 'For you',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.3,
                          ),
                        ),
                        TextButton(
                          onPressed: tracks.isEmpty
                              ? null
                              : () => ref
                                  .read(playerStateProvider.notifier)
                                  .playQueue(tracks),
                          child: const Text('Play all'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Track List for Quick Picks
            picks.when(
              skipLoadingOnReload: true,
              data: (tracks) => tracks.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(offlineMode
                            ? 'Download songs to listen offline.'
                            : 'Find music in Search.'),
                      ),
                    )
                  : SliverToBoxAdapter(child: _songCards(tracks)),
              loading: () => const SliverToBoxAdapter(
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, stack) => SliverToBoxAdapter(
                child: Column(
                  children: [
                    TextButton(
                      onPressed: () => ref.invalidate(_quickPicksProvider),
                      child: const Text('Retry suggestions'),
                    ),
                    if (downloads.isNotEmpty) _songCards(downloads),
                  ],
                ),
              ),
            ),
            if (playableRecent.isNotEmpty) _trackShelf('Recently played', playableRecent),
            if (trending.isNotEmpty) _trackShelf('Trending on Audius', trending),

            const SliverPadding(padding: EdgeInsets.only(bottom: 30)),
          ],
        ),
      ),
    );
  }

  Widget _trackShelf(String title, List<TrackModel> tracks) {
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Text(title, style: const TextStyle(
              fontSize: 20, fontWeight: FontWeight.w800,
            )),
          ),
          _songCards(tracks),
        ],
      ),
    );
  }

  Widget _songCards(List<TrackModel> tracks) {
    const cardWidth = 124.0;
    return SizedBox(
      height: 188,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: tracks.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final track = tracks[index];
          return SizedBox(
            width: cardWidth,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => ref.read(playerStateProvider.notifier)
                  .playQueue(tracks, initialIndex: index),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackArtwork(track: track, size: cardWidth, borderRadius: 12),
                  const SizedBox(height: 8),
                  Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildQuickTile({
    required String title,
    required IconData icon,
    required Color iconColor,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Container(
              width: 44,
              height: double.infinity,
              color: AppTheme.surfaceElevated,
              child: Icon(icon, color: iconColor, size: 22),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
