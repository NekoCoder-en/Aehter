import 'package:flutter/material.dart';

import '../services/equalizer_service.dart';
import '../theme/app_colors.dart';
import '../widgets/equalizer_curve.dart';
import '../widgets/settings_widgets.dart';

/// Configuración > Ecualizador.
class EqualizerScreen extends StatelessWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final equalizer = EqualizerService.instance;

    return ListenableBuilder(
      listenable: equalizer,
      builder: (context, _) {
        return SettingsPage(
          title: 'Ecualizador',
          actions: [
            if (equalizer.isSupported)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: SettingsSwitch(value: equalizer.enabled, onChanged: equalizer.setEnabled),
              ),
          ],
          children: [
            if (!equalizer.isLoaded)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            else if (!equalizer.isSupported)
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 80, 24, 0),
                child: Text(
                  'Este teléfono no permite usar el ecualizador. La música sigue sonando normal.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54, fontSize: 15, height: 1.4),
                ),
              )
            else
              IgnorePointer(
                ignoring: !equalizer.enabled,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: equalizer.enabled ? 1 : 0.4,
                  child: _buildControls(equalizer),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildControls(EqualizerService equalizer) {
    final gains = equalizer.gains;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsCard(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 12),
          child: Column(
            children: [
              SizedBox(
                height: 72,
                child: EqualizerCurve(gains: gains, maxGain: equalizer.maxGain, active: equalizer.enabled),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 260,
                child: Row(
                  children: [
                    for (int band = 0; band < gains.length; band++)
                      Expanded(
                        child: _BandSlider(
                          gain: gains[band],
                          min: equalizer.minGain,
                          max: equalizer.maxGain,
                          frequency: equalizer.frequencies[band],
                          onChanged: (gain) => equalizer.setBandGain(band, gain),
                          onChangeEnd: (_) => equalizer.saveCustom(),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 24, 4, 10),
          child: Text(
            'Ajustes',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (equalizer.hasCustom)
              _PresetChip(
                label: 'Mi ajuste',
                selected: equalizer.presetId == EqualizerService.customId,
                onTap: () => equalizer.selectPreset(EqualizerService.customId),
              ),
            for (final preset in EqualizerService.presets)
              _PresetChip(
                label: preset.name,
                selected: equalizer.presetId == preset.id,
                onTap: () => equalizer.selectPreset(preset.id),
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: Text(
            'Si mueves una barra se guarda sola en "Mi ajuste".',
            style: TextStyle(color: Colors.white38, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

class _BandSlider extends StatelessWidget {
  final double gain;
  final double min;
  final double max;
  final int frequency;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _BandSlider({
    required this.gain,
    required this.min,
    required this.max,
    required this.frequency,
    required this.onChanged,
    required this.onChangeEnd,
  });

  String get _frequencyLabel {
    if (frequency < 1000) return '$frequency';
    final kilo = frequency / 1000;
    return '${kilo.toStringAsFixed(kilo == kilo.roundToDouble() ? 0 : 1)}k';
  }

  @override
  Widget build(BuildContext context) {
    final rounded = gain.round();
    return Column(
      children: [
        FittedBox(
          child: Text(
            rounded > 0 ? '+$rounded' : '$rounded',
            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 5,
                activeTrackColor: AppColors.primary,
                inactiveTrackColor: Colors.white12,
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9, elevation: 2, pressedElevation: 2),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
                overlayColor: AppColors.primary.withValues(alpha: 0.15),
              ),
              child: Slider(
                min: min,
                max: max,
                value: gain.clamp(min, max),
                semanticFormatterCallback: (value) => '$_frequencyLabel hercios, ${value.round()} decibelios',
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ),
        FittedBox(
          child: Text(_frequencyLabel, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PresetChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      labelStyle: TextStyle(
        color: selected ? Colors.black : Colors.white,
        fontSize: 14,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
      backgroundColor: const Color(0xFF1C1C1E),
      selectedColor: AppColors.primary,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    );
  }
}
