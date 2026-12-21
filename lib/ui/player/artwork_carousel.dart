import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/track_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/player_provider.dart';
import '../widgets/track_tile.dart';

typedef _QueueCover = ({int queueIndex, TrackModel track});

class ArtworkCarousel extends ConsumerWidget {
  const ArtworkCarousel({
    super.key,
    required this.track,
    required this.playing,
    required this.offline,
  });

  final TrackModel track;
  final bool playing;
  final bool offline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (queue, currentIndex) = ref.watch(playerStateProvider.select(
      (state) => (state.queue, state.currentIndex),
    ));
    final downloads = offline
        ? ref.watch(downloadProvider.select((state) => state.downloads))
        : const <TrackModel>[];
    final downloadedIds = {for (final track in downloads) track.videoId};
    bool isPlayableCover(TrackModel item) {
      if (item.isLive) return false;
      if (item.hasLocalAudio || downloadedIds.contains(item.videoId)) {
        return true;
      }
      return !offline && item.hasRemoteAudio;
    }

    final covers = <_QueueCover>[
      for (final (index, item) in queue.indexed)
        if (index == currentIndex || isPlayableCover(item))
          (queueIndex: index, track: item),
    ];
    final page = covers.indexWhere((item) => item.queueIndex == currentIndex);
    if (page < 0) {
      return _Cover(track: track, highlighted: true, playing: playing);
    }
    return _ArtworkPages(
      covers: covers,
      page: page,
      playing: playing,
      onSelected: ref.read(playerStateProvider.notifier).skipToIndex,
    );
  }
}

class _ArtworkPages extends StatefulWidget {
  const _ArtworkPages({
    required this.covers,
    required this.page,
    required this.playing,
    required this.onSelected,
  });

  final List<_QueueCover> covers;
  final int page;
  final bool playing;
  final Future<void> Function(int) onSelected;

  @override
  State<_ArtworkPages> createState() => _ArtworkPagesState();
}

class _ArtworkPagesState extends State<_ArtworkPages> {
  late final PageController _controller;
  late int _visiblePage;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _visiblePage = widget.page;
    _controller = PageController(
      initialPage: widget.page,
      viewportFraction: 0.87,
      keepPage: false,
    );
  }

  @override
  void didUpdateWidget(covariant _ArtworkPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page == oldWidget.page &&
        oldWidget.covers.length == widget.covers.length) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients || widget.page == _visiblePage) {
        return;
      }
      _syncing = true;
      _visiblePage = widget.page;
      _controller.jumpToPage(widget.page);
      _syncing = false;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollEndNotification>(
      onNotification: (notification) {
        if (!_syncing && notification.depth == 0 &&
            _visiblePage != widget.page && _visiblePage < widget.covers.length) {
          widget.onSelected(widget.covers[_visiblePage].queueIndex);
        }
        return false;
      },
      child: PageView.builder(
        controller: _controller,
        itemCount: widget.covers.length,
        onPageChanged: (index) => _visiblePage = index,
        itemBuilder: (context, index) => _Cover(
          track: widget.covers[index].track,
          highlighted: index == widget.page,
          playing: widget.playing,
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({
    required this.track,
    required this.highlighted,
    required this.playing,
  });

  final TrackModel track;
  final bool highlighted;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final strength = highlighted ? (playing ? 0.57 : 0.23) : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      child: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF36F09B).withValues(alpha: strength),
                  blurRadius: 24,
                  offset: const Offset(-8, 2),
                  spreadRadius: -4,
                ),
                BoxShadow(
                  color: const Color(0xFF4AAADA).withValues(alpha: strength * 0.72),
                  blurRadius: 22,
                  offset: const Offset(8, 0),
                  spreadRadius: -4,
                ),
              ],
            ),
            child: TrackArtwork(track: track, size: 340, borderRadius: 20),
          ),
        ),
      ),
    );
  }
}
