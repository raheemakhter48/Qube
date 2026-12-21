import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../providers/download_provider.dart';
import '../../providers/player_provider.dart';
import '../player/now_playing_screen.dart';
import '../widgets/track_tile.dart';

/// Floating Mini-Player anchored above the 3-tab Bottom Navigation Bar.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (track, isBuffering, isPlaying) = ref.watch(
      playerStateProvider.select(
        (state) => (state.currentTrack, state.isBuffering, state.isPlaying),
      ),
    );
    if (track == null) return const SizedBox.shrink();

    final isDownloaded = ref.watch(
      downloadProvider.select((state) => state.isTrackDownloaded(track)),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Material(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        elevation: 8,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              PageRouteBuilder<void>(
                pageBuilder: (_, __, ___) => const NowPlayingScreen(),
                transitionsBuilder: (context, animation, _, child) =>
                    SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).animate(animation.drive(CurveTween(curve: Curves.easeOut))),
                  child: child,
                ),
              ),
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        container: true,
                        label: 'Now playing ${track.title} by ${track.artist}',
                        hint: 'Tap to open player',
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: Row(
                            key: ValueKey(track.videoId),
                            children: [
                              TrackArtwork(
                                track: track,
                                size: 44,
                                borderRadius: 8,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppTheme.textPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        if (isDownloaded) ...[
                                          const Icon(
                                            Icons.check_circle_rounded,
                                            size: 13,
                                            color: AppTheme.accent,
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                        Expanded(
                                          child: Text(
                                            track.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AppTheme.textSecondary,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (isBuffering)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.accent,
                          ),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: isPlaying ? 'Pause' : 'Play',
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: AppTheme.textPrimary,
                          size: 28,
                        ),
                        onPressed: () => ref
                            .read(playerStateProvider.notifier)
                            .togglePlayPause(),
                      ),
                    IconButton(
                      tooltip: 'Next track',
                      icon: const Icon(
                        Icons.skip_next_rounded,
                        color: AppTheme.textPrimary,
                        size: 26,
                      ),
                      onPressed: () =>
                          ref.read(playerStateProvider.notifier).skipToNext(),
                    ),
                  ],
                ),
              ),
              Consumer(
                builder: (context, ref, _) {
                  final progress = ref.watch(playerStateProvider.select((state) {
                    final duration = state.duration.inMilliseconds;
                    return duration > 0
                        ? (state.position.inMilliseconds / duration)
                            .clamp(0.0, 1.0)
                            .toDouble()
                        : 0.0;
                  }));
                  return LinearProgressIndicator(
                    value: progress,
                    minHeight: 2.5,
                    backgroundColor: Colors.white12,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppTheme.accent,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

