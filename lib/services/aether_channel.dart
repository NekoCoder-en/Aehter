import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Funciones nativas de AetherChannel.kt.
class AetherChannel {
  static const MethodChannel _channel = MethodChannel('com.example.screenrecorder.screen_recorder/aether');

  /// Rango (en milibelios) y frecuencia central (Hz) de cada banda. Lanza una
  /// excepción si el teléfono no tiene ecualizador.
  static Future<({int min, int max, List<int> frequencies})> equalizerInfo() async {
    final info = (await _channel.invokeMapMethod<String, dynamic>('equalizerInfo'))!;
    return (
      min: info['min'] as int,
      max: info['max'] as int,
      frequencies: List<int>.from(info['frequencies'] as List),
    );
  }

  static Future<void> equalizerApply({required int session, required bool enabled, required List<int> levels}) =>
      _channel.invokeMethod<void>('equalizerApply', {'session': session, 'enabled': enabled, 'levels': levels});

  /// Si el M4A ya lleva dentro artista y portada.
  static Future<bool> hasTags(String path) async =>
      await _channel.invokeMethod<bool>('hasTags', {'path': path}) ?? false;

  /// Guarda los datos dentro de un M4A. [id] (de MediaStore) solo hace falta
  /// si la canción es de otra instalación y ya se pidió [requestWrite].
  /// Lanza una excepción si no se pudo.
  static Future<void> writeTags(
    String path, {
    int? id,
    required String? title,
    required String? artist,
    String? album,
    Uint8List? cover,
  }) =>
      _channel.invokeMethod<void>('writeTags', {
        'path': path,
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'cover': cover,
      });

  /// Android le pregunta al usuario si Aether puede modificar estas canciones.
  static Future<bool> requestWrite(List<int> ids) async =>
      await _channel.invokeMethod<bool>('requestWrite', {'ids': ids}) ?? false;

  /// Android le pregunta al usuario si Aether puede borrar esta canción.
  static Future<bool> deleteAudio(int id) async =>
      await _channel.invokeMethod<bool>('deleteAudio', {'id': id}) ?? false;

  static Future<String?> appVersion() => _channel.invokeMethod<String>('appVersion');

  static Future<void> openUrl(String url) => _channel.invokeMethod<void>('openUrl', {'url': url});
}
