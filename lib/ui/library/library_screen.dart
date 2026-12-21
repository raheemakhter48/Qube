import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../widgets/track_tile.dart';
import '../settings/cloud_library_screen.dart';
import 'imported_likes_screen.dart';
import 'liked_songs_screen.dart';
import 'playlist_detail_screen.dart';
import 'playlist_import_screen.dart';

enum _LibraryTab { downloads, imported, matching, playlists, artists }

/// Library screen matching Screenshot 4 with filter pills, offline storage info bar,
/// track list with quality badges, and green Floating Shuffle Play button.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({this.active = true, super.key});

  final bool active;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  String? _query;
  _LibraryTab _selectedTab = _LibraryTab.downloads;

  @override
  Widget build(BuildContext context) {
    final downloads =
        ref.watch(downloadProvider.select((state) => state.downloads));
    final library = ref.watch(libraryProvider);
    final query = _query?.trim().toLowerCase() ?? '';
    final matchingDownloads =
        downloads.where((track) => _matchesTrack(track, query)).toList();
    final matchingLibrary = library.copyWith(
      likedTracks: library.likedTracks
          .where((track) => _matchesTrack(track, query))
          .toList(),
      playlists: library.playlists
          .where((playlist) => playlist.name.toLowerCase().contains(query))
          .toList(),
    );
    final shuffleTracks = switch (_selectedTab) {
      _LibraryTab.downloads => matchingDownloads,
      _LibraryTab.artists => _artists(matchingDownloads, matchingLibrary),
      _LibraryTab.playlists => <TrackModel>[],
      _LibraryTab.imported => <TrackModel>[],
      _LibraryTab.matching => <TrackModel>[],
    };

    return Scaffold(
      appBar: AppBar(
        title: _query == null
            ? const Text('Your Library')
            : TextField(
                autofocus: true,
                decoration:
                    const InputDecoration(hintText: 'Search your library'),
                onChanged: (value) => setState(() => _query = value),
              ),
        actions: [
          IconButton(
            tooltip: 'Cloud library',
            icon: const Icon(Icons.cloud_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const CloudLibraryScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Import YouTube Music playlist',
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: () async {
              final id = await Navigator.of(context).push<String>(
                MaterialPageRoute(builder: (_) => const PlaylistImportScreen()),
              );
              if (!context.mounted || id == null) return;
              setState(() {
                _query = null;
                _selectedTab = _LibraryTab.playlists;
              });
              Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlistId: id)),
              );
            },
          ),
          IconButton(
            icon: Icon(
                _query == null ? Icons.search_rounded : Icons.close_rounded),
            tooltip: _query == null ? 'Search library' : 'Close library search',
            onPressed: () =>
                setState(() => _query = _query == null ? '' : null),
          ),
          IconButton(
            icon: const Icon(Icons.add_rounded, color: AppTheme.textPrimary),
            tooltip: 'Create Playlist',
            onPressed: () => _showCreatePlaylistDialog(context, ref),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Filter Pills: Downloads, Playlists, Artists, Albums
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    _buildFilterPill('Downloads', _LibraryTab.downloads),
                    const SizedBox(width: 8),
                    _buildFilterPill('Imported', _LibraryTab.imported),
                    const SizedBox(width: 8),
                    _buildFilterPill('Matching', _LibraryTab.matching),
                    const SizedBox(width: 8),
                    _buildFilterPill('Playlists', _LibraryTab.playlists),
                    const SizedBox(width: 8),
                    _buildFilterPill('Artists', _LibraryTab.artists),
                    const SizedBox(width: 8),
                    ActionChip(
                      label: const Text('Liked Songs'),
                      onPressed: () => LikedSongsScreen.open(context),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              // Dynamic Body based on selected pill
              Expanded(
                child: _buildTabBody(matchingDownloads, matchingLibrary),
              ),
            ],
          ),

          // Floating "Shuffle Play" Green Pill Button at Bottom Right
          if (shuffleTracks.isNotEmpty)
            Positioned(
              right: 16,
              bottom: 24,
              child: Material(
                color: AppTheme.accent,
                borderRadius: BorderRadius.circular(28),
                elevation: 8,
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: () => ref
                      .read(playerStateProvider.notifier)
                      .playQueue(shuffleTracks, shuffle: true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shuffle_rounded,
                          color: Colors.black,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Shuffle Play',
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterPill(String label, _LibraryTab tab) {
    final isSelected = _selectedTab == tab;
    return GestureDetector(
      onTap: () => setState(() => _selectedTab = tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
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

  Widget _buildTabBody(List<TrackModel> downloads, LibraryState library) {
    switch (_selectedTab) {
      case _LibraryTab.downloads:
        return _buildDownloadsView(downloads);
      case _LibraryTab.imported:
        return widget.active ? ImportedLikesView(query: _query ?? '') : const SizedBox.shrink();
      case _LibraryTab.matching:
        return widget.active ? ImportedLikesView(query: _query ?? '', matchedOnly: true) : const SizedBox.shrink();
      case _LibraryTab.playlists:
        return _buildPlaylistsTab(context, ref, library);
      case _LibraryTab.artists:
        return _buildArtists(downloads, library);
    }
  }

  bool _matchesTrack(TrackModel track, String query) =>
      track.title.toLowerCase().contains(query) ||
      track.artist.toLowerCase().contains(query);

  List<TrackModel> _artists(List<TrackModel> downloads, LibraryState library) {
    final seen = <String>{};
    final all = <TrackModel>[];
    for (final track in [
      ...downloads,
      ...library.likedTracks,
      ...library.playlists.expand((playlist) => playlist.tracks),
    ]) {
      if (seen.add(track.videoId)) {
        all.add(track);
      }
    }
    return all;
  }

  Widget _buildArtists(List<TrackModel> downloads, LibraryState library) {
    final groups = <String, List<TrackModel>>{};
    for (final track in _artists(downloads, library)) {
      final primary = track.artist.split(',').first.trim();
      final key = primary.isEmpty ? 'Unknown artist' : primary;
      groups.putIfAbsent(key, () => []).add(track);
    }
    if (groups.isEmpty) {
      return const Center(
        child: Text(
          'Artists from your saved songs & playlists appear here.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }
    final names = groups.keys.toList()..sort();
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: names.length,
      itemBuilder: (context, idx) {
        final artist = names[idx];
        final artistTracks = groups[artist]!;
        return ExpansionTile(
          leading: TrackArtwork(
            track: artistTracks.first,
            size: 48,
            borderRadius: 24,
          ),
          title: Text(
            artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            '${artistTracks.length} ${artistTracks.length == 1 ? 'song' : 'songs'}',
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12,
            ),
          ),
          children: [
            for (final (index, track) in artistTracks.indexed)
              TrackTile(
                track: track,
                onTap: () => ref
                    .read(playerStateProvider.notifier)
                    .playQueue(artistTracks, initialIndex: index),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDownloadsView(List<TrackModel> downloads) {
    return _buildTrackList(
      context: context,
      ref: ref,
      tracks: downloads,
      emptyMessage: _query?.trim().isNotEmpty == true
          ? 'No matching downloads.'
          : 'Download songs from Search to listen offline.',
    );
  }

  Widget _buildTrackList({
    required BuildContext context,
    required WidgetRef ref,
    required List<TrackModel> tracks,
    required String emptyMessage,
  }) {
    if (tracks.isEmpty) {
      return Center(
        child: Text(
          emptyMessage,
          style: const TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: tracks.length,
      itemBuilder: (context, index) {
        return TrackTile(
          track: tracks[index],
          onTap: () => ref
              .read(playerStateProvider.notifier)
              .playQueue(tracks, initialIndex: index),
        );
      },
    );
  }

  Widget _buildPlaylistsTab(
    BuildContext context,
    WidgetRef ref,
    LibraryState library,
  ) {
    final playlists = library.playlists;
    if (playlists.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No playlists created yet.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _showCreatePlaylistDialog(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create Playlist'),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: playlists.length,
      itemBuilder: (context, index) {
        final playlist = playlists[index];
        return ListTile(
          leading: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppTheme.surfaceCard,
              borderRadius: BorderRadius.circular(8),
            ),
            child:
                const Icon(Icons.queue_music_rounded, color: AppTheme.accent),
          ),
          title: Text(
            playlist.name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            '${playlist.tracks.length} songs',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.delete_outline_rounded,
                color: AppTheme.textSecondary),
            onPressed: () =>
                ref.read(libraryProvider.notifier).deletePlaylist(playlist.id),
          ),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PlaylistDetailScreen(playlistId: playlist.id),
              ),
            );
          },
        );
      },
    );
  }

  void _showCreatePlaylistDialog(BuildContext context, WidgetRef ref) {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceCard,
        title: const Text('New Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Playlist name',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await ref
                  .read(libraryProvider.notifier)
                  .createPlaylist(controller.text);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }
}
