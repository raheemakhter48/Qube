import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/track_model.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/qube_catalog_service.dart';
import '../../services/saavn_match_service.dart';
import '../../services/storage_service.dart';
import '../widgets/track_tile.dart';

final importedLikesProvider = FutureProvider.autoDispose<ImportedSongs?>((ref) async {
  final catalog = ref.watch(youtubeServiceProvider).catalog;
  final offline = ref.watch(libraryProvider.select((state) => state.offlineMode));
  if (!catalog.signedIn || offline) return null;
  Timer? refresh;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    refresh?.cancel();
  });
  ImportedSongs? result;
  try {
    return result = await catalog.importedLikes();
  } finally {
    if (!disposed) {
      final working = result?.enabled == true && result!.pending.isNotEmpty;
      refresh = Timer(Duration(seconds: working ? 5 : 20), ref.invalidateSelf);
    }
  }
});

class ImportedLikesView extends ConsumerStatefulWidget {
  const ImportedLikesView({required this.query, this.matchedOnly = false, super.key});

  final String query;
  final bool matchedOnly;

  @override
  ConsumerState<ImportedLikesView> createState() => _ImportedLikesViewState();
}

class _ImportedLikesViewState extends ConsumerState<ImportedLikesView> {
  final _results = <String, SaavnMatchResult>{};
  final _busyTracks = <String>{};
  bool _changingJob = false;
  String? _status;

  TrackModel? _recording(TrackModel source, StorageService storage) =>
      source.hasRemoteAudio ? source : storage.getImportedRecording(source.videoId);

  Future<SaavnMatchResult> _lookup(TrackModel source, StorageService storage) async {
    final cached = _results[source.videoId];
    if (cached != null) return cached;
    final result = await ref.read(saavnMatchServiceProvider).findCsvRecording(source);
    if (result.matchedTrack case final track?) {
      await storage.saveImportedRecording(source.videoId, track);
    }
    if (mounted) _results[source.videoId] = result;
    return result;
  }

  Future<void> _openTrack(TrackModel source, {TrackModel? matched}) async {
    if (_busyTracks.contains(source.videoId)) return;
    final storage = ref.read(storageServiceProvider);
    final player = ref.read(playerStateProvider.notifier);
    final recording = matched ?? _recording(source, storage);
    if (recording != null) {
      await player.playTrack(recording);
      return;
    }
    if (ref.read(libraryProvider).offlineMode) return;

    setState(() => _busyTracks.add(source.videoId));
    try {
      final match = await _lookup(source, storage);
      if (!mounted) return;
      if (match.matchedTrack case final track?) {
        await player.playTrack(track);
        return;
      }
      if (match.candidates.isEmpty) {
        setState(() => _status = 'No matching recording found for ${source.title}.');
        return;
      }
      final selected = await showModalBottomSheet<TrackModel>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .65,
            child: Column(
              children: [
                ListTile(title: Text('Select a recording for ${source.title}')),
                Expanded(
                  child: ListView.builder(
                    itemCount: match.candidates.length,
                    itemBuilder: (context, index) {
                      final candidate = match.candidates[index].track;
                      return ListTile(
                        leading: TrackArtwork(track: candidate),
                        title: Text(candidate.title),
                        subtitle: Text(candidate.artist),
                        onTap: () => Navigator.of(context).pop(candidate),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;
      await storage.saveImportedRecording(source.videoId, selected);
      if (mounted) await player.playTrack(selected);
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not find a recording for ${source.title}. Try again.');
    } finally {
      if (mounted) setState(() => _busyTracks.remove(source.videoId));
    }
  }

  Future<void> _changeMatching(bool enabled) async {
    if (_changingJob) return;
    setState(() {
      _changingJob = true;
      _status = null;
    });
    try {
      await ref.read(youtubeServiceProvider).catalog.setImportedMatching(enabled);
      if (mounted) await ref.refresh(importedLikesProvider.future);
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not update background matching. Try again.');
    } finally {
      if (mounted) setState(() => _changingJob = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlist = ref.watch(importedLikesProvider);
    final storage = ref.watch(storageServiceProvider);
    final offline = ref.watch(libraryProvider.select((state) => state.offlineMode));
    final query = widget.query.trim().toLowerCase();
    return playlist.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => Center(
        child: TextButton(
          onPressed: () => ref.invalidate(importedLikesProvider),
          child: const Text('Retry loading imported songs'),
        ),
      ),
      data: (list) {
        if (offline) return const Center(child: Text('Turn off Offline mode to refresh imported songs.'));
        if (list == null || list.tracks.isEmpty) {
          return const Center(child: Text('Use Add to app in your Qube Web library.'));
        }
        TrackModel? recording(TrackModel source) =>
            _recording(source, storage) ?? list.recordings[source.videoId];
        final matched = list.tracks.where((track) => recording(track) != null).length;
        final running = list.enabled && list.pending.isNotEmpty;
        final unchecked = list.tracks.any((track) => recording(track) == null &&
            !list.pending.contains(track.videoId) && !list.reviewed.contains(track.videoId));
        final tracks = list.tracks.where((track) =>
            (recording(track) != null) == widget.matchedOnly &&
            (track.title.toLowerCase().contains(query) || track.artist.toLowerCase().contains(query))).toList();
        final review = list.tracks.where((track) =>
            recording(track) == null && list.reviewed.contains(track.videoId)).length;
        final summary = running
            ? '${list.pending.length} queued · Continues when you close the app'
            : list.pending.isNotEmpty
                ? 'Paused · ${list.pending.length} queued'
                : '$review need review';
        return Column(
          children: [
            ListTile(
              title: Text('$matched of ${list.tracks.length} matched'),
              subtitle: Text(_status ?? summary),
              trailing: running || list.pending.isNotEmpty || unchecked
                  ? TextButton(
                      onPressed: _changingJob ? null : () => _changeMatching(!running),
                      child: Text(running ? 'Pause' : list.pending.isNotEmpty ? 'Resume' : 'Match songs'),
                    )
                  : null,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async { await ref.refresh(importedLikesProvider.future); },
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: tracks.isEmpty ? 1 : tracks.length,
                  itemBuilder: (context, index) {
                    if (tracks.isEmpty) {
                      return ListTile(title: Text(
                        query.isNotEmpty ? 'No songs match your search.'
                            : widget.matchedOnly ? 'Matched songs will appear here.' : 'No unresolved songs.',
                      ));
                    }
                    final source = tracks[index];
                    final track = recording(source);
                    if (track != null) {
                      return TrackTile(
                        track: track,
                        allowAutoDownloadOnLike: false,
                        onTap: () => _openTrack(source, matched: track),
                      );
                    }
                    return ListTile(
                      leading: const Icon(Icons.music_note_outlined),
                      title: Text(source.title),
                      subtitle: Text(source.artist),
                      trailing: _busyTracks.contains(source.videoId)
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.search_rounded),
                      onTap: () => _openTrack(source),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

