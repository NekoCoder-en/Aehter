import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:palette_generator/palette_generator.dart';

class ImageUtils {
  // Se guarda el cálculo, no solo el resultado: el mini reproductor y el
  // completo lo piden a la vez y así se hace una sola vez.
  static final Map<String, Future<Color>> _colors = {};

  static Future<Color> getDominantColor(int songId, {String? imageUrl}) =>
      _colors.putIfAbsent('$songId|$imageUrl', () => _calculate(songId, imageUrl));

  static Future<Color> _calculate(int songId, String? imageUrl) async {
    try {
      final ImageProvider provider;
      if (imageUrl == null) {
        final artwork = await OnAudioQuery().queryArtwork(songId, ArtworkType.AUDIO, size: 200);
        if (artwork == null || artwork.isEmpty) return Colors.grey.shade900;
        provider = MemoryImage(artwork);
      } else if (imageUrl.startsWith('file://')) {
        provider = FileImage(File(imageUrl.replaceFirst('file://', '')));
      } else {
        provider = CachedNetworkImageProvider(imageUrl);
      }

      // Con 64 px sobra para sacar el color. Antes se analizaba la portada de
      // 1080 px y trababa la pantalla al cambiar de canción.
      final palette = await PaletteGenerator.fromImageProvider(ResizeImage(provider, width: 64));
      final color = palette.darkMutedColor?.color ??
          palette.darkVibrantColor?.color ??
          palette.dominantColor?.color ??
          Colors.grey.shade900;

      // Que sea lo bastante oscuro para que se lea el texto blanco.
      final hsl = HSLColor.fromColor(color);
      return hsl.lightness > 0.3 ? hsl.withLightness(0.3).toColor() : color;
    } catch (e) {
      debugPrint('Error getting color: $e');
      return Colors.grey.shade900;
    }
  }
}
