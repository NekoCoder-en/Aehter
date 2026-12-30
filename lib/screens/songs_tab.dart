import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../services/audio_manager.dart';
import '../theme/app_colors.dart';
import '../utils/title_sort.dart';
import '../widgets/alphabet_sidebar.dart';
import '../widgets/app_toast.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_artwork.dart';
import '../widgets/song_info_sheet.dart';
import '../widgets/song_row.dart';
import 'settings_screen.dart';

const Color _sheetColor = Color(0xFF1E1E1E);
const RoundedRectangleBorder _sheetShape =
    RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20)));

/// Canción con sus textos ya resueltos, para no recalcularlos en cada build.
class _SongEntry {
  final SongModel song;
  final String title;
  final String artist;
  final String? artworkUrl;
  final String folder;
  final String sortKey;
  final String searchText;

  _SongEntry({
    required this.song,
    required this.title,
    required this.artist,
    required this.artworkUrl,
  })  : folder = _parentFolder(song.data),
        sortKey = titleSortKey(title),
        searchText = foldText('$title\n$artist');

  static String _parentFolder(String path) {
    final slash = path.lastIndexOf('/');
    return slash > 0 ? path.substring(0, slash) : '';
  }
}

String _folderName(String folder) => folder.isEmpty ? 'Otras' : folder.split('/').last;

/// Pestaña Inicio: la lista de canciones del teléfono.
class SongsTab extends StatefulWidget {
  final VoidCallback onExplore;

  const SongsTab({super.key, required this.onExplore});

  @override
  State<SongsTab> createState() => _SongsTabState();
}

class _SongsTabState extends State<SongsTab> with WidgetsBindingObserver {
  static const List<String> _alphabet = [
    'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
    'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', '#',
  ];

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  bool _hasPermission = false;
  bool _isCheckingPermission = true;
  bool _isRequestingPermission = false;

  String _query = '';
  String? _folder;

  // Resultado guardado: _all solo se rehace cuando cambia la biblioteca, y
  // _visible cuando además cambia la búsqueda o la carpeta.
  int _loadedVersion = -1;
  List<_SongEntry> _all = const [];
  List<_SongEntry> _visible = const [];
  Map<String, int> _letterIndex = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- Permisos

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al volver de Ajustes con el permiso ya dado, cargar sin pedir nada.
    if (state == AppLifecycleState.resumed && !_hasPermission && !_isRequestingPermission) {
      _isAudioGranted().then((granted) {
        if (granted) _onPermissionGranted();
      });
    }
  }

  Future<bool> _isAudioGranted() async =>
      await Permission.audio.status.isGranted || await Permission.storage.status.isGranted;

  Future<void> _requestPermissions({bool fromButton = false}) async {
    if (_isRequestingPermission) return;
    _isRequestingPermission = true;
    try {
      if (!await _isAudioGranted()) {
        final timer = Stopwatch()..start();
        await [Permission.storage, Permission.audio].request();
        // Si Android ya no quiere preguntar, responde al instante sin mostrar
        // el diálogo; la única salida es Ajustes.
        if (fromButton && !await _isAudioGranted() && timer.elapsedMilliseconds < 500) {
          await openAppSettings();
          return;
        }
      }

      if (await _isAudioGranted()) {
        _onPermissionGranted();
      }

      // Android 13+: necesario para los controles en la notificación. Va
      // después para no retrasar la lista.
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } finally {
      _isRequestingPermission = false;
      if (mounted && _isCheckingPermission) {
        setState(() => _isCheckingPermission = false);
      }
    }
  }

  void _onPermissionGranted() {
    if (!mounted || _hasPermission) return;
    setState(() {
      _hasPermission = true;
      _isCheckingPermission = false;
    });
    context.read<AudioManager>().loadSongs();
  }

  // ------------------------------------------------------------------- Datos

  void _reloadLibrary(AudioManager manager) {
    _loadedVersion = manager.libraryVersion;
    _all = [
      for (final song in manager.songs)
        _SongEntry(
          song: song,
          title: manager.displayTitle(song),
          artist: manager.displayArtist(song),
          artworkUrl: manager.simulatedMetadata[song.data]?['artworkUrl']?.toString(),
        ),
    ]..sort((a, b) => a.sortKey.compareTo(b.sortKey));
    _applyFilters();
  }

  void _applyFilters() {
    final query = foldText(_query.trim());
    _visible = [
      for (final entry in _all)
        if ((_folder == null || entry.folder == _folder) && (query.isEmpty || entry.searchText.contains(query))) entry,
    ];
    final letters = <String, int>{};
    for (int i = 0; i < _visible.length; i++) {
      letters.putIfAbsent(indexLetter(_visible[i].sortKey), () => i);
    }
    _letterIndex = letters;
  }

  void _setFilters({required String query, required String? folder}) {
    setState(() {
      _query = query;
      _folder = folder;
      _applyFilters();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _clearSearch() {
    _searchController.clear();
    _setFilters(query: '', folder: _folder);
  }

  void _jumpToLetter(String letter) {
    final index = _letterIndex[letter];
    if (index == null || !_scrollController.hasClients) return;
    _scrollController.jumpTo((index * SongRow.height).clamp(0.0, _scrollController.position.maxScrollExtent));
  }

  void _play(int index) {
    // La cola es la lista tal como se ve (orden, carpeta y búsqueda).
    context.read<AudioManager>().playQueue([for (final entry in _visible) entry.song], index);
  }

  // ---------------------------------------------------------------- Interfaz

  @override
  Widget build(BuildContext context) {
    // Solo se reconstruye cuando cambia algo de esto, no con cada aviso del
    // reproductor. Cada fila vigila por su cuenta si es la que suena.
    final state = context.select<AudioManager, ({int version, bool loading, bool syncing, bool hasSong})>(
      (m) => (
        version: m.libraryVersion,
        loading: m.isLoadingSongs || !m.hasLoadedSongs,
        syncing: m.isSyncingCovers,
        hasSong: m.currentSong != null,
      ),
    );
    if (state.version != _loadedVersion) _reloadLibrary(context.read<AudioManager>());

    final Widget content;
    if (_isCheckingPermission || (_hasPermission && _all.isEmpty && state.loading)) {
      content = const Center(child: CircularProgressIndicator(color: AppColors.primary));
    } else if (!_hasPermission) {
      content = _Message(
        icon: Icons.lock_outline,
        title: 'Falta el permiso de música',
        text: 'Aether lo necesita para mostrar las canciones de tu teléfono.',
        actionLabel: 'Permitir acceso',
        onAction: () => _requestPermissions(fromButton: true),
      );
    } else if (_all.isEmpty) {
      content = _Message(
        icon: Icons.library_music_outlined,
        title: 'Aún no hay música',
        text: 'Busca y descarga canciones desde Explorar.',
        actionLabel: 'Ir a Explorar',
        onAction: widget.onExplore,
        secondaryLabel: 'Actualizar',
        onSecondary: () => context.read<AudioManager>().loadSongs(),
      );
    } else {
      content = Column(
        children: [
          _buildSearch(),
          if (_folder != null) _buildFolderChip(),
          const SizedBox(height: 4),
          Expanded(child: _buildList(state.hasSong)),
        ],
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                _buildHeader(state.syncing),
                Expanded(child: content),
              ],
            ),
            if (_hasPermission && state.hasSong)
              const Positioned(left: 0, right: 0, bottom: 0, child: MiniPlayer()),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool syncing) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 6, 6),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Tu música',
              style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.5),
            ),
          ),
          if (syncing)
            const Tooltip(
              message: 'Buscando portadas…',
              triggerMode: TooltipTriggerMode.tap,
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.sync, color: AppColors.primary, size: 20),
              ),
            ),
          IconButton(
            tooltip: 'Configuración',
            icon: const Icon(Icons.settings_outlined, color: Colors.white70),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => _setFilters(query: value, folder: _folder),
        style: const TextStyle(color: Colors.white, fontSize: 15),
        cursorColor: AppColors.primary,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Buscar en ${_all.length} ${_all.length == 1 ? 'canción' : 'canciones'}',
          hintStyle: const TextStyle(color: Colors.white38),
          prefixIcon: const Icon(Icons.search, color: Colors.white38, size: 22),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_query.isNotEmpty)
                IconButton(
                  tooltip: 'Borrar búsqueda',
                  icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                  onPressed: _clearSearch,
                ),
              IconButton(
                tooltip: 'Filtrar por carpeta',
                icon: Icon(
                  _folder != null ? Icons.folder : Icons.folder_outlined,
                  color: _folder != null ? AppColors.primary : Colors.white54,
                  size: 22,
                ),
                onPressed: _showFolderPicker,
              ),
            ],
          ),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.07),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      ),
    );
  }

  Widget _buildFolderChip() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: InputChip(
          label: Text('${_folderName(_folder!)} · ${_visible.length}', style: const TextStyle(color: AppColors.primary, fontSize: 13)),
          backgroundColor: AppColors.primary.withValues(alpha: 0.12),
          side: BorderSide.none,
          shape: const StadiumBorder(),
          deleteIcon: const Icon(Icons.close, size: 16, color: AppColors.primary),
          onDeleted: () => _setFilters(query: _query, folder: null),
        ),
      ),
    );
  }

  Widget _buildList(bool hasSong) {
    if (_visible.isEmpty) {
      return const Center(
        child: Text('No se encontraron canciones', style: TextStyle(color: Colors.white54)),
      );
    }

    final showIndex = _visible.length > 20 && _query.isEmpty;
    return Stack(
      children: [
        ListView.builder(
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemExtent: SongRow.height,
          padding: EdgeInsets.only(right: showIndex ? 20 : 0, bottom: hasSong ? 88 : 20),
          itemCount: _visible.length,
          itemBuilder: (context, index) {
            final entry = _visible[index];
            return SongRow(
              song: entry.song,
              title: entry.title,
              artist: entry.artist,
              artworkUrl: entry.artworkUrl,
              onTap: () => _play(index),
              onLongPress: () => _showSongOptions(entry),
            );
          },
        ),
        if (showIndex)
          Positioned(
            right: 2,
            top: 8,
            bottom: hasSong ? 88 : 28,
            child: AlphabetSidebar(
              alphabet: _alphabet,
              availableLetters: _letterIndex.keys.toSet(),
              onLetterSelected: _jumpToLetter,
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------- Acciones

  void _showFolderPicker() {
    final counts = <String, int>{};
    for (final entry in _all) {
      counts[entry.folder] = (counts[entry.folder] ?? 0) + 1;
    }
    final folders = counts.keys.toList()
      ..sort((a, b) => titleSortKey(_folderName(a)).compareTo(titleSortKey(_folderName(b))));
    // Carpetas distintas con el mismo nombre: mostrar también dónde están.
    final names = <String, int>{};
    for (final folder in folders) {
      names[_folderName(folder)] = (names[_folderName(folder)] ?? 0) + 1;
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _sheetColor,
      shape: _sheetShape,
      showDragHandle: true,
      builder: (sheetContext) {
        Widget option(String? folder, String name, String detail) {
          final selected = _folder == folder;
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(name, style: TextStyle(color: selected ? AppColors.primary : Colors.white)),
            subtitle: Text(detail, style: const TextStyle(color: Colors.white54, fontSize: 13)),
            trailing: selected ? const Icon(Icons.check, color: AppColors.primary) : null,
            onTap: () {
              Navigator.pop(sheetContext);
              _setFilters(query: _query, folder: folder);
            },
          );
        }

        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              option(null, 'Todas las canciones', '${_all.length}'),
              for (final folder in folders)
                option(
                  folder,
                  _folderName(folder),
                  names[_folderName(folder)]! > 1 ? '${counts[folder]} · $folder' : '${counts[folder]}',
                ),
            ],
          ),
        );
      },
    );
  }

  void _showSongOptions(_SongEntry entry) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _sheetColor,
      shape: _sheetShape,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: SongArtwork(songId: entry.song.id, artworkUrl: entry.artworkUrl, size: 48),
              title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                entry.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54),
              ),
            ),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.edit_outlined, color: Colors.white70),
              title: const Text('Corregir artista y portada'),
              onTap: () {
                Navigator.pop(sheetContext);
                showSongInfoSheet(context, entry.song);
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.visibility_off_outlined, color: Colors.white70),
              title: const Text('Ocultar canción'),
              onTap: () {
                Navigator.pop(sheetContext);
                context.read<AudioManager>().hideSong(entry.song.data);
                AppToast.show(context, 'Canción ocultada: ${entry.title}', type: AppToastType.success);
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Eliminar canción', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.pop(sheetContext);
                _deleteSong(entry);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSong(_SongEntry entry) async {
    final manager = context.read<AudioManager>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF282828),
        title: const Text('Eliminar canción', style: TextStyle(color: Colors.white)),
        content: Text(
          '¿Seguro que quieres eliminar "${entry.title}" de tu dispositivo? Esta acción no se puede deshacer.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final deleted = await manager.deleteSong(entry.song);
    if (!mounted) return;
    if (deleted) {
      AppToast.show(context, 'Canción eliminada: ${entry.title}', type: AppToastType.success);
    } else {
      AppToast.show(context, 'No se borró: ${entry.title}', type: AppToastType.error);
    }
  }
}

/// Aviso centrado: sin permiso o sin música.
class _Message extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    required this.actionLabel,
    required this.onAction,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 0, 40, 80),
        child: Column(
          children: [
            Icon(icon, size: 52, color: Colors.white24),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 14)),
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.black),
              onPressed: onAction,
              child: Text(actionLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (secondaryLabel != null)
              TextButton(
                onPressed: onSecondary,
                child: Text(secondaryLabel!, style: const TextStyle(color: Colors.white70)),
              ),
          ],
        ),
      ),
    );
  }
}
