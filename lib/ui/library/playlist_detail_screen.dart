import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../widgets/track_tile.dart';
import 'saavn_match_sheet.dart';

/// Displays a custom playlist with one-click "Play All" and "Download All".
class PlaylistDetailScreen extends ConsumerWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    final playlists = library.playlists;
    final offline = library.offlineMode;
    final downloads = ref.watch(downloadProvider);
    final playlist = playlists.where((p) => p.id == playlistId).firstOrNull;

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Playlist not found')),
      );
    }

    final isImported = playlist.isYoutubeImport;
    final tracks = isImported
        ? playlist.tracks
        : playlist.tracks
            .where((track) =>
                track.hasRemoteAudio ||
                track.hasYouTubeId ||
                track.hasLocalAudio ||
                track.backendId != null ||
                track.audiusId != null)
            .toList();
    final firstAudio = tracks.indexWhere((track) =>
        !track.isLive &&
        (downloads.isTrackDownloaded(track) ||
            (!offline && track.hasRemoteAudio)));
    final canDownload = tracks.any((track) => track.canDownloadAudio);
    final matchProgress = library.matchingProgress[playlist.id];

    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
          if (isImported)
            matchProgress != null
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Center(
                      child: Text(
                        'Matching ${matchProgress.done}/${matchProgress.total}',
                        style: const TextStyle(
                          color: AppTheme.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                : TextButton.icon(
                    onPressed: offline
                        ? null
                        : () => ref
                            .read(libraryProvider.notifier)
                            .matchPlaylistTracks(
                              playlist.id,
                              onlyUnmatched: true,
                            ),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                    label: const Text('Match Saavn'),
                  ),
        ],
      ),
      body: tracks.isEmpty
          ? const Center(
              child: Text(
                'This playlist is empty. Add songs from Search!',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: firstAudio < 0
                              ? null
                              : () => ref
                                  .read(playerStateProvider.notifier)
                                  .playQueue(tracks, initialIndex: firstAudio),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('Play All'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: offline || !canDownload
                              ? null
                              : () {
                                  ref
                                      .read(downloadProvider.notifier)
                                      .downloadAll(tracks
                                          .where((track) => !track.isLive)
                                          .toList());
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Downloading playlist offline...'),
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.download_for_offline_outlined),
                          label: const Text('Download All'),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: tracks.length,
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      return TrackTile(
                        track: track,
                        onTap: () {
                          final isSaved = downloads.isTrackDownloaded(track);
                          if (offline && !isSaved) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '"${track.title}" is not saved offline.',
                                ),
                              ),
                            );
                            return;
                          }
                          if (isImported &&
                              !track.hasRemoteAudio &&
                              !track.hasLocalAudio) {
                            SaavnMatchSheet.show(
                              context,
                              playlistId: playlist.id,
                              trackIndex: index,
                              track: track,
                            );
                            return;
                          }
                          ref
                              .read(playerStateProvider.notifier)
                              .playQueue(tracks, initialIndex: index);
                        },
                        trailingExtra: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isImported)
                              _MatchBadge(
                                status: track.matchStatus,
                                onTap: offline
                                    ? null
                                    : () => SaavnMatchSheet.show(
                                          context,
                                          playlistId: playlist.id,
                                          trackIndex: index,
                                          track: track,
                                        ),
                              ),
                            IconButton(
                              icon: const Icon(
                                Icons.remove_circle_outline_rounded,
                                color: AppTheme.textSecondary,
                                size: 20,
                              ),
                              tooltip: 'Remove from playlist',
                              onPressed: () => ref
                                  .read(libraryProvider.notifier)
                                  .removeTrackFromPlaylist(
                                    playlist.id,
                                    track.videoId,
                                  ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _MatchBadge extends StatelessWidget {
  const _MatchBadge({required this.status, this.onTap});

  final MatchStatus status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      MatchStatus.matched => ('Saavn', AppTheme.accent),
      MatchStatus.ambiguous => ('Select', Colors.amber),
      MatchStatus.unavailable => ('Unavailable', AppTheme.error),
      MatchStatus.unmatched => ('Match', AppTheme.textSecondary),
    };

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withOpacity(0.16),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withOpacity(0.5)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
