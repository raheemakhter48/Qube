import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/library_provider.dart';
import '../../services/youtube_playlist_import.dart';

class PlaylistImportScreen extends ConsumerStatefulWidget {
  const PlaylistImportScreen({super.key});

  @override
  ConsumerState<PlaylistImportScreen> createState() => _PlaylistImportScreenState();
}

class _PlaylistImportScreenState extends ConsumerState<PlaylistImportScreen> {
  final _link = TextEditingController();
  final _accessToken = TextEditingController();
  bool _privatePlaylist = false;
  bool _importing = false;
  int _received = 0;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    _accessToken.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    if (_importing || ref.read(libraryProvider).offlineMode) return;
    if (_privatePlaylist && _accessToken.text.trim().isEmpty) {
      setState(() {
        _error = 'Enter your authorized YouTube OAuth token to import a private playlist.';
      });
      return;
    }
    final link = _link.text;
    final library = ref.read(libraryProvider.notifier);
    setState(() {
      _importing = true;
      _received = 0;
      _error = null;
    });
    try {
      final importer = YoutubePlaylistImport();
      final playlist = _privatePlaylist
          ? await importer.fetchAuthorizedPrivate(
              link,
              accessToken: _accessToken.text,
              onProgress: (count) {
                if (mounted) setState(() => _received = count);
              },
            )
          : await importer.fetch(link, onProgress: (count) {
              if (mounted) setState(() => _received = count);
            });
      if (!mounted) return;
      await library.saveYoutubePlaylist(playlist);
      if (mounted) {
        _accessToken.clear();
        Navigator.pop(context, playlist.id);
      }
    } on DioException catch (error) {
      if (!mounted) return;
      final status = error.response?.statusCode;
      if (_privatePlaylist && status == 401) _accessToken.clear();
      setState(() {
        _error = switch (status) {
          401 => 'The YouTube token expired or is invalid. Enter a new token.',
          403 => 'YouTube refused access. Check the account and playlist permission.',
          404 => 'YouTube could not find this playlist for the selected account.',
          _ => 'Could not complete the playlist import. Try again.',
        };
      });
    } on FormatException {
      if (mounted) setState(() => _error = 'Check the playlist link and try again.');
    } catch (_) {
      if (mounted) setState(() {
        _error = 'Could not import the complete playlist. Check the link, '
            'playlist visibility, and connection, then retry.';
      });
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(libraryProvider.select((state) => state.offlineMode));
    return Scaffold(
      appBar: AppBar(title: const Text('Import YouTube Music playlist')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _link,
            enabled: !_importing,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: _privatePlaylist
                  ? 'Private playlist link'
                  : 'Public playlist link',
              hintText: 'https://music.youtube.com/playlist?list=…',
            ),
            onSubmitted: (_) => _import(),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Private playlist (authorized account)'),
            subtitle: const Text(
              'Requires an authorized YouTube OAuth access token',
            ),
            value: _privatePlaylist,
            onChanged: _importing
                ? null
                : (val) => setState(() {
                      _privatePlaylist = val;
                      _error = null;
                    }),
          ),
          if (_privatePlaylist)
            TextField(
              controller: _accessToken,
              enabled: !_importing,
              obscureText: true,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'YouTube OAuth access token',
                hintText: 'ya29.…',
              ),
            ),
          const SizedBox(height: 16),
          if (_importing) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text('Importing… $_received entries received'),
          ],
          if (offline) const Text('Turn off Offline Mode to import a playlist.'),
          if (_error case final error?) Text(error),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _importing || offline ? null : _import,
            icon: const Icon(Icons.playlist_add_rounded),
            label: Text(_error == null ? 'Import playlist' : 'Retry import'),
          ),
        ],
      ),
    );
  }
}
