import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../models/track_model.dart';
import '../../providers/player_provider.dart';
import '../navigation/mini_player.dart';
import '../widgets/track_tile.dart';

/// Displays an artist's photo, name, Play All action, and songs from Saavn.
class ArtistSongsScreen extends ConsumerStatefulWidget {
  const ArtistSongsScreen({
    super.key,
    required this.artistId,
    required this.name,
    required this.imageUrl,
  });

  final String artistId;
  final String name;
  final String imageUrl;

  @override
  ConsumerState<ArtistSongsScreen> createState() => _ArtistSongsScreenState();
}

class _ArtistSongsScreenState extends ConsumerState<ArtistSongsScreen> {
  late Future<List<TrackModel>> _songsFuture;

  @override
  void initState() {
    super.initState();
    _songsFuture = _load();
  }

  Future<List<TrackModel>> _load() =>
      ref.read(youtubeServiceProvider).saavn.getArtistSongs(widget.artistId);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      body: FutureBuilder<List<TrackModel>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(color: AppTheme.accent),
            );
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _songsFuture = _load()),
                child: const Text('Retry loading artist'),
              ),
            );
          }
          final tracks = snapshot.data ?? const <TrackModel>[];
          if (tracks.isEmpty) {
            return const Center(
              child: Text(
                'No songs found for this artist.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            );
          }
          return ListView.builder(
            itemCount: tracks.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 64,
                        backgroundColor: AppTheme.surfaceCard,
                        backgroundImage: widget.imageUrl.isNotEmpty
                            ? CachedNetworkImageProvider(widget.imageUrl)
                            : null,
                        child: widget.imageUrl.isEmpty
                            ? const Icon(
                                Icons.person_rounded,
                                size: 52,
                                color: AppTheme.textSecondary,
                              )
                            : null,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: () => ref
                            .read(playerStateProvider.notifier)
                            .playQueue(tracks),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Play Artist'),
                      ),
                    ],
                  ),
                );
              }
              final trackIndex = index - 1;
              return TrackTile(
                track: tracks[trackIndex],
                onTap: () => ref
                    .read(playerStateProvider.notifier)
                    .playQueue(tracks, initialIndex: trackIndex),
              );
            },
          );
        },
      ),
    );
  }
}
