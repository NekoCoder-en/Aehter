import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../../services/audio_manager.dart';
import '../../theme/app_colors.dart';

class PlayerControls extends StatelessWidget {
  const PlayerControls({super.key});

  @override
  Widget build(BuildContext context) {
    final audioManager = context.read<AudioManager>();
    final player = audioManager.audioPlayer;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        StreamBuilder<bool>(
          stream: player.shuffleModeEnabledStream,
          initialData: player.shuffleModeEnabled,
          builder: (context, snapshot) => IconButton(
            tooltip: 'Aleatorio',
            iconSize: 26,
            icon: Icon(Icons.shuffle_rounded, color: snapshot.data! ? AppColors.primary : Colors.white70),
            onPressed: audioManager.toggleShuffle,
          ),
        ),
        IconButton(
          tooltip: 'Anterior',
          iconSize: 44,
          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
          onPressed: audioManager.playPrevious,
        ),
        StreamBuilder<bool>(
          stream: player.playingStream,
          initialData: player.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data!;
            return IconButton(
              tooltip: playing ? 'Pausar' : 'Reproducir',
              style: IconButton.styleFrom(backgroundColor: Colors.white, fixedSize: const Size.square(72)),
              iconSize: 42,
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  key: ValueKey(playing),
                  color: Colors.black,
                ),
              ),
              onPressed: audioManager.togglePlayPause,
            );
          },
        ),
        IconButton(
          tooltip: 'Siguiente',
          iconSize: 44,
          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
          onPressed: audioManager.playNext,
        ),
        StreamBuilder<LoopMode>(
          stream: player.loopModeStream,
          initialData: player.loopMode,
          builder: (context, snapshot) {
            final mode = snapshot.data!;
            return IconButton(
              tooltip: switch (mode) {
                LoopMode.off => 'Repetir',
                LoopMode.all => 'Repitiendo la cola',
                LoopMode.one => 'Repitiendo esta canción',
              },
              iconSize: 26,
              icon: Icon(
                mode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                color: mode == LoopMode.off ? Colors.white70 : AppColors.primary,
              ),
              onPressed: audioManager.toggleLoop,
            );
          },
        ),
      ],
    );
  }
}
