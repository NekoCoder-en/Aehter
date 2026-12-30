import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';

/// Portada cuadrada: la guardada por la app, si no la incrustada en el
/// archivo y, si tampoco hay, el ícono de música.
class SongArtwork extends StatelessWidget {
  final int songId;
  final String? artworkUrl;
  final double size;
  final double radius;

  /// Con false no pinta fondo ni ícono mientras carga o si no hay portada.
  final bool showPlaceholder;

  const SongArtwork({
    super.key,
    required this.songId,
    required this.artworkUrl,
    this.size = 52,
    this.radius = 8,
    this.showPlaceholder = true,
  });

  // Decodificar al tamaño en que se ve, no la portada completa.
  static int _cacheWidth(BuildContext context, double size) =>
      (size * MediaQuery.devicePixelRatioOf(context)).round();

  static ImageProvider _fileProvider(String url, int cacheWidth) =>
      ResizeImage(FileImage(File(url.replaceFirst('file://', ''))), width: cacheWidth);

  /// Deja lista en memoria una portada guardada en el teléfono.
  static Future<void> precache(BuildContext context, String? url, double size) async {
    if (url == null || !url.startsWith('file://')) return;
    await precacheImage(_fileProvider(url, _cacheWidth(context, size)), context, onError: (_, _) {});
  }

  @override
  Widget build(BuildContext context) {
    final cacheWidth = _cacheWidth(context, size);
    final url = artworkUrl;

    Widget embedded() => _EmbeddedArtwork(
          songId: songId,
          cacheWidth: cacheWidth,
          querySize: size > 100 ? 800 : 200,
          showPlaceholder: showPlaceholder,
        );

    final Widget image;
    if (url == null) {
      image = embedded();
    } else if (url.startsWith('file://')) {
      image = Image(
        image: _fileProvider(url, cacheWidth),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => embedded(),
      );
    } else {
      image = CachedNetworkImage(
        imageUrl: url,
        memCacheWidth: cacheWidth,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => embedded(),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(
          color: showPlaceholder ? const Color(0xFF242424) : Colors.transparent,
          child: SizedBox.expand(child: image),
        ),
      ),
    );
  }
}

/// Portada grande del reproductor. Debajo lleva la miniatura, que ya está en
/// memoria, para que nunca se vea un hueco mientras carga la grande.
class PlayerArtwork extends StatelessWidget {
  static const double thumbnailSize = 48;

  final int songId;
  final String? artworkUrl;
  final double size;

  const PlayerArtwork({super.key, required this.songId, required this.artworkUrl, required this.size});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FittedBox(
            fit: BoxFit.cover,
            child: SongArtwork(songId: songId, artworkUrl: artworkUrl, size: thumbnailSize, radius: 0),
          ),
          SongArtwork(
            songId: songId,
            artworkUrl: artworkUrl?.replaceFirst(RegExp(r'=w\d+-h\d+'), '=w1080-h1080'),
            size: size,
            radius: 0,
            showPlaceholder: false,
          ),
        ],
      ),
    );
  }
}

/// A diferencia de QueryArtworkWidget, no vuelve a pedir la portada a Android
/// en cada reconstrucción y recuerda las últimas.
class _EmbeddedArtwork extends StatefulWidget {
  final int songId;
  final int cacheWidth;
  final int querySize;
  final bool showPlaceholder;

  const _EmbeddedArtwork({
    required this.songId,
    required this.cacheWidth,
    required this.querySize,
    required this.showPlaceholder,
  });

  @override
  State<_EmbeddedArtwork> createState() => _EmbeddedArtworkState();
}

class _EmbeddedArtworkState extends State<_EmbeddedArtwork> {
  static const int _maxRecent = 60;
  static final Map<(int, int), Uint8List> _recent = {};

  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_EmbeddedArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songId != widget.songId || oldWidget.querySize != widget.querySize) _load();
  }

  Future<void> _load() async {
    final key = (widget.songId, widget.querySize);
    _bytes = _recent[key];
    if (_bytes != null) return;

    Uint8List? bytes;
    try {
      bytes = await OnAudioQuery().queryArtwork(key.$1, ArtworkType.AUDIO, size: key.$2);
    } catch (_) {
      return;
    }
    if (bytes == null || bytes.isEmpty) return;
    if (_recent.length >= _maxRecent) _recent.remove(_recent.keys.first);
    _recent[key] = bytes;
    if (mounted && key == (widget.songId, widget.querySize)) {
      setState(() => _bytes = bytes);
    }
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.showPlaceholder
        ? const Center(child: Icon(Icons.music_note, color: Colors.white24, size: 24))
        : const SizedBox.shrink();
    final bytes = _bytes;
    if (bytes == null) return placeholder;
    return Image.memory(
      bytes,
      cacheWidth: widget.cacheWidth,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
