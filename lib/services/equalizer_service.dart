import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'aether_channel.dart';

class EqualizerPreset {
  final String id;
  final String name;

  /// Decibelios en 60, 230, 910, 3600 y 14000 Hz. Se adaptan a las bandas que
  /// tenga cada teléfono.
  final List<double> curve;

  const EqualizerPreset(this.id, this.name, this.curve);
}

/// Ecualizador del reproductor. Guarda todo en el teléfono y lo vuelve a
/// aplicar solo al abrir la app o cuando el reproductor cambia de sesión.
class EqualizerService extends ChangeNotifier {
  EqualizerService._();
  static final EqualizerService instance = EqualizerService._();

  static const String customId = 'custom';
  static const List<double> _curveFrequencies = [60, 230, 910, 3600, 14000];
  static const List<EqualizerPreset> presets = [
    EqualizerPreset('normal', 'Normal', [0, 0, 0, 0, 0]),
    EqualizerPreset('bass', 'Graves', [6, 4, 0, 0, 0]),
    EqualizerPreset('treble', 'Agudos', [0, 0, 0, 3, 5]),
    EqualizerPreset('pop', 'Pop', [-1, 2, 4, 2, -1]),
    EqualizerPreset('rock', 'Rock', [5, 2, -1, 2, 4]),
    EqualizerPreset('electronic', 'Electrónica', [5, 3, -1, 2, 4]),
    EqualizerPreset('hiphop', 'Hip hop', [5, 3, 0, 1, 2]),
    EqualizerPreset('classical', 'Clásica', [3, 2, -1, 2, 3]),
    EqualizerPreset('vocal', 'Voz', [-3, 0, 4, 3, 0]),
  ];

  bool _enabled = false;
  String _presetId = 'normal';
  List<double> _custom = [];
  List<int> _frequencies = [];
  double _minGain = -15;
  double _maxGain = 15;
  bool _loaded = false;

  int? _session;
  Future<void>? _loading;
  bool _applying = false;
  bool _applyAgain = false;

  bool get isLoaded => _loaded;
  bool get isSupported => _frequencies.isNotEmpty;
  bool get enabled => _enabled && isSupported;
  String get presetId => _presetId;
  List<int> get frequencies => _frequencies;
  double get minGain => _minGain;
  double get maxGain => _maxGain;
  bool get hasCustom => _custom.length == _frequencies.length && _custom.isNotEmpty;

  String get presetName => _presetId == customId
      ? 'Mi ajuste'
      : presets.firstWhere((p) => p.id == _presetId, orElse: () => presets.first).name;

  /// Ganancia actual de cada banda, en decibelios.
  List<double> get gains {
    if (_presetId == customId && hasCustom) return List.unmodifiable(_custom);
    final preset = presets.firstWhere((p) => p.id == _presetId, orElse: () => presets.first);
    return [for (final frequency in _frequencies) _gainAt(preset.curve, frequency.toDouble()).clamp(_minGain, _maxGain)];
  }

  /// Conecta el ecualizador al reproductor de la app.
  void attach(AudioPlayer player) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    load();
    player.androidAudioSessionIdStream.distinct().listen((session) {
      if (session == null) return;
      _session = session;
      _apply();
    });
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool('eq_enabled') ?? false;
      _presetId = prefs.getString('eq_preset') ?? 'normal';
      _custom = [for (final gain in prefs.getStringList('eq_custom') ?? const <String>[]) double.tryParse(gain) ?? 0];

      final info = await AetherChannel.equalizerInfo();
      _minGain = info.min / 100;
      _maxGain = info.max / 100;
      _frequencies = info.frequencies;
      if (_presetId == customId && !hasCustom) _presetId = 'normal';
    } catch (e) {
      debugPrint('Ecualizador no disponible: $e');
    }
    _loaded = true;
    notifyListeners();
    await _apply();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    notifyListeners();
    _apply();
    await _save();
  }

  Future<void> selectPreset(String id) async {
    if (id == customId && !hasCustom) return;
    _presetId = id;
    notifyListeners();
    _apply();
    await _save();
  }

  /// Mueve una banda. Parte de lo que esté puesto y lo convierte en "Mi
  /// ajuste". Al soltar el control hay que llamar a [saveCustom].
  void setBandGain(int band, double gain) {
    final next = List<double>.of(gains);
    // Imán en el centro, para poder volver a 0 fácilmente.
    next[band] = gain.abs() < 0.5 ? 0 : gain;
    _custom = next;
    _presetId = customId;
    notifyListeners();
    _apply();
  }

  Future<void> saveCustom() => _save();

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('eq_enabled', _enabled);
    await prefs.setString('eq_preset', _presetId);
    await prefs.setStringList('eq_custom', [for (final gain in _custom) gain.toStringAsFixed(2)]);
  }

  /// Aplica el estado actual. Si llegan cambios mientras se aplica (al
  /// arrastrar un control), solo se manda el último.
  Future<void> _apply() async {
    if (_applying) {
      _applyAgain = true;
      return;
    }
    _applying = true;
    try {
      do {
        _applyAgain = false;
        final session = _session;
        if (session == null || !isSupported) break;
        await AetherChannel.equalizerApply(
          session: session,
          enabled: enabled,
          levels: [for (final gain in gains) (gain * 100).round()],
        );
      } while (_applyAgain);
    } catch (e) {
      debugPrint('No se pudo aplicar el ecualizador: $e');
    } finally {
      _applying = false;
    }
  }

  static double _gainAt(List<double> curve, double frequency) {
    if (frequency <= _curveFrequencies.first) return curve.first;
    if (frequency >= _curveFrequencies.last) return curve.last;
    final next = _curveFrequencies.indexWhere((f) => f >= frequency);
    final from = math.log(_curveFrequencies[next - 1]);
    final to = math.log(_curveFrequencies[next]);
    final t = (math.log(frequency) - from) / (to - from);
    return curve[next - 1] + (curve[next] - curve[next - 1]) * t;
  }
}
