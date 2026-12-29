import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_manager.dart';

class PlayerProgressBar extends StatefulWidget {
  const PlayerProgressBar({super.key});

  @override
  State<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends State<PlayerProgressBar> {
  // Posición elegida mientras se arrastra. El salto se hace al soltar; antes
  // se mandaba uno por cada movimiento y el audio se entrecortaba.
  double? _dragValue;

  static String _format(Duration duration) {
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) return '${duration.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds';
    return '$minutes:$seconds';
  }

  Future<void> _seek(double value) async {
    await context.read<AudioManager>().audioPlayer.seek(Duration(milliseconds: value.round()));
    if (mounted && _dragValue == value) setState(() => _dragValue = null);
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<AudioManager>().audioPlayer;

    return StreamBuilder<Duration>(
      stream: player.positionStream,
      initialData: player.position,
      builder: (context, snapshot) {
        final duration = player.duration ?? Duration.zero;
        final max = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
        final value = (_dragValue ?? snapshot.data!.inMilliseconds.toDouble()).clamp(0.0, max);
        const timeStyle = TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        );

        return Column(
          children: [
            SliderTheme(
              data: SliderThemeData(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6, elevation: 0, pressedElevation: 0),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.2),
                thumbColor: Colors.white,
                overlayColor: Colors.white.withValues(alpha: 0.12),
              ),
              child: Slider(
                padding: const EdgeInsets.symmetric(vertical: 12),
                max: max,
                value: value,
                onChanged: (value) => setState(() => _dragValue = value),
                onChangeEnd: _seek,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_format(Duration(milliseconds: value.round())), style: timeStyle),
                Text(_format(duration), style: timeStyle),
              ],
            ),
          ],
        );
      },
    );
  }
}
