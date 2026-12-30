import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/audio_manager.dart';
import '../services/playlist_manager.dart';
import '../theme/app_colors.dart';
import '../utils/image_utils.dart';
import 'karaoke_view.dart';
import 'player/karaoke_button.dart';
import 'player/player_bottom_sheets.dart';
import 'player/player_controls.dart';
import 'player/player_progress_bar.dart';
import 'player/player_queue_sheet.dart';
import 'song_artwork.dart';

class FullPlayer extends StatefulWidget {
  static const double artworkRadius = 16;

  /// Color de fondo inicial, para que coincida con el mini reproductor.
  final Color? initialColor;

  /// Lo usa la animación de apertura para saber a dónde llevar la portada.
  final Key? artworkKey;

  /// Si se indica, la portada solo se muestra con la animación terminada.
  final Animation<double>? artworkTransition;

  const FullPlayer({super.key, this.initialColor, this.artworkKey, this.artworkTransition});

  @override
  State<FullPlayer> createState() => _FullPlayerState();
}

class _FullPlayerState extends State<FullPlayer> {
  late Color _bgColor = widget.initialColor ?? const Color(0xFF121212);
  int? _lastSongId;
  bool _isQueueExpanded = false;
  bool _showKaraoke = false;
  double _artworkSize = 0;

  Future<void> _updateColor(int songId, String? artworkUrl) async {
    _lastSongId = songId;
    final color = await ImageUtils.getDominantColor(songId, imageUrl: artworkUrl);
    // Puede haber cambiado la canción mientras se calculaba.
    if (mounted && _lastSongId == songId) setState(() => _bgColor = color);
  }

  /// Prepara las portadas de la canción anterior y la siguiente, para que al
  /// cambiar ya estén listas.
  void _precacheNeighbors() {
    if (!mounted || _artworkSize <= 0) return;
    final manager = context.read<AudioManager>();
    final player = manager.audioPlayer;
    for (final index in {player.nextIndex, player.previousIndex}) {
      if (index == null || index < 0 || index >= manager.queue.length) continue;
      final url = manager.simulatedMetadata[manager.queue[index].data]?['artworkUrl']?.toString();
      SongArtwork.precache(context, url, PlayerArtwork.thumbnailSize);
      SongArtwork.precache(context, url, _artworkSize);
    }
  }

  void _showOptions(String title, String artist, String? artworkUrl) {
    final song = context.read<AudioManager>().currentSong;
    if (song == null) return;
    PlayerBottomSheets.showOptions(
      context,
      song,
      title,
      artist,
      SongArtwork(songId: song.id, artworkUrl: artworkUrl, size: 56, radius: 0),
      context.read<PlaylistManager>(),
    );
  }

  void _showPlaylists() {
    final song = context.read<AudioManager>().currentSong;
    if (song != null) PlayerBottomSheets.showPlaylists(context, song, context.read<PlaylistManager>());
  }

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
        artist: m.displayArtist(song),
        artwork: metadata?['artworkUrl']?.toString(),
      );
    });
    if (song == null) return const SizedBox.shrink();
    if (song.id != _lastSongId) {
      unawaited(_updateColor(song.id, song.artwork));
      // Después de la animación de apertura o del cambio, para no estorbarle.
      Future.delayed(const Duration(milliseconds: 500), _precacheNeighbors);
    }

    final isFavorite = context.select<PlaylistManager, bool>((p) => p.isFavorite(song.path));

    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_bgColor, Color.lerp(_bgColor, Colors.black, 0.6)!],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          leading: IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 34, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text(
            'Reproduciendo',
            style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w500),
          ),
          actions: [
            IconButton(
              tooltip: 'Opciones',
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
              onPressed: () => _showOptions(song.title, song.artist, song.artwork),
            ),
          ],
        ),
        body: Stack(
          children: [
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    // Ocupa lo que sobre: en pantallas bajas la portada se
                    // achica en vez de desbordar los controles.
                    Expanded(
                      child: Center(
                        child: LayoutBuilder(
                          builder: (context, constraints) => _buildArtwork(
                            size: math.min(constraints.maxWidth, math.max(0, constraints.maxHeight - 24)),
                            songId: song.id,
                            path: song.path,
                            title: song.title,
                            artist: song.artist,
                            artworkUrl: song.artwork,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            layoutBuilder: (current, previous) =>
                                Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                            child: Column(
                              key: ValueKey(song.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white70, fontSize: 16),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: isFavorite ? 'Quitar de favoritos' : 'Agregar a favoritos',
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                            child: Icon(
                              isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              key: ValueKey(isFavorite),
                              color: isFavorite ? AppColors.accent : Colors.white,
                              size: 28,
                            ),
                          ),
                          onPressed: () => context.read<PlaylistManager>().toggleFavorite(song.path),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const PlayerProgressBar(),
                    const SizedBox(height: 8),
                    const PlayerControls(),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: 'Compartir',
                          icon: const Icon(Icons.ios_share_rounded, color: Colors.white70, size: 22),
                          onPressed: () => Share.shareXFiles([XFile(song.path)], text: 'Escucha ${song.title}!'),
                        ),
                        KaraokeButton(
                          isActive: _showKaraoke,
                          onTap: () => setState(() => _showKaraoke = !_showKaraoke),
                        ),
                        IconButton(
                          tooltip: 'Agregar a playlist',
                          icon: const Icon(Icons.playlist_add_rounded, color: Colors.white70, size: 28),
                          onPressed: _showPlaylists,
                        ),
                      ],
                    ),
                    // Espacio para la pestaña de la cola.
                    SizedBox(height: MediaQuery.sizeOf(context).height * 0.08 + 8),
                  ],
                ),
              ),
            ),
            PlayerQueueSheet(
              isExpanded: _isQueueExpanded,
              bgColor: _bgColor,
              onToggle: () => setState(() => _isQueueExpanded = !_isQueueExpanded),
              onDragUpdate: (details) {
                if (details.primaryDelta! > 10) {
                  setState(() => _isQueueExpanded = false);
                } else if (details.primaryDelta! < -10) {
                  setState(() => _isQueueExpanded = true);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildArtwork({
    required double size,
    required int songId,
    required String path,
    required String title,
    required String artist,
    required String? artworkUrl,
  }) {
    _artworkSize = size;
    return _ArtworkVisibility(
      key: widget.artworkKey,
      transition: widget.artworkTransition,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FullPlayer.artworkRadius),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 12)),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(FullPlayer.artworkRadius),
          child: Stack(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: PlayerArtwork(
                  key: ValueKey((songId, artworkUrl)),
                  songId: songId,
                  artworkUrl: artworkUrl,
                  size: size,
                ),
              ),
              if (_showKaraoke)
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: KaraokeView(
                      songPath: path,
                      artist: artist,
                      title: title,
                      positionStream: context.read<AudioManager>().audioPlayer.positionStream,
                      onClose: () => setState(() => _showKaraoke = false),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Oculta la portada mientras la animación de apertura mueve su propia copia.
class _ArtworkVisibility extends StatelessWidget {
  final Animation<double>? transition;
  final Widget child;

  const _ArtworkVisibility({super.key, required this.transition, required this.child});

  @override
  Widget build(BuildContext context) {
    final transition = this.transition;
    if (transition == null) return child;
    return AnimatedBuilder(
      animation: transition,
      child: child,
      builder: (context, child) => Opacity(opacity: transition.value >= 1 ? 1 : 0, child: child),
    );
  }
}
