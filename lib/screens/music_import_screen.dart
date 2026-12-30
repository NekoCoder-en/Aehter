import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';

import '../models/imported_playlist.dart';
import '../services/download_manager.dart';
import '../services/playlist_import_service.dart';
import '../services/playlist_manager.dart';
import '../services/playlist_track_matcher.dart';
import '../services/yt_music_client.dart';
import '../theme/app_colors.dart';
import '../widgets/app_toast.dart';
import '../widgets/downloads_sheet.dart';
import '../widgets/settings_widgets.dart';

const Color _surface = Color(0xFF1C1C1E);

final ButtonStyle _importPrimaryButtonStyle = FilledButton.styleFrom(
  backgroundColor: AppColors.primary,
  foregroundColor: Colors.black,
  disabledBackgroundColor: Colors.white10,
  disabledForegroundColor: Colors.white38,
  minimumSize: const Size.fromHeight(52),
  textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
);

final ButtonStyle _quietButtonStyle = TextButton.styleFrom(
  foregroundColor: AppColors.primary,
  disabledForegroundColor: Colors.white24,
);

InputDecoration _fieldDecoration({
  String? hint,
  Widget? prefix,
  Widget? suffix,
  String? error,
}) {
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: color, width: 1.5),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Colors.white38),
    errorText: error,
    prefixIcon: prefix,
    suffixIcon: suffix,
    filled: true,
    fillColor: _surface,
    contentPadding: const EdgeInsets.all(18),
    enabledBorder: border(Colors.transparent),
    disabledBorder: border(Colors.transparent),
    focusedBorder: border(AppColors.primary),
    errorBorder: border(Colors.redAccent),
    focusedErrorBorder: border(Colors.redAccent),
  );
}

/// Servicio al que pertenece el enlace escrito, o null si aún no se reconoce.
MusicImportSource? _serviceOf(String text) {
  final link = RegExp(r'https?://[^\s<>]+', caseSensitive: false).firstMatch(text);
  final host = Uri.tryParse(link?.group(0) ?? '')?.host.toLowerCase() ?? '';
  bool isFrom(String domain) => host == domain || host.endsWith('.$domain');
  if (isFrom('spotify.com') || host == 'spotify.link') {
    return MusicImportSource.spotify;
  }
  if (isFrom('youtube.com')) return MusicImportSource.youtubeMusic;
  if (isFrom('deezer.com') || host == 'deezer.page.link') {
    return MusicImportSource.deezer;
  }
  if (host == 'music.apple.com') return MusicImportSource.appleMusic;
  return null;
}

/// Importa metadatos públicos, permite revisar cada coincidencia y crea una
/// playlist local. El audio siempre se obtiene con el respaldo normal de la app.
class MusicImportScreen extends StatefulWidget {
  const MusicImportScreen({super.key});

  @override
  State<MusicImportScreen> createState() => _MusicImportScreenState();
}

class _MusicImportScreenState extends State<MusicImportScreen> {
  final _urlController = TextEditingController();
  final _importer = PlaylistImportService();
  final _matcher = PlaylistTrackMatcher();

  ImportedPlaylist? _playlist;
  bool _isImporting = false;
  bool _isMatching = false;
  int _matchDone = 0;
  int _matchTotal = 0;
  String? _matchingNotice;

  /// Las filas solo entran animadas al abrir la lista, no al desplazarse.
  bool _revealRows = false;
  Timer? _revealTimer;

  @override
  void initState() {
    super.initState();
    // El botón y los servicios cambian según lo que se escriba.
    _urlController.addListener(_onUrlChanged);
  }

  void _onUrlChanged() => setState(() {});

  @override
  void dispose() {
    _revealTimer?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  List<ImportedTrack> get _selected =>
      _playlist?.tracks.where((track) => track.selected).toList() ?? const [];

  List<ImportedTrack> get _eligible => _selected.where((track) {
    return (track.alreadyDownloaded && track.localPath != null) ||
        track.isReady;
  }).toList()..sort((a, b) => a.position.compareTo(b.position));

  /// Seleccionadas que todavía no se buscan.
  List<ImportedTrack> get _unsearched =>
      _selected.where(_isUnsearched).toList();

  static bool _isUnsearched(ImportedTrack track) =>
      !track.alreadyDownloaded &&
      !track.isReady &&
      !track.isMatching &&
      track.candidates.isEmpty &&
      track.error == null;

  void _toast(String message, [AppToastType type = AppToastType.info]) {
    if (mounted) AppToast.show(context, message, type: type);
  }

  void _adoptPlaylist(ImportedPlaylist playlist) {
    final downloads = context.read<DownloadManager>()..refreshDownloadedIndex();
    for (final track in playlist.tracks) {
      final path = downloads.downloadedAudioPath(
        track.directVideoId ?? '',
        title: track.title,
        artist: track.artist,
      );
      track
        ..alreadyDownloaded = path != null
        ..localPath = path;
    }
    setState(() {
      _playlist = playlist;
      _matchingNotice = null;
      _revealRows = true;
    });
    _revealTimer?.cancel();
    _revealTimer = Timer(
      const Duration(milliseconds: 900),
      () => _revealRows = false,
    );
  }

  Future<void> _importUrl() async {
    if (_isImporting || _isMatching) return;
    FocusScope.of(context).unfocus();
    setState(() => _isImporting = true);
    try {
      final playlist = await _importer.importUrl(_urlController.text);
      if (mounted) _adoptPlaylist(playlist);
    } catch (error) {
      _toast(error.toString(), AppToastType.error);
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _pickFile() async {
    if (_isImporting || _isMatching) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['csv', 'txt', 'json'],
      );
      if (file == null || !mounted) return;
      setState(() => _isImporting = true);
      final length = file.lengthSync() ?? await file.length();
      if (length != null && length > 5 * 1024 * 1024) {
        throw const PlaylistImportException(
          'El archivo supera el límite de 5 MB.',
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in file.readAsByteStream()) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      final title = file.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
      final playlist = _importer.importText(
        utf8.decode(bytes, allowMalformed: true),
        title: title.isEmpty ? 'Lista importada' : title,
        source: MusicImportSource.file,
      );
      if (mounted) _adoptPlaylist(playlist);
    } catch (error) {
      _toast(error.toString(), AppToastType.error);
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _pasteList() async {
    if (_isImporting || _isMatching) return;
    final controller = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.background,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            16 + MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pegar lista',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Una canción por línea. También sirve CSV o JSON.',
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                minLines: 6,
                maxLines: 10,
                style: const TextStyle(color: Colors.white, height: 1.5),
                decoration: _fieldDecoration(
                  hint: 'Artista - Canción\nOtro artista - Otra canción',
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: _importPrimaryButtonStyle,
                onPressed: () => Navigator.pop(sheetContext, controller.text),
                child: const Text('Importar lista'),
              ),
            ],
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    controller.dispose();
    if (text == null || text.trim().isEmpty || !mounted) return;
    setState(() => _isImporting = true);
    try {
      _adoptPlaylist(_importer.importText(text));
    } catch (error) {
      _toast(error.toString(), AppToastType.error);
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  String? _videoIdFor(ImportedTrack track) {
    final direct = track.directVideoId;
    if (direct != null && direct.isNotEmpty) return direct;
    return track.match?.videoId;
  }

  void _refreshExisting(ImportedTrack track) {
    final path = context.read<DownloadManager>().downloadedAudioPath(
      _videoIdFor(track) ?? '',
      title: track.title,
      artist: track.artist,
    );
    track
      ..alreadyDownloaded = path != null
      ..localPath = path;
  }

  Future<void> _matchTracks({bool failedOnly = false}) async {
    final playlist = _playlist;
    if (playlist == null || _isMatching || _isImporting) return;
    final targets = _selected.where((track) {
      if (track.alreadyDownloaded || track.isMatching) return false;
      return failedOnly ? track.error != null : _isUnsearched(track);
    }).toList();
    if (targets.isEmpty) return;

    setState(() {
      _isMatching = true;
      _matchDone = 0;
      _matchTotal = targets.length;
      _matchingNotice = null;
    });

    for (var index = 0; index < targets.length; index++) {
      if (!mounted) return;
      final track = targets[index];
      setState(() => track.isMatching = true);
      var limited = false;
      try {
        await _matcher.match(track);
        _refreshExisting(track);
      } on YtMusicLimitedException {
        track.error =
            'YouTube limitó las búsquedas. Espera e inténtalo de nuevo.';
        _matchingNotice =
            'Se detuvo la búsqueda para evitar más bloqueos. '
            'Las canciones restantes siguen pendientes.';
        limited = true;
      } catch (error) {
        debugPrint('No se pudo buscar ${track.title}: $error');
        track.error = 'No se pudo buscar. Inténtalo de nuevo.';
      } finally {
        track.isMatching = false;
      }
      if (!mounted) return;
      setState(() => _matchDone = index + 1);
      if (limited) break;
      if (track.directVideoId == null && index + 1 < targets.length) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
    }

    if (!mounted) return;
    setState(() => _isMatching = false);
    final review = playlist.reviewCount;
    if (review > 0 && _matchingNotice == null) {
      _toast(
        '$review ${review == 1 ? 'canción necesita' : 'canciones necesitan'} revisión.',
      );
    }
  }

  Future<void> _chooseCandidate(ImportedTrack track) async {
    if (track.candidates.isEmpty || _isMatching) return;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.72,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            children: [
              const Text(
                'Elegir coincidencia',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${track.artist} — ${track.title}',
                style: const TextStyle(color: Colors.white54),
              ),
              const SizedBox(height: 18),
              for (var index = 0; index < track.candidates.length; index++)
                _CandidateTile(
                  candidate: track.candidates[index],
                  selected: track.selectedCandidateIndex == index,
                  onTap: () => Navigator.pop(sheetContext, index),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      track.selectedCandidateIndex = selected;
      track.error = null;
      _refreshExisting(track);
    });
  }

  void _selectAll(bool value) {
    if (_isMatching) return;
    setState(() {
      for (final track in _playlist?.tracks ?? const <ImportedTrack>[]) {
        track.selected = value;
      }
    });
  }

  String _suggestedPlaylistName(String title) {
    final base = title.trim().isEmpty ? 'Playlist importada' : title.trim();
    final playlists = PlaylistManager().playlists;
    if (!playlists.containsKey(base)) return base;
    var suffix = 2;
    while (playlists.containsKey('$base ($suffix)')) {
      suffix++;
    }
    return '$base ($suffix)';
  }

  Future<void> _confirmDownload() async {
    final playlist = _playlist;
    final eligible = _eligible;
    if (playlist == null || eligible.isEmpty || _isMatching || _isImporting) {
      return;
    }
    final fresh = eligible.where((track) => !track.alreadyDownloaded).length;
    final existing = eligible.length - fresh;
    final omitted = _selected.length - eligible.length;
    final nameController = TextEditingController(
      text: _suggestedPlaylistName(playlist.title),
    );
    String? validationError;

    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF242426),
          title: const Text('Guardar como playlist'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                maxLength: 60,
                style: const TextStyle(color: Colors.white),
                decoration: _fieldDecoration(
                  hint: 'Nombre de la playlist',
                  error: validationError,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '$fresh por descargar • $existing ya en tu biblioteca',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              if (omitted > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '$omitted seleccionadas se omitirán porque aún no tienen coincidencia lista.',
                  style: const TextStyle(color: Colors.amber, fontSize: 13),
                ),
              ],
              if (fresh > 0) ...[
                const SizedBox(height: 8),
                const Text(
                  'Si se va el internet o cierras la app, la descarga continúa después. YouTube puede limitar algunas canciones.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              style: _quietButtonStyle,
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: _importPrimaryButtonStyle.copyWith(
                minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
              ),
              onPressed: () {
                final value = nameController.text.trim();
                if (value.isEmpty) {
                  setDialogState(() => validationError = 'Escribe un nombre.');
                  return;
                }
                if (PlaylistManager().playlists.containsKey(value)) {
                  setDialogState(
                    () => validationError = 'Ya existe. Elige otro nombre.',
                  );
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: Text(fresh > 0 ? 'Crear y descargar' : 'Crear playlist'),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    nameController.dispose();
    if (name == null || !mounted) return;

    final downloads = context.read<DownloadManager>();
    final group = downloads.startPlaylist(
      'import-${playlist.source.name}-${DateTime.now().millisecondsSinceEpoch}',
      playlist.title,
      artworkUrl: playlist.artworkUrl,
      localPlaylistName: name,
    );
    if (group == null) {
      _toast('Esta importación ya está en curso.', AppToastType.error);
      return;
    }
    downloads.setAlbumTotal(group, eligible.length);
    for (final track in eligible) {
      downloads.addAlbumTrack(
        group,
        _videoIdFor(track) ?? '',
        track.title,
        artworkUrl: track.artworkUrl ?? playlist.artworkUrl,
        artistName: track.artist,
        albumName: track.album,
        playlistName: name,
        position: track.position,
        existingPath: track.localPath,
      );
    }
    downloads.finishAlbumPreparation(group);
    setState(() {
      for (final track in eligible) {
        track.selected = false;
      }
    });
    _toast(
      fresh > 0
          ? '$fresh ${fresh == 1 ? 'descarga añadida' : 'descargas añadidas'}'
                '${existing > 0 ? ' • $existing ya estaban' : ''}'
          : 'Playlist creada con $existing canciones existentes',
      AppToastType.success,
    );
    DownloadsSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final playlist = _playlist;
    return SettingsPage(
      // Cada vista empieza desde arriba.
      key: ValueKey(playlist == null),
      title: 'Importar música',
      actions: [
        if (playlist != null)
          IconButton(
            tooltip: 'Importar otra',
            onPressed: _isImporting || _isMatching
                ? null
                : () {
                    _urlController.clear();
                    setState(() {
                      _playlist = null;
                      _matchingNotice = null;
                    });
                  },
            icon: const Icon(Icons.add_rounded),
          ),
      ],
      bottom: playlist == null ? null : _buildActionBar(playlist),
      children: playlist == null ? _buildEntry() : _buildReview(playlist),
    );
  }

  // --------------------------------------------------------------- Entrada

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      _toast('No hay nada copiado.');
      return;
    }
    _urlController.text = text;
  }

  List<Widget> _buildEntry() {
    final hasText = _urlController.text.trim().isNotEmpty;
    return [
      const SizedBox(height: 8),
      const _Entrance(
        child: Text(
          'Trae tus playlists',
          style: TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
        ),
      ),
      const SizedBox(height: 6),
      const _Entrance(
        order: 1,
        child: Text(
          'Pega el enlace de una playlist pública y revisa las canciones antes de descargarlas.',
          style: TextStyle(color: Colors.white60, fontSize: 15, height: 1.4),
        ),
      ),
      const SizedBox(height: 28),
      _ServicesRow(detected: _serviceOf(_urlController.text)),
      const SizedBox(height: 20),
      _Entrance(
        order: 6,
        child: TextField(
          controller: _urlController,
          enabled: !_isImporting,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          autocorrect: false,
          onSubmitted: (_) => _importUrl(),
          style: const TextStyle(color: Colors.white),
          decoration: _fieldDecoration(
            hint: 'Enlace de la playlist',
            prefix: const Icon(Icons.link_rounded, color: Colors.white38),
            suffix: hasText
                ? IconButton(
                    tooltip: 'Borrar',
                    onPressed: _isImporting ? null : _urlController.clear,
                    icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: TextButton(
                      style: _quietButtonStyle,
                      onPressed: _isImporting ? null : _pasteUrl,
                      child: const Text('Pegar'),
                    ),
                  ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      _Entrance(
        order: 7,
        child: FilledButton(
          style: _importPrimaryButtonStyle,
          onPressed: _isImporting || !hasText ? null : _importUrl,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: _isImporting
                ? const Row(
                    key: ValueKey('importing'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primary,
                        ),
                      ),
                      SizedBox(width: 12),
                      Text('Leyendo canciones…'),
                    ],
                  )
                : const Text('Ver canciones', key: ValueKey('idle')),
          ),
        ),
      ),
      const SizedBox(height: 36),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        child: _isImporting
            ? const _LoadingRows(key: ValueKey('loading'))
            : _Entrance(
                key: const ValueKey('options'),
                order: 8,
                child: _buildOtherOptions(),
              ),
      ),
    ];
  }

  Widget _buildOtherOptions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '¿Playlist privada o sin enlace?',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        Material(
          color: _surface,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _ImportOption(
                icon: Icons.upload_file_rounded,
                title: 'Elegir archivo',
                subtitle: 'CSV, TXT o JSON exportado de tu servicio',
                onTap: _pickFile,
              ),
              const Divider(height: 1, indent: 56, color: Colors.white10),
              _ImportOption(
                icon: Icons.notes_rounded,
                title: 'Pegar lista',
                subtitle: 'Una canción por línea',
                onTap: _pasteList,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'De Spotify, Deezer y Apple Music solo se leen los nombres. El audio se busca aparte.',
          style: TextStyle(color: Colors.white38, fontSize: 13, height: 1.4),
        ),
      ],
    );
  }

  // -------------------------------------------------------------- Revisión

  List<Widget> _buildReview(ImportedPlaylist playlist) {
    final selected = _selected.length;
    final total = playlist.tracks.length;
    return [
      _Entrance(child: _PlaylistHeader(playlist: playlist)),
      const SizedBox(height: 24),
      _Entrance(order: 2, child: _StatusBar(tracks: _selected)),
      if (_matchingNotice != null) ...[
        const SizedBox(height: 12),
        Text(
          _matchingNotice!,
          style: const TextStyle(
            color: Colors.amber,
            fontSize: 13,
            height: 1.4,
          ),
        ),
      ],
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: Text(
              '$selected de $total seleccionadas',
              style: const TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ),
          TextButton(
            style: _quietButtonStyle,
            onPressed: _isMatching ? null : () => _selectAll(selected < total),
            child: Text(selected < total ? 'Elegir todas' : 'Quitar todas'),
          ),
        ],
      ),
      const SizedBox(height: 4),
      for (final (index, track) in playlist.tracks.indexed)
        _Entrance(
          key: ObjectKey(track),
          order: 3 + index.clamp(0, 9),
          enabled: _revealRows,
          child: _ImportedTrackTile(
            track: track,
            enabled: !_isMatching,
            onSelected: (value) => setState(() => track.selected = value),
            onChoose: () => _chooseCandidate(track),
          ),
        ),
    ];
  }

  /// Barra fija: siempre ofrece el siguiente paso, sin bajar toda la lista.
  Widget _buildActionBar(ImportedPlaylist playlist) {
    final eligible = _eligible.length;
    final fresh = _eligible.where((track) => !track.alreadyDownloaded).length;
    final unsearched = _unsearched.length;
    final failed = playlist.errorCount;
    String songs(int count) => '$count ${count == 1 ? 'canción' : 'canciones'}';

    final saveLabel = fresh > 0
        ? 'Descargar ${songs(fresh)}'
        : 'Crear playlist con ${songs(eligible)}';

    final Widget content;
    if (_isMatching) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Buscando $_matchDone de $_matchTotal',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          TweenAnimationBuilder<double>(
            tween: Tween(
              begin: 0,
              end: _matchTotal == 0 ? 0 : _matchDone / _matchTotal,
            ),
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
              color: AppColors.primary,
              backgroundColor: Colors.white10,
            ),
          ),
          const SizedBox(height: 8),
        ],
      );
    } else {
      final VoidCallback? onPrimary;
      final String primaryLabel;
      if (unsearched > 0) {
        onPrimary = _matchTracks;
        primaryLabel = 'Buscar ${songs(unsearched)}';
      } else if (eligible > 0) {
        onPrimary = _confirmDownload;
        primaryLabel = saveLabel;
      } else {
        onPrimary = null;
        primaryLabel = _selected.isEmpty
            ? 'Selecciona canciones'
            : 'Aún no hay canciones listas';
      }
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            style: _importPrimaryButtonStyle,
            onPressed: onPrimary,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: Text(primaryLabel, key: ValueKey(primaryLabel)),
            ),
          ),
          if (unsearched > 0 && eligible > 0)
            TextButton(
              style: _quietButtonStyle,
              onPressed: _confirmDownload,
              child: Text(saveLabel),
            )
          else if (unsearched == 0 && failed > 0)
            TextButton(
              style: _quietButtonStyle,
              onPressed: () => _matchTracks(failedOnly: true),
              child: Text('Volver a buscar ${songs(failed)} sin resultado'),
            ),
        ],
      );
    }

    return Material(
      color: _surface,
      child: SafeArea(
        top: false,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: KeyedSubtree(key: ValueKey(_isMatching), child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// Aparece subiendo un poco, en orden, una sola vez.
class _Entrance extends StatefulWidget {
  final int order;
  final bool enabled;
  final Widget child;

  const _Entrance({
    super.key,
    this.order = 0,
    this.enabled = true,
    required this.child,
  });

  @override
  State<_Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<_Entrance>
    with SingleTickerProviderStateMixin {
  static const int _moveMs = 380;
  static const int _stepMs = 45;

  late final int _delayMs = widget.order * _stepMs;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _delayMs + _moveMs),
    value: widget.enabled ? 0 : 1,
  );
  late final CurvedAnimation _progress = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _delayMs / (_delayMs + _moveMs),
      1,
      curve: Curves.easeOutCubic,
    ),
  );
  late final Animation<Offset> _offset = Tween(
    begin: const Offset(0, 18),
    end: Offset.zero,
  ).animate(_progress);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respetar "quitar animaciones" del teléfono.
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.value < 1 && !_controller.isAnimating) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _progress,
      child: AnimatedBuilder(
        animation: _offset,
        builder: (context, child) =>
            Transform.translate(offset: _offset.value, child: child),
        child: widget.child,
      ),
    );
  }
}

/// Filas de relleno que laten mientras se lee la playlist.
class _LoadingRows extends StatefulWidget {
  const _LoadingRows({super.key});

  @override
  State<_LoadingRows> createState() => _LoadingRowsState();
}

class _LoadingRowsState extends State<_LoadingRows>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat(reverse: true);
  late final Animation<double> _opacity = Tween(
    begin: 0.45,
    end: 1.0,
  ).chain(CurveTween(curve: Curves.easeInOut)).animate(_controller);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static Widget _block(double width, double height, double radius) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: const Color(0xFF262628),
      borderRadius: BorderRadius.circular(radius),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: Column(
        children: [
          for (final width in const [170.0, 130.0, 190.0, 150.0])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  _block(52, 52, 10),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _block(width, 14, 7),
                      const SizedBox(height: 8),
                      _block(width * 0.6, 11, 6),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Servicios compatibles. Al pegar un enlace se enciende el que corresponde.
class _ServicesRow extends StatelessWidget {
  final MusicImportSource? detected;
  const _ServicesRow({required this.detected});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _service(
          2,
          MusicImportSource.spotify,
          const FaIcon(FontAwesomeIcons.spotify, size: 26),
          const Color(0xFF1ED760),
        ),
        _service(
          3,
          MusicImportSource.youtubeMusic,
          const FaIcon(FontAwesomeIcons.youtube, size: 26),
          const Color(0xFFFF4E45),
        ),
        _service(
          4,
          MusicImportSource.deezer,
          const FaIcon(FontAwesomeIcons.deezer, size: 26),
          const Color(0xFFB36BFF),
        ),
        _service(
          5,
          MusicImportSource.appleMusic,
          const FaIcon(FontAwesomeIcons.apple, size: 26),
          const Color(0xFFFF6482),
        ),
      ],
    );
  }

  Widget _service(
    int order,
    MusicImportSource source,
    Widget icon,
    Color color,
  ) {
    final active = detected == source;
    return Expanded(
      child: _Entrance(
        order: order,
        child: AnimatedOpacity(
          opacity: detected == null || active ? 1 : 0.3,
          duration: const Duration(milliseconds: 250),
          child: Column(
            children: [
              AnimatedScale(
                scale: active ? 1.12 : 1,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutBack,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? color.withValues(alpha: 0.18) : _surface,
                    shape: BoxShape.circle,
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(color: active ? color : Colors.white70),
                    child: icon,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                source.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? Colors.white : Colors.white54,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _ImportOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: Colors.white70, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: SettingsLabel(title: title, subtitle: subtitle),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistHeader extends StatelessWidget {
  final ImportedPlaylist playlist;
  const _PlaylistHeader({required this.playlist});

  @override
  Widget build(BuildContext context) {
    final count = playlist.tracks.length;
    final details = [
      playlist.source.label,
      if (playlist.isAlbum) 'Álbum',
      '$count ${count == 1 ? 'canción' : 'canciones'}',
    ].join(' • ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _Artwork(url: playlist.artworkUrl, size: 96, radius: 16),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    details,
                    style: const TextStyle(color: Colors.white54, fontSize: 14),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (playlist.isPartial) ...[
          const SizedBox(height: 14),
          Text(
            playlist.declaredTotal == null
                ? 'El servicio solo mostró parte de la lista. Para traerla completa, importa un CSV.'
                : 'Se leyeron $count de ${playlist.declaredTotal}. Para traerla completa, importa un CSV.',
            style: const TextStyle(
              color: Colors.amber,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}

/// Avance de las canciones seleccionadas en una sola barra de colores.
class _StatusBar extends StatelessWidget {
  final List<ImportedTrack> tracks;
  const _StatusBar({required this.tracks});

  @override
  Widget build(BuildContext context) {
    int saved = 0, ready = 0, review = 0, failed = 0, pending = 0;
    for (final track in tracks) {
      if (track.alreadyDownloaded) {
        saved++;
      } else if (track.error != null) {
        failed++;
      } else if (track.isReady) {
        ready++;
      } else if (track.needsReview) {
        review++;
      } else {
        pending++;
      }
    }
    final segments = [
      (saved, 'ya las tienes', Colors.greenAccent),
      (ready, 'listas', AppColors.primary),
      (review, 'por revisar', Colors.amber),
      (failed, 'sin resultado', Colors.redAccent),
      (pending, 'por buscar', Colors.white24),
    ];
    final parts = segments.where((part) => part.$1 > 0).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Container(
            height: 8,
            color: Colors.white10,
            child: LayoutBuilder(
              builder: (context, constraints) {
                double before = 0;
                final bars = <Widget>[];
                for (final segment in segments) {
                  final width = tracks.isEmpty
                      ? 0.0
                      : constraints.maxWidth * segment.$1 / tracks.length;
                  bars.add(
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                      left: before,
                      top: 0,
                      bottom: 0,
                      width: width,
                      child: ColoredBox(color: segment.$3),
                    ),
                  );
                  before += width;
                }
                return Stack(children: bars);
              },
            ),
          ),
        ),
        if (parts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final part in parts)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: part.$3,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${part.$1} ${part.$2}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ImportedTrackTile extends StatelessWidget {
  final ImportedTrack track;
  final bool enabled;
  final ValueChanged<bool> onSelected;
  final VoidCallback onChoose;

  const _ImportedTrackTile({
    required this.track,
    required this.enabled,
    required this.onSelected,
    required this.onChoose,
  });

  @override
  Widget build(BuildContext context) {
    final duration = track.duration;
    final subtitle = [
      track.artist.isEmpty ? 'Artista desconocido' : track.artist,
      if (duration != null)
        '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}',
    ].join(' • ');
    final canSwap =
        !track.alreadyDownloaded &&
        track.match != null &&
        track.candidates.length > 1;

    return InkWell(
      onTap: enabled ? () => onSelected(!track.selected) : null,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            AnimatedOpacity(
              opacity: track.selected ? 1 : 0.4,
              duration: const Duration(milliseconds: 150),
              child: _Artwork(url: track.artworkUrl, size: 52, radius: 10),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: track.selected ? Colors.white : Colors.white54,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topLeft,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      layoutBuilder: (current, previous) =>
                          current ?? const SizedBox.shrink(),
                      child: KeyedSubtree(
                        key: ValueKey(track.statusLabel),
                        child: _status() ?? const SizedBox(width: double.infinity),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (canSwap)
              IconButton(
                tooltip: 'Ver otras coincidencias',
                onPressed: enabled ? onChoose : null,
                icon: const Icon(
                  Icons.swap_horiz_rounded,
                  color: Colors.white54,
                  size: 22,
                ),
              ),
            Checkbox(
              value: track.selected,
              onChanged: enabled ? (value) => onSelected(value ?? false) : null,
              activeColor: AppColors.primary,
              checkColor: Colors.black,
              side: const BorderSide(color: Colors.white38, width: 1.5),
              shape: const CircleBorder(),
            ),
          ],
        ),
      ),
    );
  }

  /// Solo se muestra cuando hay algo que decir; "pendiente" no aporta.
  Widget? _status() {
    if (track.isMatching) return _statusText('Buscando…', AppColors.primary);
    if (track.alreadyDownloaded) {
      return _statusText('Ya está en tu biblioteca', Colors.greenAccent);
    }
    if (track.error != null) return _statusText(track.error!, Colors.redAccent);
    if (track.needsReview) {
      return TextButton(
        onPressed: enabled ? onChoose : null,
        style: TextButton.styleFrom(
          foregroundColor: Colors.amber,
          padding: EdgeInsets.zero,
          alignment: Alignment.centerLeft,
          minimumSize: const Size(0, 40),
        ),
        child: const Text('Elegir cuál es'),
      );
    }
    if (track.isReady) return _statusText('Lista', AppColors.primary);
    return null;
  }

  static Widget _statusText(String text, Color color) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(text, style: TextStyle(color: color, fontSize: 12)),
  );
}

class _CandidateTile extends StatelessWidget {
  final ImportedTrackCandidate candidate;
  final bool selected;
  final VoidCallback onTap;

  const _CandidateTile({
    required this.candidate,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final seconds = candidate.seconds;
    final duration = seconds == null
        ? ''
        : ' • ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Card(
      color: selected
          ? AppColors.primary.withValues(alpha: 0.1)
          : Colors.white.withValues(alpha: 0.035),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: _Artwork(url: candidate.artworkUrl, size: 48, radius: 8),
        title: Text(
          candidate.title,
          style: const TextStyle(color: Colors.white),
        ),
        subtitle: Text(
          '${candidate.artist}$duration',
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        trailing: Icon(
          selected ? Icons.check_circle : Icons.chevron_right_rounded,
          color: selected ? AppColors.primary : Colors.white38,
        ),
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  final String? url;
  final double size;
  final double radius;
  const _Artwork({required this.url, required this.size, required this.radius});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: Colors.white10,
      child: Icon(
        Icons.music_note_rounded,
        color: Colors.white38,
        size: size * 0.42,
      ),
    );
    final source = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: source == null || source.isEmpty
          ? placeholder
          : CachedNetworkImage(
              imageUrl: source,
              width: size,
              height: size,
              fit: BoxFit.cover,
              placeholder: (context, _) => placeholder,
              errorWidget: (context, _, _) => placeholder,
            ),
    );
  }
}
