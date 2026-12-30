import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../theme/app_colors.dart';

/// Barras de la canción que suena: se mueven al reproducir y se quedan quietas
/// en pausa.
///
/// Se dibujan 10 veces por segundo con un temporizador. Con una animación
/// normal la pantalla se redibujaba 60 o 120 veces por segundo todo el tiempo
/// que sonaba música, y eso hacía lenta toda la app.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key});

  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> {
  final ValueNotifier<int> _frame = ValueNotifier(0);
  late final StreamSubscription<PlayerState> _subscription;
  Timer? _timer;
  bool _playing = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _subscription = context.read<AudioManager>().audioPlayer.playerStateStream.listen((state) {
      _playing = state.playing && state.processingState != ProcessingState.completed;
      _update();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // false si Inicio no es la pestaña visible o hay otra pantalla encima.
    _visible = TickerMode.of(context);
    _update();
  }

  void _update() {
    if (_playing && _visible) {
      _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
        // Con la app en segundo plano no hay nada que dibujar.
        if (SchedulerBinding.instance.framesEnabled) _frame.value++;
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subscription.cancel();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(size: const Size(18, 16), painter: _BarsPainter(_frame)),
    );
  }
}

class _BarsPainter extends CustomPainter {
  // Velocidad y desfase de cada barra.
  static const List<(double, double)> _bars = [(0.8, 0.0), (1.05, 1.9), (0.65, 3.6), (1.2, 5.1)];

  final ValueNotifier<int> frame;

  _BarsPainter(this.frame) : super(repaint: frame);

  @override
  void paint(Canvas canvas, Size size) {
    const barWidth = 3.0;
    final gap = (size.width - barWidth * _bars.length) / (_bars.length - 1);
    final paint = Paint()..color = AppColors.primary;

    for (int i = 0; i < _bars.length; i++) {
      final (speed, phase) = _bars[i];
      final wave = (math.sin(frame.value * speed + phase) + 1) / 2;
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
  bool shouldRepaint(_BarsPainter oldDelegate) => oldDelegate.frame != frame;
}
