import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/playlist_model.dart';
import '../../providers/download_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../widgets/track_tile.dart';
import 'login_screen.dart';

class CloudLibraryScreen extends ConsumerStatefulWidget {
  const CloudLibraryScreen({super.key});

  @override
  ConsumerState<CloudLibraryScreen> createState() => _CloudLibraryScreenState();
}

class _CloudLibraryScreenState extends ConsumerState<CloudLibraryScreen> {
  static final _webPlayer = Uri.tryParse(
    const String.fromEnvironment('QUBE_WEB_PLAYER_URL'),
  );
  final _playlistName = TextEditingController();
  final _playlistJson = TextEditingController();
  late final _catalog = ref.read(youtubeServiceProvider).catalog;
  Map<String, dynamic> _library = const {};
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (_catalog.signedIn) _perform(_refresh);
  }

  @override
  void dispose() {
    _playlistName.dispose();
    _playlistJson.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final data = error is DioException ? error.response?.data : null;
      final message = data is Map ? data['message'] : null;
      _message = message is String ? message : 'Could not complete the cloud request.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final data = await _catalog.library();
    if (mounted) setState(() => _library = data);
  }

  Future<void> _openWebPlayer(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The browser may be unavailable on the device.
    }
    if (mounted) {
      setState(() => _message = 'Could not open the Qube web player.');
    }
  }

  Future<void> _syncToLocal() => _perform(() async {
    final data = await _catalog.library();
    if (!mounted) return;
    setState(() => _library = data);
    final cloudLikes = _catalog.decodeTracks(data['likes']);
    final rawPlaylists = data['playlists'];
    final cloudPlaylists = <PlaylistModel>[
      if (rawPlaylists is List)
        for (final item in rawPlaylists.whereType<Map<String, dynamic>>())
          if (item['id'] is String && (item['id'] as String).isNotEmpty)
            if (_catalog.decodeTracks(item['tracks']) case final decoded
                when decoded.isNotEmpty)
              PlaylistModel(
                id: 'cloud:${item['id']}',
                name: (item['name'] as String?) ?? 'Cloud Playlist',
                tracks: decoded,
                createdAt: DateTime.now(),
              ),
    ];
    final result = await ref.read(libraryProvider.notifier).syncCloudLibrary(
          cloudLikes: cloudLikes,
          cloudPlaylists: cloudPlaylists,
        );
    if (mounted) {
      _message =
          'Synced ${result.addedLikes} likes and ${result.addedPlaylists} playlists (local likes & downloads preserved).';
    }
  });

  Future<void> _authenticate() async {
    final signedIn = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
    if (mounted && signedIn == true) await _perform(_refresh);
  }

  Future<void> _uploadDeviceLibrary() => _perform(() async {
    final device = ref.read(libraryProvider);
    final current = await _catalog.library();
    final cloudIds = {
      if (current['playlists'] case final List playlists)
        for (final item in playlists.whereType<Map<String, dynamic>>())
          item['id'],
    };
    for (final track in device.likedTracks) {
      await _catalog.syncLike(track, true);
    }
    for (final playlist in device.playlists) {
      if (playlist.id.startsWith('cloud:') || cloudIds.contains(playlist.id)) continue;
      await _catalog.publishPlaylist(playlist.id, playlist.name, playlist.tracks);
    }
    await _refresh();
    if (mounted) _message = 'Device likes and playlists uploaded to this Qube account.';
  });

  Future<void> _importPreviousDeviceLibrary() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import previous device library?'),
        content: const Text(
          'Bring the old device likes, playlists, downloads and recent plays into this account’s local library.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Import')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _perform(() async {
      await ref.read(storageServiceProvider).importPreviousDeviceLibrary();
      if (!mounted) return;
      ref.read(libraryProvider.notifier).refreshLocalLibrary();
      ref.read(downloadProvider.notifier).refresh();
      _message = 'Previous device library imported. Tap Upload device library to share likes and playlists with Qube Web.';
    });
  }

  Future<void> _saveQueue() => _perform(() async {
    final state = ref.read(playerStateProvider);
    final ids = state.queue.map((track) => track.backendId).toList();
    if (ids.isEmpty || state.currentIndex < 0 || ids.any((id) => id == null)) {
      _message = 'Play a queue of Qube catalog songs before saving it.';
      return;
    }
    await _catalog.saveQueue(ids.cast<String>(), state.currentIndex);
    if (mounted) _message = 'Queue saved.';
  });

  Future<void> _playSavedQueue() => _perform(() async {
    final data = await _catalog.queue();
    if (!mounted) return;
    final tracks = _catalog.decodeTracks(data['tracks']);
    if (tracks.isEmpty) {
      _message = 'Your cloud queue is empty.';
      return;
    }
    await ref.read(playerStateProvider.notifier).playQueue(
      tracks, initialIndex: data['currentIndex'] as int? ?? 0,
    );
  });

  Future<void> _importPlaylist() => _perform(() async {
    final name = _playlistName.text.trim();
    List<Object?>? tracks;
    try {
      final value = jsonDecode(_playlistJson.text);
      if (value is List) tracks = value.cast<Object?>();
    } on FormatException {
      // Show the required input format below.
    }
    if (name.isEmpty || tracks == null || tracks.isEmpty || tracks.length > 500) {
      _message = 'Enter a playlist name and a JSON array with 1 to 500 songs.';
      return;
    }
    final result = await _catalog.importPlaylist(name, tracks);
    if (!mounted) return;
    await ref.read(libraryProvider.notifier).saveImportedPlaylist(
      result['id'] as String, name, _catalog.decodeTracks(result['tracks']),
    );
    if (!mounted) return;
    _playlistName.clear();
    _playlistJson.clear();
    await _refresh();
    if (mounted) _message = 'Playlist imported.';
  });

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(libraryProvider.select((state) => state.offlineMode));
    final enabled = !_busy && !offline;
    final likes = _catalog.decodeTracks(_library['likes']);
    final rawHistory = _library['history'];
    final history = _catalog.decodeTracks(
      rawHistory is List
          ? rawHistory.whereType<Map<String, dynamic>>().map((entry) => entry['track']).toList()
          : const [],
    );
    final cloudPlaylists = _library['playlists'];
    final webPlayer = _webPlayer;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloud library'),
        actions: [
          if (_catalog.signedIn)
            TextButton(
              onPressed: _busy ? null : () => _perform(() async {
                try {
                  await _catalog.signOut();
                } finally {
                  if (mounted) setState(() => _library = const {});
                }
              }),
              child: const Text('Sign out'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (webPlayer != null &&
              webPlayer.scheme == 'https' &&
              webPlayer.host.isNotEmpty &&
              webPlayer.userInfo.isEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.open_in_browser),
              title: const Text('Open Qube web player'),
              subtitle: const Text('Sign in with your Qube account in the browser'),
              onTap: enabled ? () => _openWebPlayer(webPlayer) : null,
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_message case final message?)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
          if (offline) const Text('Turn off Offline Mode to use the cloud library.'),
          if (!_catalog.signedIn) ...[
            FilledButton(
              onPressed: enabled ? _authenticate : null,
              child: const Text('Sign in or create account'),
            ),
          ] else ...[
            if (ref.watch(storageServiceProvider).canImportPreviousDeviceLibrary)
              ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('Import previous device library'),
                onTap: _busy ? null : _importPreviousDeviceLibrary,
              ),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: enabled ? () => _perform(_refresh) : null,
                  child: const Text('Refresh')),
              OutlinedButton(onPressed: enabled ? _syncToLocal : null,
                  child: const Text('Sync to local')),
              OutlinedButton(onPressed: enabled ? _uploadDeviceLibrary : null,
                  child: const Text('Upload device library')),
              OutlinedButton(onPressed: enabled ? _saveQueue : null,
                  child: const Text('Save queue')),
              FilledButton(onPressed: enabled ? _playSavedQueue : null,
                  child: const Text('Play saved queue')),
            ]),
            const SizedBox(height: 16),
            Text('Cloud likes', style: Theme.of(context).textTheme.titleLarge),
            if (likes.isEmpty) const Text('Songs liked while signed in appear here.'),
            for (final (index, track) in likes.indexed)
              TrackTile(
                track: track,
                onTap: () => ref.read(playerStateProvider.notifier)
                    .playQueue(likes, initialIndex: index),
              ),
            const Divider(height: 36),
            Text('Cloud listening history', style: Theme.of(context).textTheme.titleLarge),
            if (history.isEmpty) const Text('Your cloud playback history will appear here.'),
            for (final (index, track) in history.indexed)
              TrackTile(
                track: track,
                onTap: () => ref.read(playerStateProvider.notifier)
                    .playQueue(history, initialIndex: index),
              ),
            const Divider(height: 36),
            Text('Cloud playlists', style: Theme.of(context).textTheme.titleLarge),
            if (cloudPlaylists is List)
              for (final item in cloudPlaylists.whereType<Map<String, dynamic>>())
                ExpansionTile(
                  title: Text(item['name'] as String? ?? 'Playlist'),
                  children: [
                    if (_catalog.decodeTracks(item['tracks']) case final tracks)
                      for (final (index, track) in tracks.indexed)
                        TrackTile(
                          track: track,
                          onTap: () => ref.read(playerStateProvider.notifier)
                              .playQueue(tracks, initialIndex: index),
                        ),
                  ],
                ),
            const Divider(height: 36),
            Text('Import a playlist', style: Theme.of(context).textTheme.titleLarge),
            TextField(
              controller: _playlistName,
              decoration: const InputDecoration(labelText: 'Playlist name'),
            ),
            TextField(
              controller: _playlistJson,
              minLines: 3, maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Playlist JSON',
                hintText: '[{"title":"Song","artist":"Artist","durationSeconds":180}]',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: enabled ? _importPlaylist : null,
              child: const Text('Import playlist'),
            ),
          ],
        ],
      ),
    );
  }
}
