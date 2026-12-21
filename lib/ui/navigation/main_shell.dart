import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/download_provider.dart';
import '../../providers/player_provider.dart';
import '../../services/audio_handler.dart';
import '../home/home_screen.dart';
import '../library/library_screen.dart';
import '../player/video_screen.dart';
import '../search/search_screen.dart';
import 'mini_player.dart';

/// Root 3-tab shell (Home, Search, Library) with floating Mini-Player.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _selectedIndex = 0;
  int _searchVersion = 0;
  String? _searchQuery;

  void _openSearch(String query) {
    setState(() {
      _selectedIndex = 1;
      _searchQuery = query;
      _searchVersion++;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PlaybackFailure?>(
      playerStateProvider.select((state) => state.failure),
      (prev, failure) {
        if (failure != null && failure != prev) {
          final video = failure.video;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(failure.message),
              action: failure.canRetry
                  ? SnackBarAction(
                      label: 'Retry',
                      onPressed: () => ref
                          .read(playerStateProvider.notifier)
                          .retryCurrentTrack(),
                    )
                  : video == null
                      ? null
                      : SnackBarAction(
                          label: 'Watch video',
                          onPressed: () =>
                              VideoScreen.open(context, ref, video),
                        ),
            ),
          );
        }
      },
    );

    ref.listen<DownloadState>(downloadProvider, (prev, next) {
      if (next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(next.errorMessage!)),
        );
      }
    });

    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          HomeScreen(onSearch: _openSearch),
          SearchScreen(
              key: ValueKey(_searchVersion), initialQuery: _searchQuery),
          LibraryScreen(active: _selectedIndex == 2),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MiniPlayer(),
          BottomNavigationBar(
            currentIndex: _selectedIndex,
            onTap: (index) => setState(() => _selectedIndex = index),
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.home_outlined),
                activeIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.search_rounded),
                activeIcon: Icon(Icons.search_rounded),
                label: 'Search',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.library_music_outlined),
                activeIcon: Icon(Icons.library_music_rounded),
                label: 'Library',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
