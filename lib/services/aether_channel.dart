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

  static Future<String?> appVersion() => _channel.invokeMethod<String>('appVersion');

  static Future<void> openUrl(String url) => _channel.invokeMethod<void>('openUrl', {'url': url});
}
