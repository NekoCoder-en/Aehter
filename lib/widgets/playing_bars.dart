import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../theme/app_colors.dart';

/// Barras de la canción que suena: se mueven al reproducir y se quedan quietas
/// en pausa. Solo se repinta este recuadro, no la fila ni la lista, y Flutter
/// detiene la animación cuando Inicio no es la pestaña visible.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key});

  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final StreamSubscription<PlayerState> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = context.read<AudioManager>().audioPlayer.playerStateStream.listen(_onPlayerState);
  }

  void _onPlayerState(PlayerState state) {
    final playing = state.playing && state.processingState != ProcessingState.completed;
    if (playing && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!playing && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(size: const Size(18, 16), painter: _BarsPainter(_controller)),
    );
  }
}

class _BarsPainter extends CustomPainter {
  // Vueltas por ciclo y desfase de cada barra. Las vueltas son enteras para
  // que la animación se repita sin brincos.
  static const List<(int, double)> _bars = [(3, 0.0), (4, 1.9), (2, 3.6), (5, 5.1)];

  final Animation<double> animation;

  _BarsPainter(this.animation) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    const barWidth = 3.0;
    final gap = (size.width - barWidth * _bars.length) / (_bars.length - 1);
    final paint = Paint()..color = AppColors.primary;

    for (int i = 0; i < _bars.length; i++) {
      final (turns, phase) = _bars[i];
      final wave = (math.sin(animation.value * 2 * math.pi * turns + phase) + 1) / 2;
      final height = size.height * (0.25 + 0.75 * wave);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (barWidth + gap), size.height - height, barWidth, height),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter oldDelegate) => oldDelegate.animation != animation;
}
