import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Decorative motion that follows playback state and progress.
class PlaybackWave extends StatefulWidget {
  const PlaybackWave({super.key, required this.progress, required this.playing});

  final double progress;
  final bool playing;

  @override
  State<PlaybackWave> createState() => _PlaybackWaveState();
}

class _PlaybackWaveState extends State<PlaybackWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  );

  void _syncAnimation() {
    if (widget.playing && !MediaQuery.disableAnimationsOf(context)) {
      if (!_phase.isAnimating) _phase.repeat();
    } else {
      _phase.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant PlaybackWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) _syncAnimation();
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        height: 14,
        child: CustomPaint(
          painter: _WavePainter(_phase, widget.progress, widget.playing),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.phase, this.progress, this.playing) : super(repaint: phase);

  final Animation<double> phase;
  final double progress;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final wave = Path();
    final secondary = Path();
    final height = playing ? 3.4 : 1.8;
    final rotation = phase.value * math.pi * 2;
    for (double x = 0; x <= size.width; x += 2) {
      final fraction = x / size.width;
      final taper = math.sin(fraction * math.pi);
      final first = 7 + math.sin(x / 7 - rotation) * height * taper;
      final second = 7 + math.sin(x / 10 + rotation + 1) * height * taper;
      if (x == 0) {
        wave.moveTo(x, first);
        secondary.moveTo(x, second);
      } else {
        wave.lineTo(x, first);
        secondary.lineTo(x, second);
      }
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(wave, paint..color = Colors.white24);
    canvas.drawPath(secondary, paint..color = Colors.white12);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    canvas.drawPath(secondary, paint..color = const Color(0xFF4AAADA));
    canvas.drawPath(wave, paint..color = AppTheme.accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.progress != progress ||
      oldDelegate.playing != playing;
}
