import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/duration_formatter.dart';
import '../../models/track_model.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/saavn_match_service.dart';
import '../../services/saavn_service.dart';
import '../widgets/track_tile.dart';

/// Modal bottom sheet allowing manual selection among credible Saavn
/// candidates for an imported YouTube Music track.
class SaavnMatchSheet extends ConsumerStatefulWidget {
  const SaavnMatchSheet({
    super.key,
    required this.playlistId,
    required this.trackIndex,
    required this.track,
  });

  final String playlistId;
  final int trackIndex;
  final TrackModel track;

  static Future<void> show(
    BuildContext context, {
    required String playlistId,
    required int trackIndex,
    required TrackModel track,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surfaceCard,
      isScrollControlled: true,
      builder: (_) => SaavnMatchSheet(
        playlistId: playlistId,
        trackIndex: trackIndex,
        track: track,
      ),
    );
  }

  @override
  ConsumerState<SaavnMatchSheet> createState() => _SaavnMatchSheetState();
}

class _SaavnMatchSheetState extends ConsumerState<SaavnMatchSheet> {
  late final TextEditingController _queryController;
  List<SaavnCandidate> _candidates = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: '${widget.track.title} ${widget.track.artist}'.trim(),
    );
    _loadInitial();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result =
          await ref.read(saavnMatchServiceProvider).findMatch(widget.track);
      if (!mounted) return;
      setState(() {
        _candidates = result.candidates;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not reach Saavn. Check your connection and retry.';
      });
    }
  }

  Future<void> _searchManual(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final saavn = SaavnService();
      try {
        final page = await saavn.search(trimmed, page: 0);
        final scored = page.tracks
            .map((t) => (
                  track: t,
                  score: SaavnMatchService.scoreCandidate(widget.track, t),
                ))
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));
        if (!mounted) return;
        setState(() {
          _candidates = scored;
          _loading = false;
        });
      } finally {
        saavn.dispose();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Manual search failed. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Select Saavn Recording',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.track.title} • ${widget.track.artist} (${formatDuration(widget.track.duration)})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await ref
                          .read(libraryProvider.notifier)
                          .selectSaavnMatch(
                            widget.playlistId,
                            widget.trackIndex,
                            null,
                          );
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Unavailable'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: TextField(
                controller: _queryController,
                textInputAction: TextInputAction.search,
                onSubmitted: _searchManual,
                decoration: InputDecoration(
                  hintText: 'Refine Saavn search...',
                  filled: true,
                  fillColor: AppTheme.surfaceElevated,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search_rounded),
                    onPressed: () => _searchManual(_queryController.text),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppTheme.accent),
                    )
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: _loadInitial,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _candidates.isEmpty
                          ? const Center(
                              child: Text(
                                'No credible Saavn matches found.',
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                            )
                          : ListView.builder(
                              controller: scrollController,
                              itemCount: _candidates.length,
                              itemBuilder: (context, index) {
                                final item = _candidates[index];
                                final c = item.track;
                                final scoreLabel = item.score >= 2.0
                                    ? 'ISRC'
                                    : item.score > 0
                                        ? '${(item.score * 100).round()}%'
                                        : 'Manual';
                                final meta = [
                                  c.artist,
                                  formatDuration(c.duration),
                                  if (c.releaseYear != null) '${c.releaseYear}',
                                ].join(' • ');

                                return ListTile(
                                  leading: TrackArtwork(track: c, size: 48),
                                  title: Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  trailing: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.accent.withOpacity(0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      scoreLabel,
                                      style: const TextStyle(
                                        color: AppTheme.accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  onTap: () async {
                                    await ref
                                        .read(libraryProvider.notifier)
                                        .selectSaavnMatch(
                                          widget.playlistId,
                                          widget.trackIndex,
                                          c,
                                        );
                                    if (context.mounted) Navigator.pop(context);
                                  },
                                );
                              },
                            ),
            ),
          ],
        );
      },
    );
  }
}
