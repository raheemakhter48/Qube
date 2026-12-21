import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../models/track_model.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';

class VideoScreen extends StatefulWidget {
  const VideoScreen({
    super.key,
    required this.track,
    required this.startAt,
  });

  final TrackModel track;
  final Duration startAt;

  static Future<void> open(
    BuildContext context,
    WidgetRef ref,
    TrackModel track, {
    Duration startAt = Duration.zero,
  }) async {
    if (ref.read(libraryProvider).offlineMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Turn off Offline Mode to watch video.')),
      );
      return;
    }
    if (!track.hasYouTubeId) return;
    await ref.read(playerStateProvider.notifier).pause();
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => VideoScreen(track: track, startAt: startAt),
    ));
  }

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  WebViewController? _controller;
  Timer? _loadTimeout;
  bool _loading = true;
  String? _error;
  late int _position = widget.startAt.inSeconds;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    _loadTimeout?.cancel();
    if (!Platform.isAndroid && !Platform.isIOS) {
      _showError('Use YouTube to watch this video on this device.');
      return;
    }

    const androidAppId = 'com.example.music_app';
    const iosBundleId = 'com.example.musicApp';
    final appId = Platform.isAndroid ? androidAppId : iosBundleId;
    final origin = 'https://${appId.toLowerCase()}';
    const params = PlatformWebViewControllerCreationParams();
    final controller = WebViewController.fromPlatformCreationParams(
      Platform.isIOS
          ? WebKitWebViewControllerCreationParams
              .fromPlatformWebViewControllerCreationParams(
              params,
              allowsInlineMediaPlayback: true,
            )
          : params,
    );

    setState(() {
      _controller = controller;
      _loading = true;
      _error = null;
    });

    _loadTimeout = Timer(const Duration(seconds: 18), () {
      _showError('YouTube player took too long to load.');
    });

    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(Colors.black);
      await controller.addJavaScriptChannel(
        'Playback',
        onMessageReceived: (message) {
          if (!mounted || _controller != controller) return;
          if (message.message == 'ready') {
            _loadTimeout?.cancel();
            setState(() => _loading = false);
          } else if (int.tryParse(message.message) case final seconds?) {
            _position = seconds;
          } else {
            _showError('YouTube could not play this video here.');
          }
        },
      );
      if (!mounted || _controller != controller) return;
      await controller.loadHtmlString(_playerHtml(origin), baseUrl: origin);
    } catch (_) {
      if (_controller == controller) {
        _showError('Could not load the YouTube player.');
      }
    }
  }

  String _playerHtml(String origin) {
    // The caller validates the ID. JSON quoting keeps JS arguments separate.
    final videoId = jsonEncode(widget.track.videoId);
    final start = widget.track.isLive ? 0 : _position;
    return '''
<!doctype html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>
  html, body { width: 100%; height: 100%; margin: 0; background: black; }
</style>
</head>
<body>
<div id="player"></div>
<script>
  let player;
  let progressTimer;
  function onYouTubeIframeAPIReady() {
    player = new YT.Player('player', {
      width: '100%',
      height: '100%',
      videoId: $videoId,
      playerVars: { playsinline: 1, start: $start, origin: ${jsonEncode(origin)} },
      events: {
        onReady: () => Playback.postMessage('ready'),
        onError: () => Playback.postMessage('error'),
        onStateChange: event => {
          clearInterval(progressTimer);
          if (event.data === YT.PlayerState.PLAYING) {
            progressTimer = setInterval(() => {
              Playback.postMessage(String(Math.floor(player.getCurrentTime())));
            }, 1000);
          }
        }
      }
    });
  }
  function pauseVideo() {
    if (player && typeof player.pauseVideo === 'function') player.pauseVideo();
  }
</script>
<script src="https://www.youtube.com/iframe_api"
        onerror="Playback.postMessage('error')"></script>
</body>
</html>
''';
  }

  void _showError(String message) {
    if (!mounted) return;
    _loadTimeout?.cancel();
    setState(() {
      _error = message;
      _loading = false;
      _controller = null;
    });
  }

  Future<void> _openYouTube() async {
    try {
      await _controller?.runJavaScript('pauseVideo()');
    } catch (_) {
      // The external link remains available while the player is loading.
    }
    try {
      if (await launchUrl(
        Uri.https('www.youtube.com', '/watch', {
          'v': widget.track.videoId,
          if (!widget.track.isLive && _position > 0) 't': '${_position}s',
        }),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // A device may have no app that handles the link.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open YouTube.')),
    );
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: Text(widget.track.title)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (controller != null)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final height = (constraints.maxWidth * 9 / 16)
                          .clamp(200.0, double.infinity);
                      return SizedBox(
                        height: height,
                        child: WebViewWidget(controller: controller),
                      );
                    },
                  ),
                if (_error case final message?) ...[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(message, textAlign: TextAlign.center),
                  ),
                  if (Platform.isAndroid || Platform.isIOS)
                    TextButton(onPressed: _load, child: const Text('Retry')),
                ],
                TextButton.icon(
                  onPressed: _openYouTube,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open in YouTube'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
