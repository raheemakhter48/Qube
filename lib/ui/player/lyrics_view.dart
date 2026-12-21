import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/lrc_parser.dart';
import '../../models/track_model.dart';
import '../../providers/player_provider.dart';

/// Time-synced lyrics panel powered by LRCLIB + `just_audio` position stream.
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, required this.track});

  final TrackModel track;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final ScrollController _scrollController = ScrollController();
  int _lastActiveIndex = -1;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToIndex(int index) {
    if (!mounted || !_scrollController.hasClients || index < 0) return;
    const estimatedRowHeight = 46.0;
    final targetOffset = (index * estimatedRowHeight - 110).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lyricsAsync = ref.watch(syncedLyricsProvider(widget.track));
    return lyricsAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppTheme.accent),
      ),
      error: (_, __) => const Center(
        child: Text(
          'Unable to load lyrics right now.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      ),
      data: (lines) {
        if (lines.isEmpty) {
          return const Center(
            child: Text(
              'No synced lyrics found for this track.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 15),
            ),
          );
        }

        final activeIndex = ref.watch(playerStateProvider.select(
          (state) => LrcParser.activeIndexForPosition(lines, state.position),
        ));
        if (activeIndex != _lastActiveIndex) {
          _lastActiveIndex = activeIndex;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _scrollToIndex(activeIndex);
          });
        }

        return ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          itemCount: lines.length,
          itemBuilder: (context, index) {
            final line = lines[index];
            final isActive = index == activeIndex;
            return GestureDetector(
              onTap: () =>
                  ref.read(playerStateProvider.notifier).seek(line.timestamp),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  style: TextStyle(
                    color: isActive
                        ? Colors.white
                        : Colors.white.withOpacity(0.42),
                    fontSize: isActive ? 20 : 16,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                    height: 1.35,
                  ),
                  child: Text(line.text),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
