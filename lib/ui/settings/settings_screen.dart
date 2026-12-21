import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/audio_quality.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/recommendation_service.dart';
import 'cloud_library_screen.dart';
import 'login_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static void open(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  Future<void> _save(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the change. Try again.')),
      );
    }
  }

  Future<void> _chooseQuality(
    BuildContext context, {
    required String title,
    required AudioQuality current,
    required Future<void> Function(AudioQuality) save,
  }) async {
    final selected = await showDialog<AudioQuality>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(title),
        children: [
          for (final quality in AudioQuality.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, quality),
              child: Row(
                children: [
                  Expanded(child: Text(_qualityLabel(quality))),
                  if (quality == current) const Icon(Icons.check_rounded),
                ],
              ),
            ),
        ],
      ),
    );
    if (selected != null && selected != current && context.mounted) {
      await _save(context, () => save(selected));
    }
  }

  String _qualityLabel(AudioQuality quality) => quality == AudioQuality.best
      ? quality.label
      : '${quality.label} · ${quality.targetKbps} kbps target';

  Future<void> _openAccount(
    BuildContext context, {
    required bool configured,
    required bool signedIn,
    required bool offline,
  }) async {
    if (!configured) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Connect your Qube server'),
          content: const SelectableText(
            'Build Qube with your backend’s HTTPS address. Use the same backend as Qube Web.\n\n'
            '--dart-define=QUBE_API_BASE_URL=https://your-qube-server.example',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (offline && !signedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Turn off Offline mode to sign in.')),
      );
      return;
    }
    if (!signedIn) {
      final authenticated = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
      if (authenticated != true || !context.mounted) return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const CloudLibraryScreen()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (offline, hasHistory, downloadOnLike, streamingQuality, downloadQuality) =
        ref.watch(
      libraryProvider.select(
        (state) => (
          state.offlineMode,
          state.searchHistory.isNotEmpty,
          state.downloadOnLike,
          state.streamingQuality,
          state.downloadQuality,
        ),
      ),
    );
    final autoplay =
        ref.watch(playerStateProvider.select((state) => state.autoplayEnabled));
    final library = ref.read(libraryProvider.notifier);
    final player = ref.read(playerStateProvider.notifier);
    final catalog = ref.watch(youtubeServiceProvider).catalog;
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          StatefulBuilder(
            builder: (context, updateCard) {
              final signedIn = catalog.signedIn;
              final configured = catalog.configured;
              return Card(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  leading: CircleAvatar(
                    backgroundColor: colors.primary.withAlpha(38),
                    foregroundColor: colors.primary,
                    child: Icon(signedIn ? Icons.person_rounded : Icons.person_outline_rounded),
                  ),
                  title: Text(
                    signedIn ? 'Qube account' : 'Sign in to Qube',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    !configured
                        ? 'Connect your Qube server to sign in'
                        : signedIn
                            ? 'Manage cloud likes and playlists'
                            : 'Sync likes and playlists with Qube Web',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await _openAccount(
                      context,
                      configured: configured,
                      signedIn: signedIn,
                      offline: offline,
                    );
                    if (context.mounted) updateCard(() {});
                  },
                ),
              );
            },
            ),
          const ListTile(title: Text('Playback')),
          SwitchListTile(
            secondary: const Icon(Icons.download_for_offline_outlined),
            title: const Text('Offline mode'),
            subtitle: const Text('Play downloaded songs only'),
            value: offline,
            onChanged: (enabled) =>
                _save(context, () => library.setOfflineMode(enabled)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.queue_music_rounded),
            title: const Text('Autoplay'),
            subtitle: const Text('Play similar songs when your queue ends'),
            value: autoplay,
            onChanged: (enabled) =>
                _save(context, () => player.setAutoplay(enabled)),
          ),
          ListTile(
            leading: const Icon(Icons.graphic_eq_rounded),
            title: const Text('Sound quality'),
            subtitle: Text(_qualityLabel(streamingQuality)),
            onTap: () => _chooseQuality(
              context,
              title: 'Sound quality',
              current: streamingQuality,
              save: library.setStreamingQuality,
            ),
          ),
          const Divider(),
          const ListTile(title: Text('Downloads')),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Download quality'),
            subtitle: Text('${_qualityLabel(downloadQuality)} · New downloads only'),
            onTap: () => _chooseQuality(
              context,
              title: 'Download quality',
              current: downloadQuality,
              save: library.setDownloadQuality,
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.favorite_border_rounded),
            title: const Text('Automatically download liked songs'),
            subtitle: const Text('Save new likes when online'),
            value: downloadOnLike,
            onChanged: (enabled) =>
                _save(context, () => library.setDownloadOnLike(enabled)),
          ),
          const Divider(),
          const ListTile(title: Text('Recommendations')),
          SwitchListTile(
            secondary: const Icon(Icons.analytics_outlined),
            title: const Text('Share listening events'),
            subtitle: const Text(
              'Opt-in for recommendations · 90-day retention · Turn off to stop & delete',
            ),
            value: ref.read(eventTrackerProvider).consentEnabled,
            onChanged: (enabled) => _save(context, () async {
              await ref.read(eventTrackerProvider).setConsent(enabled);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      enabled
                          ? 'Listening event collection enabled.'
                          : 'Stopped event collection and cleared pending events.',
                    ),
                  ),
                );
              }
            }),
          ),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Taste preferences'),
            subtitle: const Text(
              'Languages, genres, favorite & blocked artists (cold start)',
            ),
            onTap: () => _editTastePreferences(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: const Text('Reset personalization'),
            subtitle: Builder(builder: (_) {
              final metrics = ref.read(recommendationServiceProvider).metrics;
              return Text(
                'Clear learned taste & blocks · Skip ${(metrics.skipRate * 100).round()}% · '
                'Complete ${(metrics.completionRate * 100).round()}% · ${metrics.lastLatencyMs}ms',
              );
            }),
            onTap: () => _save(context, () async {
              await ref
                  .read(recommendationServiceProvider)
                  .resetPersonalization();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Recommendation profile reset.'),
                ),
              );
            }),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Clear recent searches'),
            enabled: hasHistory,
            onTap: !hasHistory
                ? null
                : () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Clear recent searches?'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && context.mounted) {
                      await _save(context, library.clearSearchHistory);
                    }
                  },
          ),
        ],
      ),
    );
  }

  Future<void> _editTastePreferences(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final service = ref.read(recommendationServiceProvider);
    final current = service.preferences;
    final langs = TextEditingController(text: current.languages.join(', '));
    final genres = TextEditingController(text: current.genres.join(', '));
    final favs =
        TextEditingController(text: current.favoriteArtists.join(', '));
    final blocked =
        TextEditingController(text: current.blockedArtists.join(', '));

    List<String> splitCsv(String raw) => raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Taste preferences'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: langs,
                decoration: const InputDecoration(
                  labelText: 'Preferred languages',
                  hintText: 'Urdu, Punjabi, Hindi, English',
                ),
              ),
              TextField(
                controller: genres,
                decoration: const InputDecoration(
                  labelText: 'Preferred genres / moods',
                  hintText: 'Romantic, Sad, Hip-Hop, Acoustic',
                ),
              ),
              TextField(
                controller: favs,
                decoration: const InputDecoration(
                  labelText: 'Favorite artists',
                  hintText: 'Atif Aslam, Arijit Singh, KR\$NA',
                ),
              ),
              TextField(
                controller: blocked,
                decoration: const InputDecoration(
                  labelText: 'Blocked artists',
                  hintText: 'Comma-separated artists to exclude',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == true) {
      await service.savePreferences(
        TastePreferences(
          languages: splitCsv(langs.text),
          genres: splitCsv(genres.text),
          favoriteArtists: splitCsv(favs.text),
          blockedArtists: splitCsv(blocked.text),
        ),
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Taste preferences saved.')),
        );
      }
    }
    langs.dispose();
    genres.dispose();
    favs.dispose();
    blocked.dispose();
  }
}
