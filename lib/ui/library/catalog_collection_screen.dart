import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/player_provider.dart';
import '../navigation/mini_player.dart';
import '../widgets/track_tile.dart';

class CatalogCollectionScreen extends ConsumerStatefulWidget {
  const CatalogCollectionScreen({
    super.key, required this.id, required this.album,
  });

  final String id;
  final bool album;

  @override
  ConsumerState<CatalogCollectionScreen> createState() =>
      _CatalogCollectionScreenState();
}

class _CatalogCollectionScreenState
    extends ConsumerState<CatalogCollectionScreen> {
  late Future<Map<String, dynamic>> _collection;

  @override
  void initState() {
    super.initState();
    _collection = _load();
  }

  Future<Map<String, dynamic>> _load() => ref
      .read(youtubeServiceProvider).catalog.collection(widget.id, album: widget.album);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _collection,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final label = widget.album ? 'Album' : 'Artist';
        final title = data?[widget.album ? 'title' : 'name'] as String? ?? label;
        final tracks = ref.read(youtubeServiceProvider).catalog.decodeTracks(data?['tracks']);
        final image = data?[widget.album ? 'artwork' : 'photo'] as String?;
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
          body: snapshot.connectionState != ConnectionState.done
              ? const Center(child: CircularProgressIndicator())
              : snapshot.hasError
                  ? Center(child: TextButton(
                      onPressed: () => setState(() => _collection = _load()),
                      child: Text('Retry loading ${label.toLowerCase()}'),
                    ))
                  : ListView.builder(
                      itemCount: tracks.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Column(
                              children: [
                                if (image != null) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.network(
                                      image,
                                      width: 156,
                                      height: 156,
                                      fit: BoxFit.cover,
                                      semanticLabel: '$title artwork',
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox.shrink(),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (tracks.isNotEmpty)
                                  FilledButton.icon(
                                    onPressed: () => ref
                                        .read(playerStateProvider.notifier)
                                        .playQueue(tracks),
                                    icon: const Icon(Icons.play_arrow_rounded),
                                    label: Text('Play $label'),
                                  ),
                              ],
                            ),
                          );
                        }
                        final trackIndex = index - 1;
                        return TrackTile(
                          track: tracks[trackIndex],
                          onTap: () => ref.read(playerStateProvider.notifier)
                              .playQueue(tracks, initialIndex: trackIndex),
                        );
                      },
                    ),
        );
      },
    );
  }
}
