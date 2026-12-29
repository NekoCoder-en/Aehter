/* lib/screens/explore_screen.dart */
import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dart_ytmusic_api/dart_ytmusic_api.dart' as ytmusic;
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../services/music_brainz_service.dart';
import '../services/youtube_stream_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_toast.dart';
import '../widgets/downloads_sheet.dart';
import '../widgets/mini_player.dart';

class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  final TextEditingController _searchController = TextEditingController();
  final YouTubeStreamService _ytStreams = YouTubeStreamService();
  final ytmusic.YTMusic _ytm = ytmusic.YTMusic();
  final MusicBrainzService _musicBrainz = MusicBrainzService();

  List<Map<String, dynamic>> _searchResults = [];
  List<AlbumItem> _albumResults = [];
  AlbumItem? _openedAlbum;
  List<Map<String, dynamic>> _albumTracks = [];
  bool _isLoadingAlbum = false;
  bool _isSearching = false;
  bool _searchAlbumsMode = false;
  bool _ytmReady = false;
  Future<void>? _ytmInitFuture;

  String? _previewingId;
  bool _previewLoading = false;
  final Map<String, String> _previewFileCache = {};
  StreamSubscription? _playerStateSub;

  @override
  void initState() {
    super.initState();
    _ensureYtmInitialized();
    AudioManager().addListener(_onAudioManagerChanged);
    _playerStateSub = AudioManager().audioPlayer.playerStateStream.listen((
      state,
    ) {
      if (state.processingState == ProcessingState.completed &&
          _previewingId != null &&
          mounted) {
        AudioManager().stopExternalPreview();
        setState(() => _previewingId = null);
      }
    });
  }

  /// Si se puso otra canción durante una vista previa, esta ya terminó.
  void _onAudioManagerChanged() {
    if (!mounted || _previewingId == null || _previewLoading) return;
    if (!AudioManager().isPreviewingExternal) {
      setState(() => _previewingId = null);
    }
  }

  Future<void> _ensureYtmInitialized() async {
    if (_ytmReady) return;
    await (_ytmInitFuture ??= _ytm
        .initialize()
        .then((_) {
          _ytmReady = true;
        })
        .catchError((e) {
          _ytmInitFuture = null;
          debugPrint('Error inicializando YTMusic: $e');
        }));
  }

  Future<void> _togglePreview(Map<String, dynamic> songData) async {
    if (!await _ensureVideoId(songData) || !mounted) return;
    final id = songData['id'] as String;
    final audioManager = AudioManager();

    if (_previewingId == id) {
      await audioManager.stopExternalPreview();
      if (mounted) {
        setState(() {
          _previewingId = null;
          _previewLoading = false;
        });
      }
      return;
    }

    // Si estaba sonando otra vista previa, detenerla antes de cargar la nueva.
    if (_previewingId != null) {
      await audioManager.stopExternalPreview();
    }

    setState(() {
      _previewingId = id;
      _previewLoading = true;
    });

    try {
      final localPath = await _getPreviewFile(
        id,
        title: songData['title'] as String?,
        artist: songData['author'] as String?,
      );
      // Si el usuario canceló o tocó otra canción mientras cargaba, abortar.
      if (!mounted || _previewingId != id) return;

      await audioManager.playExternalPreview(
        localPath,
        title: songData['title'] as String? ?? 'Vista previa',
        artist: songData['author'] as String?,
        isLocalFile: true,
      );
      if (!mounted || _previewingId != id) return;
      setState(() => _previewLoading = false);
    } catch (e) {
      debugPrint('Error reproduciendo vista previa ($id): $e');
      if (mounted && _previewingId == id) {
        setState(() {
          _previewLoading = false;
          _previewingId = null;
        });
        AppToast.show(
          context,
          e is YoutubeBlockedException
              ? e.message
              : 'No se pudo reproducir la vista previa',
          type: AppToastType.error,
        );
      }
    }
  }

  Future<String> _getPreviewFile(
    String id, {
    String? title,
    String? artist,
  }) async {
    final cached = _previewFileCache[id];
    if (cached != null) {
      final f = File(cached);
      if (f.existsSync() && f.lengthSync() > 4096) {
        return cached;
      }
    }

    final manifest = await _ytStreams.getManifest(
      id,
      title: title,
      artist: artist,
    );

    // Preferir audioOnly M4A de bajo bitrate (~48 kbps): ~320 KB equivalen a
    // ~45 segundos de audio limpio con encabezado MP4 completo y arrancan casi
    // al instante incluso en datos móviles 4G.
    StreamInfo? streamInfo;
    String ext = 'm4a';
    int maxPreviewBytes = 320 * 1024;

    final mp4Audio =
        manifest.audioOnly
            .where((s) => s.container == StreamContainer.mp4)
            .toList()
          ..sort(
            (a, b) =>
                a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
          );

    if (mp4Audio.isNotEmpty) {
      streamInfo = mp4Audio.first;
      ext = 'm4a';
      // ~35 segundos según el bitrate real de la pista elegida
      final bytesPerSec = (streamInfo.bitrate.bitsPerSecond / 8).round();
      maxPreviewBytes = (bytesPerSec * 35).clamp(240 * 1024, 800 * 1024);
    } else if (manifest.audioOnly.isNotEmpty) {
      final webmAudio = manifest.audioOnly.toList()
        ..sort(
          (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
        );
      streamInfo = webmAudio.first;
      ext = streamInfo.container.name;
      final bytesPerSec = (streamInfo.bitrate.bitsPerSecond / 8).round();
      maxPreviewBytes = (bytesPerSec * 35).clamp(240 * 1024, 800 * 1024);
    } else if (manifest.muxed.isNotEmpty) {
      final muxed = manifest.muxed.toList()
        ..sort(
          (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
        );
      streamInfo = muxed.first;
      ext = streamInfo.container.name;
      maxPreviewBytes = 1400 * 1024;
    }

    if (streamInfo == null) {
      throw StateError('No hay pistas disponibles para la vista previa');
    }

    final tempDir = await getTemporaryDirectory();
    final filePath = '${tempDir.path}/preview_${id}_v2.$ext';

    await _ytStreams.downloadStreamToFile(
      streamInfo,
      filePath,
      maxBytes: maxPreviewBytes,
    );

    final outFile = File(filePath);
    if (!outFile.existsSync() || outFile.lengthSync() < 2048) {
      throw StateError('Archivo de vista previa incompleto');
    }

    _previewFileCache[id] = filePath;
    return filePath;
  }

  Future<void> _search(String query) async {
    if (query.trim().isEmpty) return;

    context.read<DownloadManager>().refreshDownloadedIndex();
    setState(() {
      _isSearching = true;
      _searchResults.clear();
      _albumResults = [];
      _resetOpenedAlbum();
    });

    try {
      if (_searchAlbumsMode) {
        final results = await _musicBrainz.searchAlbums(query);
        if (!mounted) return;
        setState(() {
          _albumResults = results;
          _isSearching = false;
        });
      } else {
        await _ensureYtmInitialized();

        // searchSongs() y searchVideos() devuelven artista y duración reales;
        // search() genérico de dart_ytmusic_api tiene un bug de columnas que
        // pone la duración como nombre de artista ("3:44 • 3:44") o duración 0:00.
        List<ytmusic.SongDetailed> songs = [];
        List<ytmusic.VideoDetailed> videos = [];
        try {
          final res = await Future.wait([
            _ytm.searchSongs(query),
            _ytm.searchVideos(query),
          ]);
          songs = res[0] as List<ytmusic.SongDetailed>;
          videos = res[1] as List<ytmusic.VideoDetailed>;
        } catch (e) {
          debugPrint(
            'YTM searchSongs/searchVideos falló, usando respaldo YT: $e',
          );
        }

        final List<Map<String, dynamic>> parsedResults = [];
        final Set<String> seenIds = {};

        for (final res in songs) {
          if (res.videoId.isEmpty || !seenIds.add(res.videoId)) continue;
          parsedResults.add({
            'id': res.videoId,
            'title': res.name,
            'author': res.artist.name,
            'duration': res.duration != null
                ? Duration(seconds: res.duration!)
                : null,
            'thumbnail': res.thumbnails.isNotEmpty
                ? res.thumbnails.last.url.replaceFirst(
                    RegExp(r'=w\d+-h\d+.*'),
                    '=w1080-h1080',
                  )
                : 'https://i.ytimg.com/vi/${res.videoId}/hqdefault.jpg',
            'type': 'song',
          });
        }

        for (final res in videos) {
          if (res.videoId.isEmpty || !seenIds.add(res.videoId)) continue;
          parsedResults.add({
            'id': res.videoId,
            'title': res.name,
            'author': res.artist.name,
            'duration': res.duration != null
                ? Duration(seconds: res.duration!)
                : null,
            'thumbnail': res.thumbnails.isNotEmpty
                ? res.thumbnails.last.url.replaceFirst(
                    RegExp(r'=w\d+-h\d+.*'),
                    '=w1080-h1080',
                  )
                : 'https://i.ytimg.com/vi/${res.videoId}/hqdefault.jpg',
            'type': 'video',
          });
        }

        // Respaldo con búsqueda directa de YouTube si YTMusic no devolvió nada.
        if (parsedResults.isEmpty) {
          final ytResults = await _ytStreams.yt.search.search(query);
          for (final v in ytResults) {
            if (!seenIds.add(v.id.value)) continue;
            parsedResults.add({
              'id': v.id.value,
              'title': v.title,
              'author': v.author,
              'duration': v.duration,
              'thumbnail': v.thumbnails.highResUrl,
              'type': 'video',
            });
          }
        }

        if (!mounted) return;
        setState(() {
          _searchResults = parsedResults;
          _isSearching = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
      });
      AppToast.show(context, 'Error al buscar: $e', type: AppToastType.error);
    }
  }

  void _startVideoDownload(
    Map<String, dynamic> songData,
    VideoQualityOption option,
  ) {
    context.read<DownloadManager>().addVideoDownload(
      songData['id'] as String,
      songData['title'] as String,
      artworkUrl: songData['thumbnail'] as String?,
      artistName: songData['author'] as String?,
      itag: option.videoItag,
      audioItag: option.audioItag,
      isMuxed: option.isMuxed,
      qualityLabel: option.qualityLabel,
    );
    AppToast.show(
      context,
      'Descargando video (${option.qualityLabel}): ${songData['title']}',
      type: AppToastType.success,
      duration: const Duration(seconds: 2),
    );
  }

  void _startAudioDownload(
    Map<String, dynamic> songData,
    AudioQualityOption option,
  ) {
    context.read<DownloadManager>().addDownload(
      songData['id'] as String,
      songData['title'] as String,
      artworkUrl: songData['thumbnail'] as String?,
      artistName: songData['author'] as String?,
      albumName: songData['album'] as String?,
      itag: option.itag,
      targetBitrate: option.bitrateBps,
      qualityLabel: option.label,
    );
    AppToast.show(
      context,
      'Descargando audio (${option.label}): ${songData['title']}',
      type: AppToastType.success,
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _showDownloadOptions(Map<String, dynamic> songData) async {
    if (!await _ensureVideoId(songData) || !mounted) return;
    Future<StreamManifest> manifestFuture = _ytStreams.getManifest(
      songData['id'] as String,
      title: songData['title'] as String?,
      artist: songData['author'] as String?,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(sheetContext).size.height * 0.78,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 12, bottom: 8),
                      child: SizedBox(
                        width: 40,
                        height: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.all(Radius.circular(2)),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20.0),
                      child: Text(
                        songData['title'] as String,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if ((songData['author'] as String?)?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: 2,
                          left: 20,
                          right: 20,
                        ),
                        child: Text(
                          songData['author'] as String,
                          style: TextStyle(
                            color: Colors.grey.shade400,
                            fontSize: 13,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    const SizedBox(height: 8),
                    const Divider(color: Colors.white12, height: 1),
                    Flexible(
                      child: FutureBuilder<StreamManifest>(
                        future: manifestFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState !=
                              ConnectionState.done) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 36.0),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(
                                    color: AppColors.primary,
                                  ),
                                  SizedBox(height: 14),
                                  Text(
                                    'Obteniendo calidades de audio y video...',
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }

                          if (snapshot.hasError || !snapshot.hasData) {
                            final blocked =
                                snapshot.error is YoutubeBlockedException;
                            return Padding(
                              padding: const EdgeInsets.all(24.0),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.error_outline,
                                    color: Colors.redAccent,
                                    size: 36,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    blocked
                                        ? 'YouTube limitó la conexión para cargar las calidades. Puedes intentar una descarga directa desde Internet Archive:'
                                        : 'No se pudieron cargar las calidades disponibles.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.grey.shade400,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 10,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: AppColors.primary,
                                          side: const BorderSide(
                                            color: AppColors.primary,
                                          ),
                                        ),
                                        onPressed: () {
                                          setSheetState(() {
                                            manifestFuture = _ytStreams
                                                .getManifest(
                                                  songData['id'] as String,
                                                  title:
                                                      songData['title']
                                                          as String?,
                                                  artist:
                                                      songData['author']
                                                          as String?,
                                                  forceRefresh: true,
                                                );
                                          });
                                        },
                                        icon: const Icon(
                                          Icons.refresh,
                                          size: 18,
                                        ),
                                        label: const Text('Reintentar'),
                                      ),
                                      if (blocked)
                                        FilledButton.icon(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: AppColors.primary,
                                            foregroundColor: Colors.black,
                                          ),
                                          onPressed: () {
                                            Navigator.pop(sheetContext);
                                            context
                                                .read<DownloadManager>()
                                                .addDownload(
                                                  songData['id'] as String,
                                                  songData['title'] as String,
                                                  artworkUrl:
                                                      songData['thumbnail']
                                                          as String?,
                                                  artistName:
                                                      songData['author']
                                                          as String?,
                                                  albumName:
                                                      songData['album']
                                                          as String?,
                                                  qualityLabel:
                                                      'Internet Archive',
                                                );
                                            AppToast.show(
                                              context,
                                              'Buscando en Internet Archive: ${songData['title']}',
                                              type: AppToastType.success,
                                              duration: const Duration(
                                                seconds: 3,
                                              ),
                                            );
                                          },
                                          icon: const Icon(
                                            Icons.bolt,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'Descargar audio directo',
                                          ),
                                        ),
                                      if (blocked)
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: AppColors.primary,
                                            side: const BorderSide(
                                              color: AppColors.primary,
                                            ),
                                          ),
                                          onPressed: () {
                                            Navigator.pop(sheetContext);
                                            context
                                                .read<DownloadManager>()
                                                .addVideoDownload(
                                                  songData['id'] as String,
                                                  songData['title'] as String,
                                                  artworkUrl:
                                                      songData['thumbnail']
                                                          as String?,
                                                  artistName:
                                                      songData['author']
                                                          as String?,
                                                  qualityLabel:
                                                      'Internet Archive',
                                                );
                                            AppToast.show(
                                              context,
                                              'Buscando video en Internet Archive: ${songData['title']}',
                                              type: AppToastType.success,
                                            );
                                          },
                                          icon: const Icon(
                                            Icons.video_file_outlined,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'Descargar video directo',
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }

                          final manifest = snapshot.data!;
                          final audioOptions = _ytStreams
                              .getAudioQualityOptions(manifest);
                          final videoOptions = _ytStreams
                              .getVideoQualityOptions(manifest);

                          return SingleChildScrollView(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Sección Audio
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    14,
                                    20,
                                    4,
                                  ),
                                  child: Text(
                                    'CALIDAD DE AUDIO',
                                    style: TextStyle(
                                      color: Colors.grey.shade500,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                                if (audioOptions.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 20,
                                      vertical: 12,
                                    ),
                                    child: Text(
                                      'No hay pistas de audio disponibles',
                                      style: TextStyle(
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  )
                                else
                                  ...audioOptions.map(
                                    (opt) => ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                      leading: const FaIcon(
                                        FontAwesomeIcons.music,
                                        color: AppColors.primary,
                                        size: 18,
                                      ),
                                      title: Text(
                                        opt.label,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      subtitle: Text(
                                        opt.detail,
                                        style: TextStyle(
                                          color: Colors.grey.shade500,
                                          fontSize: 12,
                                        ),
                                      ),
                                      trailing: const Icon(
                                        Icons.download_rounded,
                                        color: AppColors.primary,
                                        size: 20,
                                      ),
                                      onTap: () {
                                        Navigator.pop(sheetContext);
                                        _startAudioDownload(songData, opt);
                                      },
                                    ),
                                  ),

                                const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 20.0,
                                    vertical: 4.0,
                                  ),
                                  child: Divider(
                                    color: Colors.white12,
                                    height: 12,
                                  ),
                                ),

                                // Sección Video
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    8,
                                    20,
                                    4,
                                  ),
                                  child: Text(
                                    'CALIDAD DE VIDEO (MP4 CON AUDIO)',
                                    style: TextStyle(
                                      color: Colors.grey.shade500,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                                if (videoOptions.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 20,
                                      vertical: 12,
                                    ),
                                    child: Text(
                                      'No hay calidades de video disponibles',
                                      style: TextStyle(
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  )
                                else
                                  ...videoOptions.map((opt) {
                                    final isHd = opt.height >= 720;
                                    return ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                      leading: const FaIcon(
                                        FontAwesomeIcons.video,
                                        color: Colors.white70,
                                        size: 18,
                                      ),
                                      title: Row(
                                        children: [
                                          Text(
                                            opt.qualityLabel,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          if (isHd) ...[
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppColors.primary
                                                    .withValues(alpha: 0.18),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                border: Border.all(
                                                  color: AppColors.primary,
                                                  width: 0.7,
                                                ),
                                              ),
                                              child: Text(
                                                opt.height >= 2160
                                                    ? '4K'
                                                    : opt.height >= 1440
                                                    ? '2K'
                                                    : 'HD',
                                                style: const TextStyle(
                                                  color: AppColors.primary,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      subtitle: Text(
                                        'MP4 • ${opt.totalSizeMb.toStringAsFixed(1)} MB',
                                        style: TextStyle(
                                          color: Colors.grey.shade500,
                                          fontSize: 12,
                                        ),
                                      ),
                                      trailing: const Icon(
                                        Icons.download_rounded,
                                        color: Colors.white70,
                                        size: 20,
                                      ),
                                      onTap: () {
                                        Navigator.pop(sheetContext);
                                        _startVideoDownload(songData, opt);
                                      },
                                    );
                                  }),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Cierra el álbum abierto. Llamar siempre dentro de setState.
  void _resetOpenedAlbum() {
    _openedAlbum = null;
    _albumTracks = [];
    _isLoadingAlbum = false;
  }

  Future<void> _openAlbum(AlbumItem album) async {
    context.read<DownloadManager>().refreshDownloadedIndex();
    setState(() {
      _openedAlbum = album;
      _albumTracks = [];
      _isLoadingAlbum = true;
    });

    List<Map<String, dynamic>> tracks = [];
    try {
      tracks = await _loadAlbumTracks(album);
    } catch (e) {
      debugPrint('Error abriendo álbum ${album.title}: $e');
    }

    // Si mientras cargaba se cerró o se abrió otro álbum, descartar.
    if (!mounted || !identical(_openedAlbum, album)) return;
    setState(() {
      _albumTracks = tracks;
      _isLoadingAlbum = false;
    });
  }

  /// Pistas del álbum con la misma forma que los resultados de canciones, para
  /// reutilizar la vista previa, las calidades y el progreso de descarga.
  Future<List<Map<String, dynamic>>> _loadAlbumTracks(AlbumItem album) async {
    final tracks = await _musicBrainz.getAlbumTracks(album);
    final Map<String, int> titleCount = {};
    return tracks.map((track) {
      // Dos pistas con el mismo título en un álbum acabarían en el mismo archivo.
      final key = '${track.artist}|${track.title}'.toLowerCase();
      final repeated = titleCount[key] = (titleCount[key] ?? 0) + 1;
      return <String, dynamic>{
        'id': track.videoId ?? '',
        'title': repeated > 1 ? '${track.title} ($repeated)' : track.title,
        'searchTitle': track.title,
        'author': track.artist,
        'album': album.title,
        'duration': track.duration,
        'thumbnail': track.artworkUrl ?? album.artworkUrl,
        'type': 'song',
      };
    }).toList();
  }

  /// Las pistas que vienen de MusicBrainz (o no disponibles en el álbum) no
  /// traen videoId: se busca la canción en YouTube Music y se guarda.
  Future<bool> _ensureVideoId(
    Map<String, dynamic> songData, {
    bool showError = true,
  }) async {
    if ((songData['id'] as String).isNotEmpty) return true;

    final title = (songData['searchTitle'] ?? songData['title']) as String;
    final query = '${songData['author'] ?? ''} $title'.trim();
    try {
      await _ensureYtmInitialized();
      final results = (await _ytm.searchSongs(
        query,
      )).where((r) => r.videoId.isNotEmpty).toList();
      final expected = songData['duration'] as Duration?;
      final match =
          (expected == null
              ? null
              : results
                    .where(
                      (r) =>
                          r.duration != null &&
                          (r.duration! - expected.inSeconds).abs() <= 5,
                    )
                    .firstOrNull) ??
          results.firstOrNull;
      if (match != null) {
        songData['id'] = match.videoId;
        return true;
      }
    } catch (e) {
      debugPrint('Error buscando la pista "$query": $e');
    }

    if (showError && mounted) {
      AppToast.show(
        context,
        'No se encontró "$title" en YouTube',
        type: AppToastType.error,
      );
    }
    return false;
  }

  Future<void> _downloadAlbum(AlbumItem album) async {
    final downloadManager = context.read<DownloadManager>();

    // Si algunas fallaron, reintentar solo esas.
    final previous = downloadManager.albumFor(album.id);
    if (previous != null && !previous.isActive && previous.failedCount > 0) {
      downloadManager.retryAlbum(album.id);
      return;
    }

    final job = downloadManager.startAlbum(
      album.id,
      album.title,
      artworkUrl: album.artworkUrl,
    );
    if (job == null) return; // ya se está descargando
    downloadManager.refreshDownloadedIndex();

    int missing = 0;
    try {
      final tracks = identical(_openedAlbum, album) && _albumTracks.isNotEmpty
          ? List.of(_albumTracks)
          : await _loadAlbumTracks(album);
      if (job.isCancelled) return;
      downloadManager.setAlbumTotal(job, tracks.length);

      for (final track in tracks) {
        final found = await _ensureVideoId(track, showError: false);
        if (job.isCancelled) return;
        if (!found) {
          missing++;
          continue;
        }
        downloadManager.addAlbumTrack(
          job,
          track['id'] as String,
          track['title'] as String,
          artworkUrl: track['thumbnail'] as String?,
          artistName: track['author'] as String?,
        );
      }

      if (!mounted) return;
      if (tracks.isEmpty) {
        AppToast.show(
          context,
          'No se pudieron cargar las canciones de este álbum',
          type: AppToastType.error,
        );
      } else if (missing > 0) {
        AppToast.show(
          context,
          '$missing canciones de ${album.title} no se encontraron',
          type: AppToastType.error,
        );
      } else if (job.alreadyDownloaded == tracks.length) {
        AppToast.show(
          context,
          'Ya tienes todas las canciones de ${album.title}',
          type: AppToastType.success,
        );
      }
    } catch (e) {
      debugPrint('Error al procesar el álbum ${album.title}: $e');
      if (mounted) {
        AppToast.show(
          context,
          'Error al procesar el álbum: $e',
          type: AppToastType.error,
        );
      }
    } finally {
      if (!job.isCancelled) {
        downloadManager.finishAlbumPreparation(job, missing: missing);
      }
    }
  }

  String _formatDuration(Duration? duration) {
    if (duration == null || duration.inSeconds <= 0) return '';
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    final twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return '${duration.inHours}:$twoDigitMinutes:$twoDigitSeconds';
    }
    return '${duration.inMinutes}:$twoDigitSeconds';
  }

  Widget _buildCover(
    String? url, {
    required double size,
    required Widget icon,
  }) {
    final placeholder = Container(
      width: size,
      height: size,
      color: Colors.grey.shade800,
      child: Center(child: icon),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: url == null || url.isEmpty
          ? placeholder
          : CachedNetworkImage(
              imageUrl: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              placeholder: (context, url) => placeholder,
              errorWidget: (context, url, error) => placeholder,
            ),
    );
  }

  String _albumSubtitle(AlbumItem album) =>
      '${album.artist ?? "Varios Artistas"} • ${album.releaseDate ?? "Año desconocido"}';

  Widget _buildProgressRing(double progress) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: progress > 0 ? progress : null,
              color: AppColors.primary,
              backgroundColor: Colors.grey.shade800,
            ),
            Text(
              progress > 0 ? '${(progress * 100).toInt()}%' : '...',
              style: const TextStyle(color: Colors.white, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  /// Avance total del álbum en la lista de resultados.
  Widget _buildAlbumStatus(BuildContext context, AlbumItem album) {
    final job = context.watch<DownloadManager>().albumFor(album.id);
    if (job != null && job.isActive) {
      return InkWell(
        customBorder: const CircleBorder(),
        onTap: () => DownloadsSheet.show(context),
        child: _buildProgressRing(job.progress),
      );
    }
    final failed = job != null && job.failedCount > 0;
    final completed = job != null && job.isCompleted;
    return IconButton(
      tooltip: failed
          ? 'Reintentar las que fallaron'
          : completed
          ? 'Álbum descargado'
          : 'Descargar álbum',
      icon: FaIcon(
        failed
            ? FontAwesomeIcons.triangleExclamation
            : completed
            ? FontAwesomeIcons.check
            : FontAwesomeIcons.download,
        color: failed
            ? Colors.redAccent
            : completed
            ? AppColors.primary
            : Colors.white,
        size: 20,
      ),
      onPressed: () => _downloadAlbum(album),
    );
  }

  /// Botón "Descargar álbum" o, mientras se descarga, su avance total.
  Widget _buildAlbumDownloadBar(AlbumItem album) {
    final downloadManager = context.watch<DownloadManager>();
    final job = downloadManager.albumFor(album.id);

    if (job != null && job.isActive) {
      return Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: job.total == 0 ? null : job.progress,
                    color: AppColors.primary,
                    backgroundColor: Colors.grey.shade800,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${albumDownloadStatus(job)} • ${(job.progress * 100).toInt()}%',
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Cancelar álbum',
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => downloadManager.cancelAlbum(album.id),
            ),
          ],
        ),
      );
    }

    final failed = job?.failedCount ?? 0;
    final allDownloaded = _albumTracks.every(
      (t) => downloadManager.isAudioDownloaded(
        t['id'] as String,
        title: t['title'] as String?,
        artist: t['author'] as String?,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: allDownloaded ? null : () => _downloadAlbum(album),
          icon: Icon(
            allDownloaded
                ? Icons.check
                : failed > 0
                ? Icons.refresh
                : Icons.download_rounded,
            size: 20,
          ),
          label: Text(
            allDownloaded
                ? 'Álbum descargado'
                : failed > 0
                ? 'Reintentar $failed con error'
                : 'Descargar álbum (${_albumTracks.length})',
          ),
        ),
      ),
    );
  }

  Widget _buildOpenedAlbum(AlbumItem album) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Volver a los álbumes',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => setState(_resetOpenedAlbum),
              ),
              _buildCover(
                album.artworkUrl,
                size: 72,
                icon: const FaIcon(
                  FontAwesomeIcons.compactDisc,
                  color: Colors.grey,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      album.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _albumSubtitle(album),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.grey.shade500,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_albumTracks.isNotEmpty) _buildAlbumDownloadBar(album),
        Expanded(
          child: _isLoadingAlbum
              ? const Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                )
              : _albumTracks.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'No se pudieron cargar las canciones',
                        style: TextStyle(color: Colors.grey.shade500),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          side: const BorderSide(color: AppColors.primary),
                        ),
                        onPressed: () => _openAlbum(album),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Reintentar'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _albumTracks.length,
                  itemBuilder: (context, index) =>
                      _buildSongTile(context, _albumTracks[index]),
                ),
        ),
      ],
    );
  }

  /// Fila de canción: vista previa, progreso, reintento y descarga. La usan
  /// los resultados de búsqueda y las pistas de un álbum.
  Widget _buildSongTile(BuildContext context, Map<String, dynamic> songData) {
    final downloadManager = context.watch<DownloadManager>();

    final activeTask = downloadManager.taskFor(songData['id'] as String);
    final isDownloading = activeTask != null && activeTask.isActive;
    final isDownloaded =
        activeTask?.isCompleted == true ||
        downloadManager.isAudioDownloaded(
          songData['id'] as String,
          title: songData['title'] as String?,
          artist: songData['author'] as String?,
        );

    final isVideo = songData['type'] == 'video';
    final isPreviewing = _previewingId == songData['id'];
    final isPreviewLoading = isPreviewing && _previewLoading;
    final formattedDur = _formatDuration(songData['duration'] as Duration?);
    final subtitleText = formattedDur.isNotEmpty
        ? '${songData['author']} • $formattedDur'
        : '${songData['author']}';

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16.0,
        vertical: 8.0,
      ),
      leading: GestureDetector(
        onTap: () => _togglePreview(songData),
        child: Stack(
          alignment: Alignment.center,
          children: [
            _buildCover(
              songData['thumbnail'] as String?,
              size: 60,
              icon: const FaIcon(
                FontAwesomeIcons.music,
                color: Colors.grey,
                size: 24,
              ),
            ),
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: Colors.black.withValues(
                  alpha: isPreviewing ? 0.45 : 0.25,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Center(
                child: isPreviewLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : FaIcon(
                        isPreviewing
                            ? FontAwesomeIcons.pause
                            : FontAwesomeIcons.play,
                        color: Colors.white,
                        size: 18,
                      ),
              ),
            ),
            if (isVideo)
              const Positioned(
                left: 2,
                top: 2,
                child: FaIcon(
                  FontAwesomeIcons.video,
                  color: Colors.white70,
                  size: 11,
                ),
              ),
          ],
        ),
      ),
      title: Text(
        songData['title'] as String,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4.0),
        child: Text(
          subtitleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
        ),
      ),
      trailing: isDownloading
          ? InkWell(
              customBorder: const CircleBorder(),
              onTap: () => DownloadsSheet.show(context),
              child: _buildProgressRing(activeTask.progress),
            )
          : activeTask?.hasError == true
          ? IconButton(
              icon: const FaIcon(
                FontAwesomeIcons.triangleExclamation,
                color: Colors.redAccent,
                size: 20,
              ),
              tooltip: 'Error al descargar, toca para reintentar',
              onPressed: () => downloadManager.retry(activeTask!),
            )
          : IconButton(
              // Ya descargada se puede volver a bajar en otra calidad.
              tooltip: isDownloaded ? 'Ya descargada' : 'Descargar',
              icon: FaIcon(
                isDownloaded
                    ? FontAwesomeIcons.check
                    : FontAwesomeIcons.download,
                color: isDownloaded ? AppColors.primary : Colors.white,
                size: 20,
              ),
              onPressed: () => _showDownloadOptions(songData),
            ),
    );
  }

  @override
  void dispose() {
    AudioManager().removeListener(_onAudioManagerChanged);
    _playerStateSub?.cancel();
    if (_previewingId != null) {
      AudioManager().stopExternalPreview();
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final audioManager = context.watch<AudioManager>();

    // "Atrás" cierra el álbum abierto en vez de salir de la app. Solo si
    // Explorar es la pestaña visible: HomeScreen las mantiene todas vivas.
    return PopScope(
      canPop: _openedAlbum == null || !Visibility.of(context),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _openedAlbum != null) setState(_resetOpenedAlbum);
      },
      child: _buildScaffold(audioManager),
    );
  }

  Widget _buildScaffold(AudioManager audioManager) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121212),
        title: const Text(
          'Explorar',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        elevation: 0,
      ),
      body: Column(
        children: [
          // Toggle Search Mode
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: !_searchAlbumsMode
                          ? AppColors.primary
                          : Colors.grey.shade900,
                      foregroundColor: !_searchAlbumsMode
                          ? Colors.black
                          : Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () {
                      if (_searchAlbumsMode) {
                        setState(() {
                          _searchAlbumsMode = false;
                          _searchResults.clear();
                          _albumResults = [];
                          _resetOpenedAlbum();
                        });
                        if (_searchController.text.isNotEmpty) {
                          _search(_searchController.text);
                        }
                      }
                    },
                    child: const Text('Canciones'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _searchAlbumsMode
                          ? AppColors.primary
                          : Colors.grey.shade900,
                      foregroundColor: _searchAlbumsMode
                          ? Colors.black
                          : Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () {
                      if (!_searchAlbumsMode) {
                        setState(() {
                          _searchAlbumsMode = true;
                          _searchResults.clear();
                          _albumResults = [];
                          _resetOpenedAlbum();
                        });
                        if (_searchController.text.isNotEmpty) {
                          _search(_searchController.text);
                        }
                      }
                    },
                    child: const Text('Álbumes'),
                  ),
                ),
              ],
            ),
          ),

          // Search Bar
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: _searchAlbumsMode
                    ? 'Buscar álbumes...'
                    : 'Buscar canciones...',
                hintStyle: TextStyle(color: Colors.grey.shade500),
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(14.0),
                  child: FaIcon(
                    FontAwesomeIcons.magnifyingGlass,
                    color: Colors.grey.shade500,
                    size: 18,
                  ),
                ),
                filled: true,
                fillColor: Colors.grey.shade900,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear, color: Colors.grey),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchResults.clear();
                      _albumResults = [];
                      _resetOpenedAlbum();
                    });
                  },
                ),
              ),
              onSubmitted: _search,
            ),
          ),

          // Results
          Expanded(
            child: _isSearching
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  )
                : _openedAlbum != null
                ? _buildOpenedAlbum(_openedAlbum!)
                : (_searchAlbumsMode
                      ? _albumResults.isEmpty
                      : _searchResults.isEmpty)
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FaIcon(
                          _searchAlbumsMode
                              ? FontAwesomeIcons.compactDisc
                              : FontAwesomeIcons.music,
                          size: 64,
                          color: Colors.grey.shade800,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _searchAlbumsMode
                              ? 'Busca álbumes completos'
                              : 'Busca música para descargar',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  )
                : _searchAlbumsMode
                ? ListView.builder(
                    itemCount: _albumResults.length,
                    itemBuilder: (context, index) {
                      final album = _albumResults[index];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 8.0,
                        ),
                        onTap: () => _openAlbum(album),
                        leading: _buildCover(
                          album.artworkUrl,
                          size: 60,
                          icon: const FaIcon(
                            FontAwesomeIcons.compactDisc,
                            color: Colors.grey,
                            size: 24,
                          ),
                        ),
                        title: Text(
                          album.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4.0),
                          child: Text(
                            _albumSubtitle(album),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.grey.shade500,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        trailing: _buildAlbumStatus(context, album),
                      );
                    },
                  )
                : ListView.builder(
                    itemCount: _searchResults.length,
                    itemBuilder: (context, index) {
                      return _buildSongTile(context, _searchResults[index]);
                    },
                  ),
          ),

          if (audioManager.currentSong != null) const MiniPlayer(),
        ],
      ),
    );
  }
}
