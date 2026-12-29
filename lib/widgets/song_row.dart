import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../theme/app_colors.dart';
import 'playing_bars.dart';
import 'song_artwork.dart';

/// Fila de la lista de Inicio. Al cambiar de canción solo se reconstruyen la
/// que dejó de sonar y la que empezó.
class SongRow extends StatelessWidget {
  static const double height = 68;

  final SongModel song;
  final String title;
  final String artist;
  final String? artworkUrl;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const SongRow({
    super.key,
    required this.song,
    required this.title,
    required this.artist,
    required this.artworkUrl,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrent = context.select<AudioManager, bool>((m) => m.currentSong?.id == song.id);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            SongArtwork(songId: song.id, artworkUrl: artworkUrl),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isCurrent ? AppColors.primary : Colors.white,
                      fontSize: 15,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (isCurrent)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: PlayingBars(),
              ),
          ],
        ),
      ),
    );
  }
}
