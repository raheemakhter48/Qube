import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../core/utils/track_artwork.dart';
import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../library/catalog_collection_screen.dart';
import '../player/video_screen.dart';

/// Shared artwork widget that prefers a cached local cover file when offline.
class TrackArtwork extends StatelessWidget {
  const TrackArtwork({
    super.key,
    required this.track,
    this.size = 52,
    this.borderRadius = 8,
  });

  final TrackModel track;
  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final decodeSize = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    final urls = trackArtworkUris(track).toList(growable: false);
    Widget image;
    if (track.hasLocalCover) {
      image = Image.file(
        File(track.localCoverPath!),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodeSize,
        errorBuilder: (_, __, ___) => _networkArt(urls, 0, decodeSize),
      );
    } else {
      image = _networkArt(urls, 0, decodeSize);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(width: size, height: size, child: image),
    );
  }

  Widget _networkArt(List<Uri> urls, int index, int decodeSize) {
    if (index >= urls.length) return _placeholder();
    return CachedNetworkImage(
      imageUrl: urls[index].toString(),
      width: size,
      height: size,
      fit: BoxFit.cover,
      memCacheWidth: decodeSize,
      placeholder: (_, __) => _placeholder(),
      errorWidget: (_, __, ___) => _networkArt(urls, index + 1, decodeSize),
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      color: AppTheme.surfaceElevated,
      child:
          const Icon(Icons.music_note_rounded, color: AppTheme.textSecondary),
    );
  }
}

/// Reusable track row used across Home, Search, Library, and Playlist Detail.
class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.trailingExtra,
    this.allowAutoDownloadOnLike = true,
  });

  final TrackModel track;
  final VoidCallback onTap;
  final Widget? trailingExtra;
  final bool allowAutoDownloadOnLike;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = track.videoId;
    final isActive = ref.watch(
      playerStateProvider.select((state) => state.currentTrack?.videoId == id),
    );
    final (isDownloaded, progress) = ref.watch(
      downloadProvider.select(
        (state) => (state.isTrackDownloaded(track), state.progressFor(id)),
      ),
    );
    final (isLiked, offline) = ref.watch(
      libraryProvider.select((state) => (state.isLiked(id), state.offlineMode)),
    );

    final isSavedLocally = isDownloaded;
    final unavailableOffline = offline && !isSavedLocally;

    return ListTile(
      onTap: track.isLive ? () => VideoScreen.open(context, ref, track) : onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Opacity(
        opacity: unavailableOffline ? 0.5 : 1.0,
        child: TrackArtwork(track: track, size: 52, borderRadius: 10),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isActive
              ? AppTheme.accent
              : unavailableOffline
                  ? AppTheme.textSecondary
                  : AppTheme.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          children: [
            if (isSavedLocally) ...[
              const Icon(
                Icons.check_circle_rounded,
                size: 14,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 5),
            ] else if (unavailableOffline) ...[
              const Icon(
                Icons.cloud_off_rounded,
                size: 13,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 5),
            ],
            Expanded(
              child: Text(
                unavailableOffline
                    ? 'Not saved offline • ${track.artist}'
                    : !isSavedLocally &&
                            track.hasRemoteAudio &&
                            !track.canDownloadAudio
                        ? 'Stream only • ${track.artist}'
                        : '${track.artist}${track.duration.inSeconds > 0 ? ' • ${formatDuration(track.duration)}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
            ),
            if (track.isLive) const Text('Live'),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress != null)
            SizedBox(
              width: 28,
              height: 28,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: progress > 0 ? progress : null,
                    strokeWidth: 2.5,
                    color: AppTheme.accent,
                  ),
                  Text(
                    '${(progress * 100).round()}',
                    style: const TextStyle(fontSize: 9),
                  ),
                ],
              ),
            ),
          if (trailingExtra != null) trailingExtra!,
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded,
                color: AppTheme.textSecondary),
            color: AppTheme.surfaceElevated,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (value) async {
              switch (value) {
                case 'queue':
                  ref.read(playerStateProvider.notifier).addToQueue(track);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Added to Up Next queue')),
                  );
                case 'like':
                  await ref.read(libraryProvider.notifier).toggleLike(
                    track, allowAutoDownload: allowAutoDownloadOnLike,
                  );
                case 'playlist':
                  _showAddToPlaylistDialog(context, ref, track);
                case 'video':
                  await VideoScreen.open(context, ref, track);
                case 'artist':
                case 'album':
                  final album = value == 'album';
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => CatalogCollectionScreen(
                      id: (album ? track.albumId : track.artistId)!,
                      album: album,
                    )),
                  );
                case 'download':
                  await ref
                      .read(downloadProvider.notifier)
                      .downloadTrack(track);
                case 'cancel':
                  ref
                      .read(downloadProvider.notifier)
                      .cancelDownload(track.videoId);
                case 'delete_download':
                  await ref
                      .read(downloadProvider.notifier)
                      .deleteDownload(track.videoId);
              }
            },
            itemBuilder: (_) => [
              if (track.hasRemoteAudio || track.hasLocalAudio)
                const PopupMenuItem(
                  value: 'queue',
                  child: Text('Add to Up Next'),
                ),
              if (track.hasYouTubeId && !offline)
                const PopupMenuItem(value: 'video', child: Text('Watch video')),
              if (track.artistId != null && !offline)
                const PopupMenuItem(value: 'artist', child: Text('View artist')),
              if (track.albumId != null && !offline)
                const PopupMenuItem(value: 'album', child: Text('View album')),
              PopupMenuItem(
                value: 'like',
                child: Text(isLiked ? 'Remove from Liked' : 'Like Song'),
              ),
              const PopupMenuItem(
                value: 'playlist',
                child: Text('Add to Playlist'),
              ),
              if (isDownloaded)
                const PopupMenuItem(
                  value: 'delete_download',
                  child: Text('Delete Download'),
                )
              else if (progress != null)
                const PopupMenuItem(
                    value: 'cancel', child: Text('Cancel download'))
              else if (track.canDownloadAudio && !offline)
                const PopupMenuItem(
                    value: 'download', child: Text('Download audio')),
            ],
          ),
        ],
      ),
    );
  }

  void _showAddToPlaylistDialog(
    BuildContext context,
    WidgetRef ref,
    TrackModel track,
  ) {
    final playlists = ref.read(libraryProvider).playlists;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        if (playlists.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'No playlists yet',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    final created = await ref
                        .read(libraryProvider.notifier)
                        .createPlaylist('Favorites');
                    await ref
                        .read(libraryProvider.notifier)
                        .addTrackToPlaylist(created.id, track);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('Create "Favorites" & Add'),
                ),
              ],
            ),
          );
        }

        return SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: playlists.length,
            itemBuilder: (_, index) {
              final playlist = playlists[index];
              return ListTile(
                leading: const Icon(Icons.queue_music_rounded,
                    color: AppTheme.accent),
                title: Text(playlist.name),
                subtitle: Text('${playlist.tracks.length} songs'),
                onTap: () async {
                  await ref
                      .read(libraryProvider.notifier)
                      .addTrackToPlaylist(playlist.id, track);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Added to ${playlist.name}')),
                    );
                  }
                },
              );
            },
          ),
        );
      },
    );
  }
}
