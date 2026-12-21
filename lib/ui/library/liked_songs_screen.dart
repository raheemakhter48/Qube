import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../navigation/mini_player.dart';
import '../widgets/track_tile.dart';

class LikedSongsScreen extends ConsumerWidget {
  const LikedSongsScreen({super.key});

  static void open(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const LikedSongsScreen()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (tracks, offline) = ref.watch(
      libraryProvider.select((state) => (state.likedTracks, state.offlineMode)),
    );
    final downloads = offline
        ? ref.watch(downloadProvider.select((state) => state.downloads))
        : null;
    final downloadedIds = downloads?.map((track) => track.videoId).toSet();
    final playable = tracks
        .where((track) =>
            !track.isLive &&
            (track.hasLocalAudio ||
                (offline
                    ? downloadedIds!.contains(track.videoId)
                    : track.hasRemoteAudio)))
        .toList();
    final player = ref.read(playerStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Liked Songs')),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      body: tracks.isEmpty
          ? const Center(child: Text('Songs you like will appear here.'))
          : ListView.builder(
              itemCount: tracks.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: playable.isEmpty
                              ? null
                              : () => player.playQueue(playable),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('Play all'),
                        ),
                        OutlinedButton.icon(
                          onPressed: playable.isEmpty
                              ? null
                              : () => player.playQueue(playable, shuffle: true),
                          icon: const Icon(Icons.shuffle_rounded),
                          label: const Text('Shuffle'),
                        ),
                      ],
                    ),
                  );
                }
                final track = tracks[index - 1];
                return TrackTile(
                  key: ValueKey(track.videoId),
                  track: track,
                  onTap: () => player.playQueue(tracks, initialIndex: index - 1),
                );
              },
            ),
    );
  }
}
