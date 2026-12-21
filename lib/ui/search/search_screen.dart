import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/saavn_service.dart';
import '../../services/youtube_service.dart';
import '../library/artist_songs_screen.dart';
import '../library/playlist_detail_screen.dart';
import '../player/video_screen.dart';
import '../widgets/track_tile.dart';

enum _SearchFilterPill { songs, artists, audius, videos, playlists, downloads }

/// Debounced YouTube + Offline search screen matching Screenshot 3 with Cast icon,
/// filter pills, and a 2-column Moods & Genres grid with angled artwork cards.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<TrackModel> _results = const [];
  List<SaavnArtist> _artistResults = const [];
  Future<YoutubeSearchPage?> Function()? _nextPage;
  bool _loadingMore = false;
  bool _loading = false;
  int _searchRequest = 0;
  String? _error;
  _SearchFilterPill _filter = _SearchFilterPill.songs;

  @override
  void initState() {
    super.initState();
    final initialQuery = widget.initialQuery;
    if (initialQuery != null) {
      _controller.text = initialQuery;
      _onQueryChanged(initialQuery);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    ++_searchRequest;
    setState(() {
      _results = const [];
      _artistResults = const [];
      _nextPage = null;
      _loadingMore = false;
      _error = null;
      _loading = value.trim().isNotEmpty &&
          !_localSearch(ref.read(libraryProvider).offlineMode);
    });
    if (_loading) {
      _debounce =
          Timer(AppConstants.searchDebounce, () => _performSearch(value));
    }
  }

  bool _localSearch(bool offlineMode) =>
      offlineMode ||
      _filter == _SearchFilterPill.downloads ||
      _filter == _SearchFilterPill.playlists;

  Future<void> _performSearch(String query, {bool saveHistory = false}) async {
    _debounce?.cancel();
    final request = ++_searchRequest;
    final trimmed = query.trim();
    final offlineMode = ref.read(libraryProvider).offlineMode;
    final filter = _filter;
    final online = trimmed.isNotEmpty && !_localSearch(offlineMode);
    setState(() {
      _loading = online;
      _error = null;
      _results = const [];
      _artistResults = const [];
      _nextPage = null;
      _loadingMore = false;
    });

    if (saveHistory && trimmed.isNotEmpty) {
      unawaited(ref.read(libraryProvider.notifier).addSearchQuery(trimmed));
    }
    if (!online) return;

    try {
      if (filter == _SearchFilterPill.artists) {
        final artists =
            await ref.read(youtubeServiceProvider).saavn.searchArtists(trimmed);
        if (!mounted || request != _searchRequest) return;
        setState(() {
          _artistResults = artists;
          _loading = false;
        });
        return;
      }
      final page = await ref.read(youtubeServiceProvider).searchPage(
            trimmed,
            includeLive: filter == _SearchFilterPill.videos,
            musicOnly: filter == _SearchFilterPill.songs,
            audiusOnly: filter == _SearchFilterPill.audius,
          );
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _results = page.tracks;
        _nextPage = page.nextPage;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _loading = false;
        _error = switch (filter) {
          _SearchFilterPill.videos => 'Could not search YouTube. Try again.',
          _SearchFilterPill.audius => 'Could not search Audius. Try again.',
          _ => 'Song search is unavailable. Try again or switch to Audius.',
        };
      });
    }
  }

  Future<void> _loadMore() async {
    final nextPage = _nextPage;
    if (nextPage == null || _loadingMore) return;
    final request = _searchRequest;
    setState(() => _loadingMore = true);
    try {
      final page = await nextPage();
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _results = {..._results, ...?page?.tracks}.toList();
        _nextPage = page?.nextPage;
      });
    } catch (_) {
      if (mounted && request == _searchRequest) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not load more results. Try again.')),
        );
      }
    } finally {
      if (mounted && request == _searchRequest) {
        setState(() => _loadingMore = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    ref.listen(libraryProvider.select((state) => state.offlineMode), (_, __) {
      _performSearch(_controller.text);
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Search Input Bar with Mic icon
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _controller,
              onChanged: _onQueryChanged,
              onSubmitted: (val) => _performSearch(val, saveHistory: true),
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Songs, videos, or YouTube links',
                hintStyle: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 15,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: AppTheme.textSecondary,
                ),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
                        },
                      ),
                filled: true,
                fillColor: AppTheme.surfaceCard,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // Filter Pills Row (All, Songs, Videos, Playlists, Downloads)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _buildFilterPill('Songs', _SearchFilterPill.songs),
                const SizedBox(width: 8),
                _buildFilterPill('Artists', _SearchFilterPill.artists),
                const SizedBox(width: 8),
                _buildFilterPill('Audius', _SearchFilterPill.audius),
                const SizedBox(width: 8),
                _buildFilterPill('Videos', _SearchFilterPill.videos),
                const SizedBox(width: 8),
                _buildFilterPill('My Playlists', _SearchFilterPill.playlists),
                const SizedBox(width: 8),
                _buildFilterPill('Downloads', _SearchFilterPill.downloads),
              ],
            ),
          ),

          const SizedBox(height: 12),

          Expanded(child: _buildBody(library)),
        ],
      ),
    );
  }

  Widget _buildFilterPill(String label, _SearchFilterPill filter) {
    final isSelected = _filter == filter;
    return GestureDetector(
      onTap: () {
        setState(() => _filter = filter);
        _performSearch(_controller.text);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isSelected ? Colors.black : AppTheme.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildBody(LibraryState library) {
    final history = library.searchHistory;
    final query = _controller.text.trim().toLowerCase();
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.accent),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              TextButton(
                onPressed: () => _performSearch(_controller.text),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    // If search text is EMPTY -> Show Moods & Genres Grid + Search History
    if (query.isEmpty &&
        _filter != _SearchFilterPill.playlists &&
        _filter != _SearchFilterPill.downloads) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        children: [
          if (history.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Recent Searches',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: AppTheme.textPrimary,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      ref.read(libraryProvider.notifier).clearSearchHistory(),
                  child: const Text(
                    'Clear',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: history
                  .map(
                    (q) => ActionChip(
                      label: Text(q),
                      backgroundColor: AppTheme.surfaceCard,
                      labelStyle: const TextStyle(color: AppTheme.textPrimary),
                      onPressed: () {
                        _controller.text = q;
                        _performSearch(q, saveHistory: true);
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),
          ],

          // Moods & Genres Section
          const Text(
            'Moods & Genres',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 14),

          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.6,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            children: [
              _buildGenreCard(
                title: 'Workout',
                color: const Color(0xFFFF003C),
                query: 'workout high energy',
              ),
              _buildGenreCard(
                title: 'Late Night\nLo-Fi',
                color: const Color(0xFF7B2CBF),
                query: 'lofi chill beats',
              ),
              _buildGenreCard(
                title: 'Chill',
                color: const Color(0xFF0096C7),
                query: 'chill synthwave',
              ),
              _buildGenreCard(
                title: 'Pop',
                color: const Color(0xFFF77F00),
                query: 'top pop hits',
              ),
              _buildGenreCard(
                title: 'Focus',
                color: const Color(0xFF005F73),
                query: 'ambient focus study',
              ),
              _buildGenreCard(
                title: 'Electronic',
                color: const Color(0xFF2B2D42),
                query: 'electronic techno EDM',
              ),
            ],
          ),
          const SizedBox(height: 30),
        ],
      );
    }

    if (_filter == _SearchFilterPill.playlists) {
      final playlists = library.playlists
          .where((playlist) => playlist.name.toLowerCase().contains(query))
          .toList();
      if (playlists.isEmpty) {
        return const Center(child: Text('No matching playlists.'));
      }
      return ListView(
        children: [
          for (final playlist in playlists)
            ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: Text(playlist.name),
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => PlaylistDetailScreen(playlistId: playlist.id),
              )),
            ),
        ],
      );
    }

    if (_filter == _SearchFilterPill.artists && !library.offlineMode) {
      if (_artistResults.isEmpty) {
        return const Center(child: Text('No matching artists found.'));
      }
      return ListView.builder(
        itemCount: _artistResults.length,
        itemBuilder: (context, index) {
          final artist = _artistResults[index];
          return ListTile(
            leading: CircleAvatar(
              radius: 24,
              backgroundColor: AppTheme.surfaceCard,
              backgroundImage: artist.imageUrl.isNotEmpty
                  ? CachedNetworkImageProvider(artist.imageUrl)
                  : null,
              child: artist.imageUrl.isEmpty
                  ? const Icon(Icons.person_rounded,
                      color: AppTheme.textSecondary)
                  : null,
            ),
            title: Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              'Artist',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => ArtistSongsScreen(
                  artistId: artist.id,
                  name: artist.name,
                  imageUrl: artist.imageUrl,
                ),
              ),
            ),
          );
        },
      );
    }

    if (library.offlineMode && _filter == _SearchFilterPill.videos) {
      return const Center(
          child: Text('Turn off Offline Mode to search for videos.'));
    }
    final local = _localSearch(library.offlineMode);
    final tracks = local
        ? ref
            .watch(downloadProvider)
            .downloads
            .where((track) =>
                track.title.toLowerCase().contains(query) ||
                track.artist.toLowerCase().contains(query))
            .toList()
        : _results;
    final canLoadMore = !local && _nextPage != null;
    if (tracks.isEmpty && !canLoadMore) {
      return Center(
        child: Text(
            local ? 'No matching downloads.' : 'No matching tracks found.'),
      );
    }

    return ListView.builder(
      itemCount: tracks.length + (canLoadMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == tracks.length) {
          return Center(
            child: _loadingMore
                ? const CircularProgressIndicator()
                : TextButton(
                    onPressed: _loadMore,
                    child: const Text('Load more results'),
                  ),
          );
        }
        final track = tracks[index];
        return TrackTile(
          track: track,
          onTap: () {
            unawaited(ref
                .read(libraryProvider.notifier)
                .addSearchQuery(_controller.text.trim()));
            if (_filter == _SearchFilterPill.videos || track.isLive) {
              unawaited(VideoScreen.open(context, ref, track));
            } else {
              unawaited(ref
                  .read(playerStateProvider.notifier)
                  .playQueue([track]));
            }
          },
        );
      },
    );
  }

  Widget _buildGenreCard({
    required String title,
    required Color color,
    required String query,
  }) {
    return InkWell(
      onTap: () {
        _controller.text = query;
        _performSearch(query, saveHistory: true);
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  height: 1.15,
                ),
              ),
            ),
            // Slanted cover artwork at bottom right
            Positioned(
              bottom: -10,
              right: -10,
              child: Transform.rotate(
                angle: 20 * math.pi / 180,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black38,
                        blurRadius: 6,
                        offset: Offset(-2, 2),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.music_note_rounded,
                    color: Colors.white60,
                    size: 36,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
