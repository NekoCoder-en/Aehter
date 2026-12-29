import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../services/playlist_manager.dart';
import '../theme/app_colors.dart';
import '../utils/image_utils.dart';
import 'player_route.dart';
import 'song_artwork.dart';

/// Tarjeta flotante con la canción actual. Tocarla o deslizarla hacia arriba
/// abre el reproductor completo.
class MiniPlayer extends StatefulWidget {
  static const double height = 64;
  static const double radius = 18;

  const MiniPlayer({super.key});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  final GlobalKey _cardKey = GlobalKey();
  Color _bgColor = const Color(0xFF2C2C2C);
  int? _lastSongId;
  double _dragDistance = 0;
  bool _isOpen = false;

  Future<void> _updateColor(int songId, String? artworkUrl) async {
    _lastSongId = songId;
    final color = await ImageUtils.getDominantColor(songId, imageUrl: artworkUrl);
    // Puede haber cambiado la canción mientras se calculaba.
    if (mounted && _lastSongId == songId) setState(() => _bgColor = color);
  }

  Future<void> _open() async {
    final card = _cardKey.currentContext?.findRenderObject();
    if (_isOpen || card is! RenderBox || !card.hasSize) return;
    _isOpen = true;
    try {
      await openFullPlayer(
        context,
        from: card.localToGlobal(Offset.zero) & card.size,
        color: () => _bgColor,
      );
    } finally {
      _isOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final (songId, artworkUrl) = context.select<AudioManager, (int?, String?)>((m) {
      final song = m.currentSong;
      return (song?.id, song == null ? null : m.simulatedMetadata[song.data]?['artworkUrl']?.toString());
    });
    if (songId == null) return const SizedBox.shrink();
    if (songId != _lastSongId) unawaited(_updateColor(songId, artworkUrl));

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: GestureDetector(
        onTap: _open,
        onVerticalDragStart: (_) => _dragDistance = 0,
        onVerticalDragUpdate: (details) {
          _dragDistance += details.delta.dy;
          if (_dragDistance < -12) _open();
        },
        child: AnimatedContainer(
          key: _cardKey,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
          height: MiniPlayer.height,
          decoration: BoxDecoration(
            color: _bgColor,
            borderRadius: BorderRadius.circular(MiniPlayer.radius),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 6)),
            ],
          ),
          child: const Material(type: MaterialType.transparency, child: MiniPlayerContent()),
        ),
      ),
    );
  }
}

/// Contenido de la tarjeta. También lo usa la animación de apertura, sin
/// portada, para desvanecerlo mientras la tarjeta crece.
class MiniPlayerContent extends StatelessWidget {
  static const Offset artworkOffset = Offset(8, 8);
  static const double artworkRadius = 10;

  final bool showArtwork;

  const MiniPlayerContent({super.key, this.showArtwork = true});

  @override
  Widget build(BuildContext context) {
    final song = context.select<AudioManager, ({int id, String path, String title, String artist, String? artwork})?>((m) {
      final song = m.currentSong;
      if (song == null) return null;
      final metadata = m.simulatedMetadata[song.data];
      return (
        id: song.id,
        path: song.data,
        title: m.displayTitle(song),
        artist: metadata?['artist']?.toString() ?? song.artist ?? 'Desconocido',
        artwork: metadata?['artworkUrl']?.toString(),
      );
    });
    if (song == null) return const SizedBox.shrink();
    final audioManager = context.read<AudioManager>();

    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(artworkOffset.dx, artworkOffset.dy, 6, 8),
          child: Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: Row(
                    key: ValueKey(song.id),
                    children: [
                      if (showArtwork)
                        SongArtwork(
                          songId: song.id,
                          artworkUrl: song.artwork,
                          size: PlayerArtwork.thumbnailSize,
                          radius: artworkRadius,
                        )
                      else
                        const SizedBox.square(dimension: PlayerArtwork.thumbnailSize),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Selector<PlaylistManager, bool>(
                selector: (_, playlists) => playlists.isFavorite(song.path),
                builder: (context, isFavorite, _) => _MiniButton(
                  tooltip: isFavorite ? 'Quitar de favoritos' : 'Agregar a favoritos',
                  icon: isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFavorite ? AppColors.accent : Colors.white70,
                  size: 22,
                  onPressed: () => context.read<PlaylistManager>().toggleFavorite(song.path),
                ),
              ),
              StreamBuilder<bool>(
                stream: audioManager.audioPlayer.playingStream,
                initialData: audioManager.audioPlayer.playing,
                builder: (context, snapshot) {
                  final playing = snapshot.data ?? false;
                  return _MiniButton(
                    tooltip: playing ? 'Pausar' : 'Reproducir',
                    icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 32,
                    onPressed: audioManager.togglePlayPause,
                  );
                },
              ),
              _MiniButton(
                tooltip: 'Siguiente',
                icon: Icons.skip_next_rounded,
                size: 28,
                onPressed: audioManager.playNext,
              ),
            ],
          ),
        ),
        Positioned(left: 14, right: 14, bottom: 0, child: _MiniProgressBar(audioManager: audioManager)),
      ],
    );
  }
}

class _MiniButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback onPressed;

  const _MiniButton({
    required this.tooltip,
    required this.icon,
    required this.size,
    required this.onPressed,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 42, height: 48),
      iconSize: size,
      // Cambio suave entre play/pausa y corazón lleno/vacío.
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
        child: Icon(icon, key: ValueKey(icon), color: color),
      ),
      onPressed: onPressed,
    );
  }
}

/// Progreso delgado y no interactivo. El StreamBuilder se queda aquí para no
/// reconstruir la tarjeta con cada avance.
class _MiniProgressBar extends StatelessWidget {
  final AudioManager audioManager;

  const _MiniProgressBar({required this.audioManager});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: StreamBuilder<Duration>(
        stream: audioManager.audioPlayer.positionStream,
        initialData: audioManager.audioPlayer.position,
        builder: (context, snapshot) {
          final position = snapshot.data ?? Duration.zero;
          final duration = audioManager.audioPlayer.duration ?? Duration.zero;
          final progress =
              duration.inMilliseconds > 0 ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0) : 0.0;
          return LinearProgressIndicator(
            value: progress,
            minHeight: 2,
            borderRadius: BorderRadius.circular(2),
            backgroundColor: Colors.white.withValues(alpha: 0.12),
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primary),
          );
        },
      ),
    );
  }
}
