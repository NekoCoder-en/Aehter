import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../services/yt_music_client.dart';
import '../theme/app_colors.dart';
import 'app_toast.dart';

/// Busca a qué canción corresponde [song] y deja elegir la correcta.
Future<void> showSongInfoSheet(BuildContext context, SongModel song) async {
  final applied = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1E1E1E),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    showDragHandle: true,
    builder: (_) => _SongInfoSheet(song: song),
  );
  if (applied == true && context.mounted) {
    AppToast.show(context, 'Datos actualizados', type: AppToastType.success);
  }
}

class _SongInfoSheet extends StatefulWidget {
  final SongModel song;

  const _SongInfoSheet({required this.song});

  @override
  State<_SongInfoSheet> createState() => _SongInfoSheetState();
}

class _SongInfoSheetState extends State<_SongInfoSheet> {
  late final TextEditingController _controller;
  List<YtTrack> _results = const [];
  bool _loading = true;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: context.read<AudioManager>().displayTitle(widget.song));
    _search();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    List<YtTrack> results = const [];
    bool failed = false;
    try {
      results = await context.read<AudioManager>().searchSongInfo(query);
    } catch (e) {
      debugPrint('Error buscando datos: $e');
      failed = true;
    }
    // Ignorar si mientras tanto se buscó otra cosa.
    if (!mounted || query != _controller.text.trim()) return;

    // Primero las que duran lo mismo que el archivo: casi siempre es esa.
    final seconds = (widget.song.duration ?? 0) / 1000;
    if (seconds > 0) {
      bool sameLength(YtTrack info) => info.seconds != null && (info.seconds! - seconds).abs() <= 3;
      results = [...results.where(sameLength), ...results.where((info) => !sameLength(info))];
    }
    setState(() {
      _results = results;
      _loading = false;
      _failed = failed;
    });
  }

  Future<void> _apply(YtTrack info) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await context.read<AudioManager>().applySongInfo(widget.song, info);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Error guardando datos: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      AppToast.show(context, 'No se pudo descargar la portada', type: AppToastType.error);
    }
  }

  static String _duration(int? seconds) =>
      seconds == null ? '' : ' · ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: media.size.height * 0.6,
        child: Column(
          children: [
            const Text(
              '¿Cuál es esta canción?',
              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                cursorColor: AppColors.primary,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Título y artista',
                  hintStyle: const TextStyle(color: Colors.white38),
                  suffixIcon: IconButton(
                    tooltip: 'Buscar',
                    icon: const Icon(Icons.search, color: Colors.white70),
                    onPressed: _search,
                  ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(child: _buildResults()),
          ],
        ),
      ),
    );
  }

  Widget _buildResults() {
    if (_loading || _saving) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    if (_results.isEmpty) {
      return Center(
        child: Text(
          _failed ? 'No se pudo buscar. Revisa tu conexión.' : 'Sin resultados. Prueba agregando el artista.',
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }
    return ListView.builder(
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final info = _results[index];
        final artwork = info.artworkUrl;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox.square(
              dimension: 48,
              child: artwork == null
                  ? const ColoredBox(color: Color(0xFF2A2A2A))
                  : CachedNetworkImage(
                      imageUrl: artwork.replaceFirst('=w1080-h1080', '=w160-h160'),
                      memCacheWidth: 150,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const ColoredBox(color: Color(0xFF2A2A2A)),
                    ),
            ),
          ),
          title: Text(info.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${info.artist}${_duration(info.seconds)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54),
          ),
          onTap: () => _apply(info),
        );
      },
    );
  }
}
