import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/audio_handler.dart';
import 'artwork_carousel.dart';
import 'lyrics_view.dart';
import 'playback_wave.dart';
import 'queue_sheet.dart';
import 'video_screen.dart';

enum _PlayerBottomTab { artwork, lyrics }

/// Full-screen playback controls with artwork, lyrics, and queue gestures.
class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  _PlayerBottomTab _selectedTab = _PlayerBottomTab.artwork;
  double _horizontalDrag = 0;
  double _verticalDrag = 0;

  void _changeTrack(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final movement = _horizontalDrag.abs() >= 50 ? _horizontalDrag : velocity;
    if (_horizontalDrag.abs() < 50 && velocity.abs() < 450) return;
    final player = ref.read(playerStateProvider.notifier);
    if (movement < 0) {
      player.skipToNext();
    } else {
      player.skipToPrevious(restartCurrent: false);
    }
  }

  void _dismissOnSwipe(DragEndDetails details) {
    if (_verticalDrag >= 65 || (details.primaryVelocity ?? 0) >= 550) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final (track, isBuffering, isPlaying, shuffle, repeat, failure) = ref.watch(
      playerStateProvider.select(
        (state) => (
          state.currentTrack,
          state.isBuffering,
          state.isPlaying,
          state.shuffleEnabled,
          state.repeatMode,
          state.failure,
        ),
      ),
    );

    if (track == null) {
      return const Scaffold(
        body: Center(child: Text('No track playing')),
      );
    }

    final id = track.videoId;
    final (isLiked, offline) = ref.watch(libraryProvider.select(
      (state) => (state.isLiked(id), state.offlineMode),
    ));
    final (isDownloaded, progress) = ref.watch(downloadProvider.select(
      (state) => (state.isTrackDownloaded(track), state.progressFor(id)),
    ));

    return Scaffold(
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _horizontalDrag = 0,
        onHorizontalDragUpdate: (details) => _horizontalDrag += details.delta.dx,
        onHorizontalDragEnd: _changeTrack,
        onVerticalDragStart: (_) => _verticalDrag = 0,
        onVerticalDragUpdate: (details) => _verticalDrag += details.delta.dy,
        onVerticalDragEnd: _dismissOnSwipe,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF1E2923),
                AppTheme.background,
                AppTheme.background,
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                // Header: Chevron Down + Audio/Video Toggle + Menu
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        tooltip: 'Minimize player',
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 32,
                          color: AppTheme.textPrimary,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      if (track.hasYouTubeId && !offline)
                        TextButton.icon(
                          onPressed: () => VideoScreen.open(
                            context,
                            ref,
                            track,
                            startAt: ref.read(playerStateProvider).position,
                          ),
                          icon: const Icon(Icons.ondemand_video_rounded),
                          label: const Text('Watch video'),
                        )
                      else
                        const Text('Now playing'),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert_rounded,
                            color: AppTheme.textPrimary),
                        color: AppTheme.surfaceElevated,
                        onSelected: (val) {
                          if (val == 'queue') {
                            showModalBottomSheet<void>(
                              context: context,
                              backgroundColor: AppTheme.surfaceCard,
                              isScrollControlled: true,
                              builder: (_) => const QueueSheet(),
                            );
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'queue',
                            child: Text('View Queue'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _selectedTab == _PlayerBottomTab.lyrics
                      ? LyricsView(key: ValueKey(id), track: track)
                      : ArtworkCarousel(
                          track: track,
                          playing: isPlaying && !isBuffering,
                          offline: offline,
                        ),
                ),

                // Bottom Section: Info + Controls + Tab Selector
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Column(
                    children: [
                      // Title, Artist, Heart, Offline Badge
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.textPrimary,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Heart / Favorite Icon
                          IconButton(
                            icon: Icon(
                              isLiked
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              color: isLiked
                                  ? AppTheme.accent
                                  : AppTheme.textSecondary,
                              size: 26,
                            ),
                            onPressed: () => ref
                                .read(libraryProvider.notifier)
                                .toggleLike(track),
                          ),
                          const SizedBox(width: 4),
                          // Offline Green Pill Badge
                          if (isDownloaded)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.accent.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppTheme.accent),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 14,
                                    color: AppTheme.accent,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Offline',
                                    style: TextStyle(
                                      color: AppTheme.accent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (progress != null)
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                value: progress > 0 ? progress : null,
                                strokeWidth: 2.5,
                                color: AppTheme.accent,
                              ),
                            )
                          else if (!offline && track.canDownloadAudio)
                            IconButton(
                              tooltip: 'Download audio',
                              icon: const Icon(
                                Icons.download_for_offline_outlined,
                                color: AppTheme.textSecondary,
                                size: 26,
                              ),
                              onPressed: () => ref
                                  .read(downloadProvider.notifier)
                                  .downloadTrack(track),
                            ),
                        ],
                      ),

                      if (failure != null) ...[
                        const SizedBox(height: 10),
                        _PlaybackFailureBanner(
                          failure: failure,
                          onRetry: failure.canRetry
                              ? () => ref
                                  .read(playerStateProvider.notifier)
                                  .retryCurrentTrack()
                              : null,
                        ),
                      ],

                      const SizedBox(height: 12),

                      _PlaybackProgress(key: ValueKey(id)),

                      const SizedBox(height: 10),

                      // Control Buttons Row
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.shuffle_rounded,
                              color: shuffle
                                  ? AppTheme.accent
                                  : AppTheme.textSecondary,
                              size: 26,
                            ),
                            onPressed: () => ref
                                .read(playerStateProvider.notifier)
                                .toggleShuffle(),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              size: 40,
                              color: AppTheme.textPrimary,
                            ),
                            onPressed: () => ref
                                .read(playerStateProvider.notifier)
                                .skipToPrevious(),
                          ),
                          // Big Play / Pause Circular Button (White background)
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: isBuffering
                                ? const Padding(
                                    padding: EdgeInsets.all(18),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: Colors.black,
                                    ),
                                  )
                                : IconButton(
                                    icon: Icon(
                                      isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 38,
                                    ),
                                    onPressed: () => ref
                                        .read(playerStateProvider.notifier)
                                        .togglePlayPause(),
                                  ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              size: 40,
                              color: AppTheme.textPrimary,
                            ),
                            onPressed: () => ref
                                .read(playerStateProvider.notifier)
                                .skipToNext(),
                          ),
                          IconButton(
                            icon: Icon(
                              repeat == RepeatModeOption.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              color: repeat != RepeatModeOption.off
                                  ? AppTheme.accent
                                  : AppTheme.textSecondary,
                              size: 26,
                            ),
                            onPressed: () => ref
                                .read(playerStateProvider.notifier)
                                .cycleRepeatMode(),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _buildTabItem(
                              tab: _PlayerBottomTab.artwork,
                              label: 'Artwork',
                              icon: Icons.album_outlined,
                            ),
                            _buildTabItem(
                              tab: _PlayerBottomTab.lyrics,
                              label: 'Lyrics',
                              icon: Icons.lyrics_outlined,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabItem({
    required _PlayerBottomTab tab,
    required String label,
    required IconData icon,
  }) {
    final isSelected = _selectedTab == tab;
    return GestureDetector(
      onTap: () => setState(() => _selectedTab = tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color:
              isSelected ? Colors.white.withOpacity(0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? AppTheme.accent : AppTheme.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color:
                    isSelected ? AppTheme.textPrimary : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackProgress extends ConsumerStatefulWidget {
  const _PlaybackProgress({super.key});

  @override
  ConsumerState<_PlaybackProgress> createState() => _PlaybackProgressState();
}

class _PlaybackProgressState extends ConsumerState<_PlaybackProgress> {
  double? _draggingValue;

  @override
  Widget build(BuildContext context) {
    final (position, duration, buffering, playing) = ref.watch(playerStateProvider.select(
      (state) => (
        state.position,
        state.duration,
        state.isBuffering,
        state.isPlaying,
      ),
    ));
    final maxMs = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final currentMs = (_draggingValue ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    const timeStyle = TextStyle(fontSize: 12, color: AppTheme.textSecondary);

    return Column(
      children: [
        SizedBox(
          height: 51,
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Positioned(
                left: 22,
                right: 22,
                bottom: 0,
                child: PlaybackWave(
                  progress: currentMs / maxMs,
                  playing: playing && !buffering,
                ),
              ),
              Slider(
                value: currentMs,
                max: maxMs,
                onChanged: buffering || duration == Duration.zero
                    ? null
                    : (value) => setState(() => _draggingValue = value),
                onChangeEnd: (value) {
                  setState(() => _draggingValue = null);
                  ref.read(playerStateProvider.notifier)
                      .seek(Duration(milliseconds: value.round()));
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(Duration(milliseconds: currentMs.round())),
                style: timeStyle,
              ),
              Text(formatDuration(duration), style: timeStyle),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlaybackFailureBanner extends StatelessWidget {
  const _PlaybackFailureBanner({
    required this.failure,
    this.onRetry,
  });

  final PlaybackFailure failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (failure.kind) {
      PlaybackFailureKind.noMatch =>
        (Icons.link_off_rounded, Colors.amber),
      PlaybackFailureKind.providerOutage =>
        (Icons.cloud_off_rounded, Colors.orangeAccent),
      PlaybackFailureKind.streamFailed =>
        (Icons.error_outline_rounded, AppTheme.error),
      PlaybackFailureKind.offlineUnavailable =>
        (Icons.airplanemode_active_rounded, AppTheme.textSecondary),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              failure.message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: color,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
              ),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }
}
