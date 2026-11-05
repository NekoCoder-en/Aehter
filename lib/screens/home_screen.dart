import 'dart:io';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../services/audio_manager.dart';
import '../services/cover_backup_service.dart';
import '../services/download_manager.dart';
import '../widgets/mini_player.dart';
import '../widgets/app_toast.dart';
import '../theme/app_colors.dart';

import 'explore_screen.dart';
import 'library_screen.dart';
import '../widgets/alphabet_sidebar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  bool _hasPermission = false;
  int _selectedIndex = 0;
  String _searchQuery = '';
  String? _selectedFolder;
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _syncIconController;

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _syncIconController = AnimationController(vsync: this, duration: const Duration(seconds: 1));
  }

  @override
  void dispose() {
    _syncIconController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _checkPermissions() async {
    // Explicitly check and request notification permission for Android 13+ media notification controls
    if (await Permission.notification.isDenied) {
      await Permission.notification.request();
    }

    PermissionStatus audioStatus = await Permission.audio.status;
    PermissionStatus storageStatus = await Permission.storage.status;

    if (audioStatus.isGranted || storageStatus.isGranted) {
      _grantPermission();
      return;
    }

    Map<Permission, PermissionStatus> statuses = await [
      Permission.storage,
      Permission.audio,
      Permission.notification,
    ].request();

    if (statuses[Permission.audio] == PermissionStatus.granted ||
        statuses[Permission.storage] == PermissionStatus.granted) {
      _grantPermission();
    } else {
      setState(() => _hasPermission = false);
    }
  }

  void _grantPermission() {
    setState(() => _hasPermission = true);
    if (mounted) {
      context.read<AudioManager>().loadSongs();
    }
  }

  Widget _buildHomeContent(AudioManager audioManager) {
    // La sincronización de portadas también arranca sola en la primera apertura.
    if (audioManager.isSyncingCovers && !_syncIconController.isAnimating) {
      _syncIconController.repeat();
    } else if (!audioManager.isSyncingCovers && _syncIconController.isAnimating) {
      _syncIconController.stop();
    }

    // 1. Filtrar por carpeta si hay una seleccionada
    final folderFilteredSongs = audioManager.songs.where((song) {
      if (_selectedFolder != null) {
        final parts = song.data.split('/');
        final folderName = parts.length > 1 ? parts[parts.length - 2] : 'Otras';
        if (folderName != _selectedFolder) return false;
      }
      return true;
    }).toList();

    // 2. Filtrar por texto de búsqueda
    final filteredSongs = folderFilteredSongs.where((song) {
      if (_searchQuery.isEmpty) return true;
      final metadata = audioManager.simulatedMetadata[song.data];
      final title = (metadata != null ? metadata['title'] : song.title)?.toString().toLowerCase() ?? "";
      final artist = (metadata != null ? metadata['artist'] : (song.artist ?? "Desconocido")).toString().toLowerCase();
      return title.contains(_searchQuery.toLowerCase()) || artist.contains(_searchQuery.toLowerCase());
    }).toList();

    // 3. Ordenar alfabéticamente por título si no hay búsqueda activa
    if (_searchQuery.isEmpty) {
      filteredSongs.sort((a, b) {
        final metaA = audioManager.simulatedMetadata[a.data];
        final titleA = (metaA != null ? metaA['title'] : a.title)?.toString() ?? '';
        final metaB = audioManager.simulatedMetadata[b.data];
        final titleB = (metaB != null ? metaB['title'] : b.title)?.toString() ?? '';
        return titleA.toLowerCase().compareTo(titleB.toLowerCase());
      });
    }

    // 4. Mapear primer índice para el scroll alfabético
    final Map<String, int> letterIndices = {};
    for (int i = 0; i < filteredSongs.length; i++) {
      final meta = audioManager.simulatedMetadata[filteredSongs[i].data];
      final title = (meta != null ? meta['title'] : filteredSongs[i].title)?.toString().trim() ?? '';
      if (title.isEmpty) continue;
      String firstChar = title[0].toUpperCase();
      if (!RegExp(r'^[A-Z]$').hasMatch(firstChar)) {
        firstChar = '#';
      }
      letterIndices.putIfAbsent(firstChar, () => i);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Inicio', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 24)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          audioManager.isSyncingCovers
              ? Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: RotationTransition(
                    turns: _syncIconController,
                    child: const Icon(Icons.sync, color: AppColors.primary, size: 22),
                  ),
                )
              : PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, color: Colors.white),
                  color: const Color(0xFF282828),
                  onSelected: (value) {
                    if (value == 'update_covers') {
                      _updateCovers(context, audioManager);
                    } else if (value == 'backup_covers') {
                      _backupCovers(context, audioManager);
                    } else if (value == 'restore_covers') {
                      _restoreCovers(context, audioManager);
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'update_covers',
                      child: Text('Actualizar portadas', style: TextStyle(color: Colors.white)),
                    ),
                    const PopupMenuItem(
                      value: 'backup_covers',
                      child: Text('Respaldar portadas', style: TextStyle(color: Colors.white)),
                    ),
                    const PopupMenuItem(
                      value: 'restore_covers',
                      child: Text('Restaurar respaldo', style: TextStyle(color: Colors.white)),
                    ),
                  ],
                ),
        ],
      ),
      backgroundColor: const Color(0xFF121212),
      body: !_hasPermission
          ? Center(
              child: ElevatedButton(
                onPressed: _checkPermissions,
                child: const Text("Permitir acceso a música"),
              ),
            )
          : audioManager.songs.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  children: [
                    Column(
                      children: [
                        AnimatedSize(
                          duration: const Duration(milliseconds: 250),
                          child: audioManager.isSyncingCovers
                              ? const LinearProgressIndicator(
                                  minHeight: 3,
                                  color: AppColors.primary,
                                  backgroundColor: Colors.transparent,
                                )
                              : const SizedBox(width: double.infinity, height: 0),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      style: const TextStyle(color: Colors.white),
                                      decoration: InputDecoration(
                                        hintText: 'Buscar canciones o artistas...',
                                        hintStyle: TextStyle(color: Colors.grey.shade600),
                                        prefixIcon: Icon(Icons.search, color: Colors.grey.shade400),
                                        filled: true,
                                        fillColor: Colors.grey.shade900,
                                        contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(8.0),
                                          borderSide: BorderSide.none,
                                        ),
                                      ),
                                      onChanged: (value) => setState(() => _searchQuery = value),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    height: 48,
                                    width: 48,
                                    decoration: BoxDecoration(
                                      color: _selectedFolder != null ? AppColors.primary.withValues(alpha: 0.15) : Colors.grey.shade900,
                                      borderRadius: BorderRadius.circular(8.0),
                                      border: _selectedFolder != null ? Border.all(color: AppColors.primary, width: 1) : null,
                                    ),
                                    child: IconButton(
                                      tooltip: 'Filtrar por carpeta',
                                      icon: Icon(
                                        _selectedFolder != null ? Icons.folder : Icons.folder_outlined,
                                        color: _selectedFolder != null ? AppColors.primary : Colors.grey.shade400,
                                      ),
                                      onPressed: () => _showFolderPicker(context, audioManager),
                                    ),
                                  ),
                                ],
                              ),
                              if (_selectedFolder != null) ...[
                                const SizedBox(height: 6),
                                InputChip(
                                  backgroundColor: Colors.grey.shade900,
                                  side: const BorderSide(color: AppColors.primary, width: 0.8),
                                  avatar: const Icon(Icons.folder, color: AppColors.primary, size: 16),
                                  label: Text(
                                    '$_selectedFolder (${filteredSongs.length})',
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                  ),
                                  deleteIcon: const Icon(Icons.close, size: 14, color: Colors.grey),
                                  onDeleted: () => setState(() => _selectedFolder = null),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Expanded(
                          child: Stack(
                            children: [
                              ListView.builder(
                                controller: _scrollController,
                                itemExtent: 72.0,
                                padding: EdgeInsets.only(
                                  right: filteredSongs.length > 20 && _searchQuery.isEmpty ? 24 : 0,
                                  bottom: audioManager.currentSong != null ? 80 : 20,
                                ),
                                itemCount: filteredSongs.length,
                                itemBuilder: (context, index) {
                              final song = filteredSongs[index];
                              final isPlaying = audioManager.currentSong?.id == song.id;
                              
                              final metadata = audioManager.simulatedMetadata[song.data];
                              final artist = metadata != null ? metadata['artist'] : (song.artist ?? "Desconocido");
                              final title = metadata != null ? metadata['title'] : song.title;
                              final artworkUrl = metadata != null ? metadata['artworkUrl'] : null;

                              Widget artworkWidget;
                              if (artworkUrl != null) {
                                 artworkWidget = ClipRRect(
                                   borderRadius: BorderRadius.circular(4),
                                   child: artworkUrl.startsWith('file://')
                                    // cacheWidth/Height: decodificar a tamaño de miniatura, no la portada de 1080px.
                                    ? Image.file(File(artworkUrl.replaceFirst('file://', '')), width: 50, height: 50, cacheWidth: 150, cacheHeight: 150, fit: BoxFit.cover)
                                     : CachedNetworkImage(
                                         imageUrl: artworkUrl,
                                         width: 50,
                                         height: 50,
                                         fit: BoxFit.cover,
                                         errorWidget: (context, url, error) => QueryArtworkWidget(
                                           id: song.id,
                                           type: ArtworkType.AUDIO,
                                           artworkWidth: 50,
                                           artworkHeight: 50,
                                           size: 200,
                                           nullArtworkWidget: Container(
                                             width: 50,
                                             height: 50,
                                             decoration: BoxDecoration(
                                               color: Colors.grey.shade800,
                                               borderRadius: BorderRadius.circular(4),
                                             ),
                                             child: const Center(
                                               child: FaIcon(FontAwesomeIcons.music, color: Colors.grey, size: 20),
                                             ),
                                           ),
                                         ),
                                       ),
                                 );
                              } else {
                                 artworkWidget = QueryArtworkWidget(
                                  id: song.id,
                                  type: ArtworkType.AUDIO,
                                  nullArtworkWidget: Container(
                                    width: 50,
                                    height: 50,
                                    decoration: BoxDecoration(
                                      color: Colors.grey.shade800,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const FaIcon(FontAwesomeIcons.music, color: Colors.grey),
                                  ),
                                );
                              }

                              return ListTile(
                                leading: artworkWidget,
                                title: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isPlaying ? AppColors.primary : Colors.white,
                                    fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                                subtitle: Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.grey),
                                ),
                                onTap: () {
                                  // La cola es la lista tal como se ve (orden alfabético,
                                  // carpeta y búsqueda); si no, "siguiente" brincaba a
                                  // canciones en el orden interno de MediaStore.
                                  audioManager.playQueue(filteredSongs, index);
                                },
                                onLongPress: () {
                                  showModalBottomSheet(
                                    context: context,
                                    backgroundColor: const Color(0xFF282828),
                                    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
                                    builder: (context) => SafeArea(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ListTile(
                                            leading: const Icon(Icons.visibility_off, color: Colors.white),
                                            title: const Text('Ocultar canción', style: TextStyle(color: Colors.white)),
                                            onTap: () {
                                              Navigator.pop(context);
                                              audioManager.hideSong(song.data);
                                              AppToast.show(context, 'Canción ocultada: $title', type: AppToastType.success);
                                            },
                                          ),
                                          ListTile(
                                            leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                            title: const Text('Eliminar canción', style: TextStyle(color: Colors.redAccent)),
                                            onTap: () {
                                              Navigator.pop(context);
                                              _confirmDeleteSong(context, audioManager, song.data, title);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                          if (filteredSongs.length > 20 && _searchQuery.isEmpty)
                            Positioned(
                              right: 2,
                              top: 8,
                              bottom: audioManager.currentSong != null ? 88 : 28,
                              child: AlphabetSidebar(
                                alphabet: const [
                                  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
                                  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', '#'
                                ],
                                availableLetters: letterIndices.keys.toSet(),
                                onLetterSelected: (letter) {
                                  final targetIndex = letterIndices[letter];
                                  if (targetIndex != null && _scrollController.hasClients) {
                                    final targetOffset = (targetIndex * 72.0).clamp(0.0, _scrollController.position.maxScrollExtent);
                                    _scrollController.jumpTo(targetOffset);
                                  }
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                    if (audioManager.currentSong != null)
                      const Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: MiniPlayer(),
                      ),
                  ],
                ),
    );
  }

  void _showFolderPicker(BuildContext context, AudioManager audioManager) {
    final Map<String, int> folderCounts = {};
    for (final song in audioManager.songs) {
      final parts = song.data.split('/');
      final folderName = parts.length > 1 ? parts[parts.length - 2] : 'Otras';
      folderCounts[folderName] = (folderCounts[folderName] ?? 0) + 1;
    }
    final sortedFolders = folderCounts.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade700,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.folder_open, color: AppColors.primary, size: 22),
                    SizedBox(width: 8),
                    Text(
                      'Filtrar por carpeta',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.all_inclusive, color: Colors.white70),
                      title: const Text('Todas las canciones', style: TextStyle(color: Colors.white)),
                      subtitle: Text('${audioManager.songs.length} canciones', style: TextStyle(color: Colors.grey.shade400)),
                      trailing: _selectedFolder == null ? const Icon(Icons.check, color: AppColors.primary) : null,
                      onTap: () {
                        setState(() => _selectedFolder = null);
                        Navigator.pop(context);
                      },
                    ),
                    ...sortedFolders.map((folder) {
                      final isSelected = _selectedFolder == folder;
                      return ListTile(
                        leading: Icon(Icons.folder, color: isSelected ? AppColors.primary : Colors.grey.shade400),
                        title: Text(
                          folder,
                          style: TextStyle(
                            color: isSelected ? AppColors.primary : Colors.white,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        subtitle: Text(
                          '${folderCounts[folder]} canciones',
                          style: TextStyle(color: Colors.grey.shade400, fontSize: 13),
                        ),
                        trailing: isSelected ? const Icon(Icons.check, color: AppColors.primary) : null,
                        onTap: () {
                          setState(() => _selectedFolder = folder);
                          Navigator.pop(context);
                        },
                      );
                    }),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _updateCovers(BuildContext context, AudioManager audioManager) {
    _syncIconController.repeat();
    AppToast.show(context, 'Actualizando portadas...', type: AppToastType.info);
    audioManager.syncMissingCovers(manual: true).then((_) async {
      _syncIconController.stop();
      if (!mounted) return;
      // Refresca la pantalla de inicio para reflejar las portadas nuevas.
      await audioManager.loadSongs();
      if (!mounted) return;
      AppToast.show(context, 'Portadas actualizadas', type: AppToastType.success);
    });
  }

  Future<void> _backupCovers(BuildContext context, AudioManager audioManager) async {
    AppToast.show(context, 'Preparando respaldo...', type: AppToastType.info);
    try {
      await CoverBackupService.exportBackup(audioManager);
    } catch (e) {
      if (!context.mounted) return;
      AppToast.show(context, 'No se pudo crear el respaldo', type: AppToastType.error);
    }
  }

  Future<void> _restoreCovers(BuildContext context, AudioManager audioManager) async {
    try {
      final count = await CoverBackupService.importBackup(audioManager);
      if (count == null || !context.mounted) return;
      AppToast.show(context, 'Respaldo restaurado: $count canciones', type: AppToastType.success);
    } catch (e) {
      if (!context.mounted) return;
      AppToast.show(context, 'Ese archivo no es un respaldo válido', type: AppToastType.error);
    }
  }

  void _confirmDeleteSong(BuildContext context, AudioManager audioManager, String path, String title) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF282828),
        title: const Text('Eliminar canción', style: TextStyle(color: Colors.white)),
        content: Text(
          '¿Seguro que quieres eliminar "$title" de tu dispositivo? Esta acción no se puede deshacer.',
          style: const TextStyle(color: Colors.grey),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              audioManager.deleteSong(path);
              AppToast.show(context, 'Canción eliminada: $title', type: AppToastType.success);
            },
            child: const Text('Eliminar', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
  }

  void _showDownloads(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (context) {
        return Consumer<DownloadManager>(
          builder: (context, downloadManager, child) {
            final queue = downloadManager.queue;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text("Descargas Activas", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                      TextButton(
                        onPressed: downloadManager.clearCompleted,
                        child: const Text("Limpiar completadas", style: TextStyle(color: AppColors.primary)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: queue.isEmpty
                      ? Center(child: Text("No hay descargas", style: TextStyle(color: Colors.grey.shade500)))
                      : ListView.builder(
                          itemCount: queue.length,
                          itemBuilder: (context, index) {
                            final task = queue[index];
                            return ListTile(
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: task.artworkUrl != null
                                    ? (task.artworkUrl!.startsWith('file://')
                                      ? Image.file(File(task.artworkUrl!.replaceFirst('file://', '')), width: 40, height: 40, fit: BoxFit.cover)
                                      : CachedNetworkImage(
                                          imageUrl: task.artworkUrl!,
                                          width: 40,
                                          height: 40,
                                          fit: BoxFit.cover,
                                          errorWidget: (context, url, error) => Container(
                                            width: 40,
                                            height: 40,
                                            color: Colors.grey.shade800,
                                            child: const Center(
                                              child: FaIcon(FontAwesomeIcons.music, color: Colors.grey, size: 16),
                                            ),
                                          ),
                                        ))
                                    : Container(width: 40, height: 40, color: Colors.grey.shade800),
                              ),
                              title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              subtitle: task.isCompleted
                                  ? const Text("Completado", style: TextStyle(color: AppColors.primary))
                                  : task.hasError
                                      ? const Text("Error", style: TextStyle(color: Colors.red))
                                      : task.isDownloading
                                          ? LinearProgressIndicator(value: task.progress > 0 ? task.progress : null, color: AppColors.primary)
                                          : const Text("En cola...", style: TextStyle(color: Colors.grey)),
                              trailing: task.isCompleted
                                  ? const FaIcon(FontAwesomeIcons.check, color: AppColors.primary, size: 16)
                                  : task.hasError
                                      ? const FaIcon(FontAwesomeIcons.xmark, color: Colors.red, size: 16)
                                      : Text("${(task.progress * 100).toInt()}%", style: const TextStyle(color: Colors.grey, fontSize: 12)),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final audioManager = context.watch<AudioManager>();

    final List<Widget> pages = [
      _buildHomeContent(audioManager),
      const ExploreScreen(),
      const LibraryScreen(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: pages,
      ),
      // Scoped a un Consumer propio: el progreso de descarga notifica muy seguido
      // (varias veces por segundo) y no debe reconstruir toda la pantalla de inicio.
      floatingActionButton: Consumer<DownloadManager>(
        builder: (context, downloadManager, child) {
          if (_selectedIndex != 1 || downloadManager.queue.isEmpty) return const SizedBox.shrink();
          return FloatingActionButton(
            backgroundColor: AppColors.primary,
            onPressed: () => _showDownloads(context),
            child: Stack(
              alignment: Alignment.center,
              children: [
                const FaIcon(FontAwesomeIcons.download, color: Colors.black),
                if (downloadManager.hasActiveDownloads)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        "${downloadManager.activeDownloadsCount}",
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),

      bottomNavigationBar: BottomNavigationBar(
        backgroundColor: const Color(0xFF1A1A1A),
        selectedItemColor: Colors.white,
        unselectedItemColor: Colors.grey,
        type: BottomNavigationBarType.fixed,
        currentIndex: _selectedIndex >= pages.length ? 0 : _selectedIndex,
        onTap: (index) => setState(() => _selectedIndex = index),
        items: const [
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.house), label: 'Inicio'),
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.compass), label: 'Explorar'),
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.book), label: 'Biblioteca'),
        ],
      ),
    );
  }
}

