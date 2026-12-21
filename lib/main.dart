import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_constants.dart';
import 'core/theme/app_theme.dart';
import 'providers/player_provider.dart';
import 'services/audio_handler.dart';
import 'services/storage_service.dart';
import 'services/youtube_service.dart';
import 'ui/navigation/main_shell.dart';
import 'ui/settings/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  await StorageService.instance.init();

  final youtubeService = YoutubeService();
  final savedToken = StorageService.instance.savedAuthToken;
  final savedAccountId = StorageService.instance.savedAccountId;
  if (savedToken != null &&
      savedToken.isNotEmpty &&
      savedAccountId != null &&
      savedAccountId.isNotEmpty) {
    youtubeService.catalog.restoreSession(
      token: savedToken,
      accountId: savedAccountId,
    );
  }
  final initialStorage = savedAccountId != null &&
          youtubeService.catalog.signedIn
      ? await StorageService.forAccount(savedAccountId)
      : StorageService.instance;
  final audioHandler = await AudioService.init<PulseAudioHandler>(
    builder: () => PulseAudioHandler(
      youtubeService: youtubeService,
      storageService: initialStorage,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: AppConstants.notificationChannelId,
      androidNotificationChannelName: AppConstants.notificationChannelName,
      androidNotificationIcon: 'drawable/ic_notification',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );

  runApp(QubeApp(youtubeService: youtubeService, audioHandler: audioHandler));
}

class QubeApp extends StatefulWidget {
  const QubeApp({
    required this.youtubeService,
    required this.audioHandler,
    super.key,
  });

  final YoutubeService youtubeService;
  final PulseAudioHandler audioHandler;

  @override
  State<QubeApp> createState() => _QubeAppState();
}

class _QubeAppState extends State<QubeApp> {
  late Future<StorageService> _storage;

  @override
  void initState() {
    super.initState();
    final account = widget.youtubeService.catalog.account.value;
    _storage = account == null
        ? Future.value(StorageService.instance)
        : StorageService.forAccount(account);
    widget.youtubeService.catalog.account.addListener(_accountChanged);
  }

  @override
  void dispose() {
    widget.youtubeService.catalog.account.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() {
    final account = widget.youtubeService.catalog.account.value;
    final previous = _storage;
    setState(() {
      _storage = _openAccount(previous, account);
    });
  }

  Future<StorageService> _openAccount(Future<StorageService> previous, String? account) async {
    try {
      await previous;
    } catch (_) {
      // A later sign-in can retry opening storage.
    }
    await widget.audioHandler.switchAccount(StorageService.instance);
    if (account == null) return StorageService.instance;
    final storage = await StorageService.forAccount(account);
    await widget.audioHandler.switchAccount(storage);
    return storage;
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.youtubeService.catalog;
    return FutureBuilder<StorageService>(
      key: ObjectKey(_storage),
      future: _storage,
      builder: (context, snapshot) {
        final storage = snapshot.data;
        final account = catalog.account.value;
        final Widget home;
        if (snapshot.hasError) {
          home = Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not open your Qube library.'),
                  TextButton(onPressed: _accountChanged, child: const Text('Retry')),
                ],
              ),
            ),
          );
        } else if (storage == null || storage.accountId != account) {
          home = const Scaffold(body: Center(child: CircularProgressIndicator()));
        } else {
          home = account == null ? const LoginScreen(isEntryPoint: true) : const MainShell();
        }
        return ProviderScope(
          overrides: [
            youtubeServiceProvider.overrideWithValue(widget.youtubeService),
            audioHandlerProvider.overrideWithValue(widget.audioHandler),
            storageServiceProvider.overrideWithValue(storage ?? StorageService.instance),
          ],
          child: MaterialApp(
            title: 'Qube',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: home,
          ),
        );
      },
    );
  }
}
