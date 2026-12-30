import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../services/cover_backup_service.dart';
import '../services/equalizer_service.dart';
import '../theme/app_colors.dart';
import '../widgets/about_sheet.dart';
import '../widgets/app_toast.dart';
import '../widgets/equalizer_curve.dart';
import '../widgets/settings_widgets.dart';
import '../widgets/song_artwork.dart';
import 'equalizer_screen.dart';
import 'music_import_screen.dart';

void _push(BuildContext context, Widget screen) {
  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));
}

/// Configuración general. Cada tarjeta abre su propia pantalla.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: 'Configuración',
      corner: IconButton(
        tooltip: 'Información de la app',
        iconSize: 30,
        icon: const Icon(Icons.info_outline_rounded, color: Colors.white70),
        onPressed: () => showAboutSheet(context),
      ),
      children: const [
        _EqualizerCard(),
        SizedBox(height: 12),
        _MusicImportCard(),
        SizedBox(height: 12),
        _CoversCard(),
      ],
    );
  }
}

class _EqualizerCard extends StatelessWidget {
  const _EqualizerCard();

  @override
  Widget build(BuildContext context) {
    final equalizer = EqualizerService.instance;
    return ListenableBuilder(
      listenable: equalizer,
      builder: (context, _) {
        final unavailable = equalizer.isLoaded && !equalizer.isSupported;
        return SettingsCard(
          onTap: () => _push(context, const EqualizerScreen()),
          child: Column(
            children: [
              Row(
                children: [
                  SettingsIcon(
                    Icons.equalizer_rounded,
                    active: equalizer.enabled,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: SettingsLabel(
                      title: 'Ecualizador',
                      subtitle: unavailable
                          ? 'No disponible en este teléfono'
                          : equalizer.enabled
                          ? equalizer.presetName
                          : 'Desactivado',
                    ),
                  ),
                  if (equalizer.isSupported)
                    SettingsSwitch(
                      value: equalizer.enabled,
                      onChanged: equalizer.setEnabled,
                    ),
                ],
              ),
              if (equalizer.isSupported) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 48,
                  child: EqualizerCurve(
                    gains: equalizer.gains,
                    maxGain: math.min(equalizer.maxGain, 10),
                    active: equalizer.enabled,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MusicImportCard extends StatelessWidget {
  const _MusicImportCard();

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      onTap: () => _push(context, const MusicImportScreen()),
      child: const Row(
        children: [
          SettingsIcon(Icons.playlist_add_rounded),
          SizedBox(width: 14),
          Expanded(
            child: SettingsLabel(
              title: 'Importar música',
              subtitle:
                  'Spotify, YouTube Music, Deezer, Apple Music o archivos',
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: Colors.white38),
        ],
      ),
    );
  }
}

/// Cuántas canciones tienen portada y unas cuantas de muestra.
class _CoverStats {
  final int total;
  final int withCover;
  final List<({int id, String url})> samples;

  _CoverStats._(this.total, this.withCover, this.samples);

  factory _CoverStats.of(AudioManager manager) {
    int withCover = 0;
    // Una por artista: las canciones de un mismo álbum repiten portada.
    final samples = <String, ({int id, String url})>{};
    for (final song in manager.songs) {
      final metadata = manager.simulatedMetadata[song.data];
      final url = metadata?['artworkUrl']?.toString();
      if (url == null) continue;
      withCover++;
      if (samples.length < 3) {
        final artist =
            metadata?['artist']?.toString().trim().toLowerCase() ?? '';
        samples.putIfAbsent(artist, () => (id: song.id, url: url));
      }
    }
    return _CoverStats._(
      manager.songs.length,
      withCover,
      samples.values.toList(),
    );
  }

  double get progress => total == 0 ? 0 : withCover / total;

  String get label => total == 0
      ? 'Aún no hay canciones'
      : '$withCover de $total canciones con portada';
}

class _CoversCard extends StatelessWidget {
  const _CoversCard();

  @override
  Widget build(BuildContext context) {
    context.select<AudioManager, int>((m) => m.libraryVersion);
    final syncing = context.select<AudioManager, bool>(
      (m) => m.isSyncingCovers,
    );
    final stats = _CoverStats.of(context.read<AudioManager>());

    return SettingsCard(
      onTap: () => _push(context, const CoverSettingsScreen()),
      child: Column(
        children: [
          Row(
            children: [
              if (stats.samples.isEmpty)
                const SettingsIcon(Icons.image_outlined)
              else
                _CoverStack(samples: stats.samples, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: SettingsLabel(
                  title: 'Portadas',
                  subtitle: syncing ? 'Buscando portadas…' : stats.label,
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
          const SizedBox(height: 14),
          _CoverProgress(value: stats.progress),
        ],
      ),
    );
  }
}

/// Portadas encimadas en abanico.
class _CoverStack extends StatelessWidget {
  final List<({int id, String url})> samples;
  final double size;

  const _CoverStack({required this.samples, required this.size});

  @override
  Widget build(BuildContext context) {
    final offset = size * 0.35;
    return SizedBox(
      width: size + offset * (samples.length - 1),
      height: size,
      child: Stack(
        children: [
          for (int i = samples.length - 1; i >= 0; i--)
            Positioned(
              left: offset * i,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(size * 0.22),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black54,
                      blurRadius: 6,
                      offset: Offset(2, 0),
                    ),
                  ],
                ),
                child: SongArtwork(
                  songId: samples[i].id,
                  artworkUrl: samples[i].url,
                  size: size,
                  radius: size * 0.22,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CoverProgress extends StatelessWidget {
  final double value;

  const _CoverProgress({required this.value});

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 4,
      borderRadius: BorderRadius.circular(4),
      backgroundColor: Colors.white10,
      valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primary),
    );
  }
}

/// Configuración > Portadas.
class CoverSettingsScreen extends StatefulWidget {
  const CoverSettingsScreen({super.key});

  @override
  State<CoverSettingsScreen> createState() => _CoverSettingsScreenState();
}

class _CoverSettingsScreenState extends State<CoverSettingsScreen> {
  // Evita lanzar dos acciones a la vez con toques repetidos.
  bool _busy = false;

  Future<void> _run(Future<void> Function(AudioManager manager) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(context.read<AudioManager>());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String message, AppToastType type) {
    if (mounted) AppToast.show(context, message, type: type);
  }

  Future<void> _update(AudioManager manager) async {
    await manager.syncMissingCovers(manual: true);
    await manager.loadSongs();
    _toast('Portadas actualizadas', AppToastType.success);
  }

  Future<void> _backup(AudioManager manager) async {
    _toast('Preparando respaldo...', AppToastType.info);
    try {
      await CoverBackupService.exportBackup(manager);
    } catch (e) {
      _toast('No se pudo crear el respaldo', AppToastType.error);
    }
  }

  Future<void> _restore(AudioManager manager) async {
    try {
      final count = await CoverBackupService.importBackup(manager);
      if (count == null) return;
      _toast('Respaldo restaurado: $count canciones', AppToastType.success);
    } catch (e) {
      _toast('Ese archivo no es un respaldo válido', AppToastType.error);
    }
  }

  Future<void> _protect(AudioManager manager) async {
    try {
      final saved = await manager.protectSongs();
      if (saved == null) return;
      final left = manager.unprotectedSongs;
      if (left == 0) {
        _toast('Listo: $saved canciones protegidas', AppToastType.success);
      } else {
        _toast('Se protegieron $saved, faltaron $left', AppToastType.error);
      }
    } catch (e) {
      _toast('No se pudieron proteger las canciones', AppToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    context.select<AudioManager, int>((m) => m.libraryVersion);
    final syncing = context.select<AudioManager, bool>(
      (m) => m.isSyncingCovers,
    );
    final stats = _CoverStats.of(context.read<AudioManager>());
    final unprotected = context.read<AudioManager>().unprotectedSongs;
    final enabled = !syncing && !_busy;

    return SettingsPage(
      title: 'Portadas',
      children: [
        SettingsCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              if (stats.samples.isNotEmpty) ...[
                const SizedBox(height: 4),
                _CoverStack(samples: stats.samples, size: 92),
                const SizedBox(height: 20),
              ],
              Text(
                stats.label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              _CoverProgress(value: stats.progress),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: Colors.white10,
                    disabledForegroundColor: Colors.white54,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: enabled ? () => _run(_update) : null,
                  icon: const Icon(Icons.sync_rounded, size: 20),
                  label: Text(
                    syncing ? 'Buscando portadas…' : 'Actualizar portadas',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                syncing
                    ? 'Puedes salir de aquí, la búsqueda sigue.'
                    : 'Busca las que faltan y mejora las borrosas.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (unprotected > 0) ...[
          SettingsCard(
            onTap: enabled ? () => _run(_protect) : null,
            child: Row(
              children: [
                const SettingsIcon(Icons.shield_outlined),
                const SizedBox(width: 14),
                Expanded(
                  child: SettingsLabel(
                    title: 'Proteger mis canciones',
                    subtitle:
                        'Guarda artista y portada dentro de $unprotected '
                        '${unprotected == 1 ? 'canción' : 'canciones'}, para no perderlos si desinstalas la app',
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white38),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _CoverAction(
                  icon: Icons.upload_rounded,
                  title: 'Respaldar',
                  subtitle: 'Guarda una copia en un archivo',
                  onTap: enabled ? () => _run(_backup) : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _CoverAction(
                  icon: Icons.settings_backup_restore_rounded,
                  title: 'Restaurar',
                  subtitle: 'Recupéralas desde un archivo',
                  onTap: enabled ? () => _run(_restore) : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CoverAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _CoverAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap != null ? 1 : 0.5,
      child: SettingsCard(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsIcon(icon),
            const SizedBox(height: 14),
            SettingsLabel(title: title, subtitle: subtitle),
          ],
        ),
      ),
    );
  }
}
