/* lib/services/download_manager.dart */
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_manager.dart';
import 'download_service.dart';
import 'playlist_manager.dart';
import 'youtube_stream_service.dart';
import '../utils/music_match.dart';

class DownloadTask {
  final String id; // videoId
  final String title;
  final String? artworkUrl;
  final String? artistName;
  final String? albumName;
  final String? albumId; // álbum al que pertenece, si se bajó completo
  final bool isVideo;
  final int? itag; // itag de audio (si !isVideo) o de video (si isVideo)
  final int? audioItag; // pista de audio acompañante para videoOnly
  final bool isMuxed; // true si la pista de video ya trae audio incluido
  final int? targetBitrate; // bitrate objetivo en bps para audio M4A
  final String? qualityLabel; // ej. "1080p", "Alta (~160 kbps)"
  String? playlistName; // playlist local creada al importar, si corresponde
  int? playlistPosition;
  String? outputPath;
  double progress;
  bool isDownloading;
  bool isCompleted;
  bool hasError;
  bool isCancelled = false;
  String? errorMessage;
  CancelToken cancelToken = CancelToken();

  DownloadTask({
    required this.id,
    required this.title,
    this.artworkUrl,
    this.artistName,
    this.albumName,
    this.albumId,
    this.isVideo = false,
    this.itag,
    this.audioItag,
    this.isMuxed = false,
    this.targetBitrate,
    this.qualityLabel,
    this.playlistName,
    this.playlistPosition,
    this.progress = 0.0,
    this.isDownloading = false,
    this.isCompleted = false,
    this.hasError = false,
    this.errorMessage,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artworkUrl': artworkUrl,
    'artistName': artistName,
    'albumName': albumName,
    'albumId': albumId,
    'isVideo': isVideo,
    'itag': itag,
    'audioItag': audioItag,
    'isMuxed': isMuxed,
    'targetBitrate': targetBitrate,
    'qualityLabel': qualityLabel,
    'playlistName': playlistName,
    'playlistPosition': playlistPosition,
    'outputPath': outputPath,
    'progress': progress,
    'isCompleted': isCompleted,
    'hasError': hasError,
    'errorMessage': errorMessage,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    return DownloadTask(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      artworkUrl: json['artworkUrl']?.toString(),
      artistName: json['artistName']?.toString(),
      albumName: json['albumName']?.toString(),
      albumId: json['albumId']?.toString(),
      isVideo: json['isVideo'] == true,
      itag: (json['itag'] as num?)?.toInt(),
      audioItag: (json['audioItag'] as num?)?.toInt(),
      isMuxed: json['isMuxed'] == true,
      targetBitrate: (json['targetBitrate'] as num?)?.toInt(),
      qualityLabel: json['qualityLabel']?.toString(),
      playlistName: json['playlistName']?.toString(),
      playlistPosition: (json['playlistPosition'] as num?)?.toInt(),
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      isCompleted: json['isCompleted'] == true,
      hasError: json['hasError'] == true,
      errorMessage: json['errorMessage']?.toString(),
    )..outputPath = json['outputPath']?.toString();
  }

  bool get isPending =>
      !isDownloading && !isCompleted && !hasError && !isCancelled;
  bool get isActive => isDownloading || isPending;
}

/// Descarga de un álbum completo: agrupa sus canciones para mostrar un solo
/// avance total. Conserva las tareas aunque ya hayan salido de la cola.
class AlbumDownload {
  final String id;
  final String title;
  final String? artworkUrl;
  final List<DownloadTask> tasks = [];
  final String? localPlaylistName;
  final bool isPlaylist;
  final Map<int, String> playlistPaths = {};

  /// Canciones del álbum que se pueden descargar (incluye las que ya estaban).
  int total = 0;

  /// Canciones que ya estaban en el teléfono y no hizo falta bajar.
  int alreadyDownloaded = 0;
  bool isPreparing = true;
  bool isCancelled = false;
  bool isDismissed = false;

  AlbumDownload({
    required this.id,
    required this.title,
    this.artworkUrl,
    this.localPlaylistName,
    this.isPlaylist = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artworkUrl': artworkUrl,
    'localPlaylistName': localPlaylistName,
    'isPlaylist': isPlaylist,
    'total': total,
    'alreadyDownloaded': alreadyDownloaded,
    'isPreparing': isPreparing,
    'playlistPaths': playlistPaths.map((key, value) => MapEntry('$key', value)),
    'tasks': tasks.map((task) => task.toJson()).toList(),
  };

  factory AlbumDownload.fromJson(Map<String, dynamic> json) {
    final album =
        AlbumDownload(
            id: json['id']?.toString() ?? '',
            title: json['title']?.toString() ?? '',
            artworkUrl: json['artworkUrl']?.toString(),
            localPlaylistName: json['localPlaylistName']?.toString(),
            isPlaylist: json['isPlaylist'] == true,
          )
          ..total = (json['total'] as num?)?.toInt() ?? 0
          ..alreadyDownloaded =
              (json['alreadyDownloaded'] as num?)?.toInt() ?? 0
          ..isPreparing = json['isPreparing'] == true;
    final tasks = json['tasks'];
    if (tasks is List) {
      album.tasks.addAll(
        tasks.whereType<Map>().map(
          (task) => DownloadTask.fromJson(Map<String, dynamic>.from(task)),
        ),
      );
    }
    final paths = json['playlistPaths'];
    if (paths is Map) {
      for (final entry in paths.entries) {
        final position = int.tryParse(entry.key.toString());
        if (position != null) {
          album.playlistPaths[position] = entry.value.toString();
        }
      }
    }
    return album;
  }

  List<String> get orderedPlaylistPaths {
    final entries = playlistPaths.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((entry) => entry.value).fold<List<String>>([], (
      paths,
      path,
    ) {
      if (!paths.contains(path)) paths.add(path);
      return paths;
    });
  }

  int get completedCount =>
      alreadyDownloaded + tasks.where((t) => t.isCompleted).length;
  bool get isWaitingForConnection => tasks.any(
    (task) =>
        task.isPending && task.errorMessage?.startsWith('Sin internet') == true,
  );
  int get failedCount => tasks.where((t) => t.hasError).length;
  bool get isActive => isPreparing || tasks.any((t) => t.isActive);
  bool get isCompleted => !isActive && total > 0 && completedCount >= total;
  String? get errorMessage =>
      tasks.where((t) => t.hasError).firstOrNull?.errorMessage;

  double get progress {
    if (total <= 0) return 0;
    final done = tasks.fold<double>(
      alreadyDownloaded.toDouble(),
      (sum, t) => sum + (t.isCompleted ? 1 : (t.hasError ? 0 : t.progress)),
    );
    return (done / total).clamp(0.0, 1.0);
  }
}

class DownloadManager extends ChangeNotifier {
  final bool _autoProcess;
  final DownloadService _downloadService = DownloadService();
  final List<DownloadTask> _queue = [];
  final Map<String, AlbumDownload> _albums = {};
  bool _isProcessing = false;
  bool _restored = false;
  bool _isPersisting = false;
  bool _persistAgain = false;
  bool _checkingConnection = false;
  Timer? _reconnectTimer;
  DateTime? _lastSuccessfulConnectionCheck;

  DownloadManager({this._autoProcess = true});

  // Índice de lo ya descargado, para no volver a bajarlo.
  final Set<String> _downloadedIds = {};
  final Set<String> _downloadedNames = {};
  final Map<String, String> _downloadedIdPaths = {};
  final Map<String, String> _downloadedNamePaths = {};

  List<DownloadTask> get queue => List.unmodifiable(_queue);

  /// Descargas sueltas (las de álbum se muestran agrupadas en [albums]).
  List<DownloadTask> get singles => _queue.where((task) {
    if (task.albumId != null) return false;
    return !_albums.values.any((album) => album.tasks.contains(task));
  }).toList();

  List<AlbumDownload> get albums =>
      _albums.values.where((a) => !a.isDismissed).toList();

  AlbumDownload? albumFor(String albumId) => _albums[albumId];

  int get activeDownloadsCount => _queue.where((t) => t.isActive).length;
  bool get hasActiveDownloads => activeDownloadsCount > 0;
  bool get hasVisibleDownloads => _queue.isNotEmpty || albums.isNotEmpty;

  /// Tarea más relevante de una canción: la activa o, si no hay, la última.
  DownloadTask? taskFor(String videoId) {
    if (videoId.isEmpty) return null;
    final matches = _queue.where((t) => t.id == videoId);
    return matches.where((t) => t.isActive).firstOrNull ?? matches.lastOrNull;
  }

  static String _nameKey(String? artist, String? title) =>
      normalizeMusicText('${artist ?? ''}|${title ?? ''}');

  bool get hasWaitingForConnection => _queue.any(
    (task) =>
        task.isPending && task.errorMessage?.startsWith('Sin internet') == true,
  );

  Future<File> _stateFile() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/pending_downloads.json',
  );

  void _saveState() => unawaited(_persistDownloads());

  Future<void> flushDownloads() async {
    while (_isPersisting) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> _persistDownloads() async {
    if (_isPersisting) {
      _persistAgain = true;
      return;
    }
    _isPersisting = true;
    try {
      do {
        _persistAgain = false;
        final pendingAlbums = _albums.values
            .where((album) => !album.isDismissed && !album.isCompleted)
            .map((album) => album.toJson())
            .toList();
        final pendingSingles = singles
            .where((task) => !task.isCompleted && !task.isCancelled)
            .map((task) => task.toJson())
            .toList();
        final contents = jsonEncode({
          'version': 1,
          'albums': pendingAlbums,
          'singles': pendingSingles,
        });
        final file = await _stateFile();
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(contents, flush: true);
        try {
          await temporary.rename(file.path);
        } catch (_) {
          // Windows no siempre reemplaza el destino al renombrar.
          await file.writeAsString(contents, flush: true);
        }
      } while (_persistAgain);
    } catch (error) {
      debugPrint('No se pudo guardar la cola de descargas: $error');
    } finally {
      _isPersisting = false;
    }
  }

  /// Recupera la cola tras cerrar la app. Las descargas incompletas vuelven a
  /// estar pendientes; las completadas conservan su ruta dentro de la playlist.
  Future<void> restoreDownloads() async {
    if (_restored) return;
    _restored = true;
    try {
      final file = await _stateFile();
      if (file.existsSync()) {
        final data = jsonDecode(await file.readAsString());
        if (data is Map) {
          final groups = data['albums'];
          if (groups is List) {
            for (final raw in groups.whereType<Map>()) {
              final album = AlbumDownload.fromJson(
                Map<String, dynamic>.from(raw),
              );
              if (album.id.isEmpty || _albums.containsKey(album.id)) continue;
              if (album.isPreparing) {
                // La preparación no sobrevive al proceso; se reanudan las pistas
                // que sí alcanzaron a guardarse, sin dejar el grupo bloqueado.
                album.isPreparing = false;
                album.total = album.alreadyDownloaded + album.tasks.length;
              }
              _albums[album.id] = album;
              for (final task in album.tasks) {
                if (!task.isCompleted && !_queue.contains(task)) {
                  _queue.add(task);
                }
              }
              if (album.isPlaylist) {
                final name = album.localPlaylistName;
                if (name != null) PlaylistManager().createPlaylist(name);
                _syncPlaylist(album);
              }
              _dismissAlbumIfDone(album);
            }
          }
          final singleTasks = data['singles'];
          if (singleTasks is List) {
            for (final raw in singleTasks.whereType<Map>()) {
              final task = DownloadTask.fromJson(
                Map<String, dynamic>.from(raw),
              );
              if (task.id.isEmpty || task.isCompleted) continue;
              final duplicate = _queue.any(
                (queued) =>
                    queued.id == task.id &&
                    queued.isVideo == task.isVideo &&
                    queued.itag == task.itag,
              );
              if (!duplicate) _queue.add(task);
            }
          }
        }
      }
    } catch (error) {
      debugPrint('No se pudo restaurar la cola de descargas: $error');
    }
    notifyListeners();
    if (_queue.any((task) => task.isPending)) unawaited(_processQueue());
  }

  Future<bool> _hasInternetConnection({bool force = false}) async {
    final lastSuccess = _lastSuccessfulConnectionCheck;
    if (!force &&
        lastSuccess != null &&
        DateTime.now().difference(lastSuccess) < const Duration(seconds: 30)) {
      return true;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>();
      final connected = response.statusCode < 400;
      if (connected) _lastSuccessfulConnectionCheck = DateTime.now();
      return connected;
    } catch (_) {
      if (force) _lastSuccessfulConnectionCheck = null;
      return false;
    } finally {
      client.close(force: true);
    }
  }

  void _scheduleReconnect() {
    if (_reconnectTimer?.isActive == true) return;
    _reconnectTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(resumePendingDownloads());
    });
  }

  /// Comprueba la conexión sin borrar el estado de la cola.
  Future<void> resumePendingDownloads() async {
    if (_checkingConnection) return;
    _checkingConnection = true;
    final connected = await _hasInternetConnection(force: true);
    _checkingConnection = false;
    if (!connected) {
      _scheduleReconnect();
      return;
    }
    _reconnectTimer?.cancel();
    for (final task in _queue.where((task) => task.isPending)) {
      if (task.errorMessage?.startsWith('Sin internet') == true) {
        task.errorMessage = null;
      }
    }
    notifyListeners();
    unawaited(_processQueue());
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    super.dispose();
  }

  /// Relee qué canciones descargadas siguen en el teléfono. Se llama al buscar
  /// o abrir un álbum, no en cada redibujado, porque consulta el disco.
  void refreshDownloadedIndex() {
    _downloadedIds.clear();
    _downloadedNames.clear();
    _downloadedIdPaths.clear();
    _downloadedNamePaths.clear();
    final audioManager = AudioManager();
    for (final entry in audioManager.simulatedMetadata.entries) {
      final path = entry.key;
      if (!path.contains('/AppRec/')) continue;
      if (audioManager.deletedSongs.contains(path)) continue;
      if (!File(path).existsSync()) continue;
      final artist = entry.value['artist']?.toString();
      final title = entry.value['title']?.toString();
      final name = _nameKey(artist, title);
      _downloadedNames.add(name);
      _downloadedNamePaths.putIfAbsent(name, () => path);
      final videoId = entry.value['videoId']?.toString();
      if (videoId != null && videoId.isNotEmpty) {
        _downloadedIds.add(videoId);
        _downloadedIdPaths.putIfAbsent(videoId, () => path);
      }
    }
  }

  bool isAudioDownloaded(String videoId, {String? title, String? artist}) =>
      (videoId.isNotEmpty && _downloadedIds.contains(videoId)) ||
      _downloadedNames.contains(_nameKey(artist, title));

  String? downloadedAudioPath(String videoId, {String? title, String? artist}) {
    if (videoId.isNotEmpty && _downloadedIdPaths.containsKey(videoId)) {
      return _downloadedIdPaths[videoId];
    }
    return _downloadedNamePaths[_nameKey(artist, title)];
  }

  void addDownload(
    String videoId,
    String title, {
    String? artworkUrl,
    String? artistName,
    String? albumName,
    int? itag,
    int? targetBitrate,
    String? qualityLabel,
  }) {
    // Misma canción ya en cola o bajando: no duplicarla, sea cual sea la calidad.
    if (_queue.any((t) => t.id == videoId && !t.isVideo && t.isActive)) return;
    // Un intento fallido se reemplaza por este, no se acumula.
    _queue.removeWhere(
      (t) => t.id == videoId && !t.isVideo && t.hasError && t.albumId == null,
    );

    _queue.add(
      DownloadTask(
        id: videoId,
        title: title,
        artworkUrl: artworkUrl,
        artistName: artistName,
        albumName: albumName,
        itag: itag,
        targetBitrate: targetBitrate,
        qualityLabel: qualityLabel,
      ),
    );
    notifyListeners();
    _saveState();

    _processQueue();
  }

  void addVideoDownload(
    String videoId,
    String title, {
    String? artworkUrl,
    String? artistName,
    int? itag,
    int? audioItag,
    bool isMuxed = false,
    String? qualityLabel,
  }) {
    // Evitar duplicados en cola: misma calidad (itag) del mismo video.
    if (_queue.any(
      (t) => t.id == videoId && t.isVideo && t.itag == itag && t.isActive,
    )) {
      return;
    }
    _queue.removeWhere(
      (t) => t.id == videoId && t.isVideo && t.itag == itag && t.hasError,
    );

    _queue.add(
      DownloadTask(
        id: videoId,
        title: title,
        artworkUrl: artworkUrl,
        artistName: artistName,
        isVideo: true,
        itag: itag,
        audioItag: audioItag,
        isMuxed: isMuxed,
        qualityLabel: qualityLabel,
      ),
    );
    notifyListeners();
    _saveState();

    _processQueue();
  }

  // ---------------------------------------------------------------- Álbumes

  /// Registra el álbum en cuanto se toca "descargar", para que el avance se
  /// vea desde el primer momento. Devuelve null si ya se está descargando.
  AlbumDownload? startAlbum(String id, String title, {String? artworkUrl}) {
    final previous = _albums[id];
    if (previous != null) {
      if (previous.isActive) return null;
      _queue.removeWhere((t) => previous.tasks.contains(t));
    }
    final album = AlbumDownload(id: id, title: title, artworkUrl: artworkUrl);
    _albums[id] = album;
    notifyListeners();
    _saveState();
    return album;
  }

  AlbumDownload? startPlaylist(
    String id,
    String title, {
    String? artworkUrl,
    required String localPlaylistName,
  }) {
    final previous = _albums[id];
    if (previous != null) {
      if (previous.isActive) return null;
      _queue.removeWhere((t) => previous.tasks.contains(t));
    }
    final album = AlbumDownload(
      id: id,
      title: title,
      artworkUrl: artworkUrl,
      localPlaylistName: localPlaylistName,
      isPlaylist: true,
    );
    _albums[id] = album;
    PlaylistManager().createPlaylist(localPlaylistName);
    notifyListeners();
    _saveState();
    return album;
  }

  void setAlbumTotal(AlbumDownload album, int total) {
    album.total = total;
    notifyListeners();
    _saveState();
  }

  /// Agrega una canción al álbum. Si ya está en el teléfono no la vuelve a
  /// bajar, y si ya estaba en cola por separado reutiliza esa descarga.
  void addAlbumTrack(
    AlbumDownload album,
    String videoId,
    String title, {
    String? artworkUrl,
    String? artistName,
    String? albumName,
    String? playlistName,
    int? position,
    String? existingPath,
  }) {
    if (album.isCancelled) return;

    final queued = _queue
        .where((t) => t.id == videoId && !t.isVideo && t.isActive)
        .firstOrNull;
    if (queued != null) {
      if (playlistName != null) queued.playlistName ??= playlistName;
      if (position != null) queued.playlistPosition ??= position;
      if (album.tasks.contains(queued)) {
        album.total--; // la misma pista repetida dentro del álbum
      } else {
        album.tasks.add(queued);
      }
    } else if (existingPath != null ||
        isAudioDownloaded(videoId, title: title, artist: artistName)) {
      album.alreadyDownloaded++;
      final path =
          existingPath ??
          downloadedAudioPath(videoId, title: title, artist: artistName);
      if (path != null) {
        if (position != null) {
          album.playlistPaths[position] = path;
          _syncPlaylist(album);
        } else if (playlistName != null) {
          PlaylistManager().addToPlaylist(playlistName, path);
        }
      }
    } else {
      final task = DownloadTask(
        id: videoId,
        title: title,
        artworkUrl: artworkUrl,
        artistName: artistName,
        albumName: albumName ?? (playlistName == null ? album.title : null),
        albumId: album.id,
        playlistName: playlistName,
        playlistPosition: position,
      );
      album.tasks.add(task);
      _queue.add(task);
    }
    notifyListeners();
    _saveState();
    _processQueue();
  }

  void finishAlbumPreparation(AlbumDownload album, {int missing = 0}) {
    album.isPreparing = false;
    album.total -= missing;
    if (album.total <= 0 && identical(_albums[album.id], album)) {
      _albums.remove(album.id);
    }
    _dismissAlbumIfDone(album);
    notifyListeners();
    _saveState();
  }

  void retryAlbum(String albumId) {
    final album = _albums[albumId];
    if (album == null) return;
    for (final task in album.tasks.where((t) => t.hasError)) {
      _reset(task);
    }
    notifyListeners();
    _saveState();
    _processQueue();
  }

  void cancelAlbum(String albumId) {
    final album = _albums.remove(albumId);
    if (album == null) return;
    album.isCancelled = true;
    album.isPreparing = false;
    for (final task in album.tasks.toList()) {
      // Las que el usuario agregó por separado siguen su curso.
      if (task.albumId == albumId && !task.isCompleted) _cancel(task);
    }
    notifyListeners();
    _saveState();
  }

  void _dismissAlbumIfDone(AlbumDownload album) {
    if (!album.isCompleted) return;
    // Sale de "Descargas" a los segundos, pero el buscador sigue mostrándolo
    // como descargado.
    Future.delayed(const Duration(seconds: 3), () {
      album.isDismissed = true;
      notifyListeners();
      _saveState();
    });
  }

  // ---------------------------------------------------- Cancelar y reintentar

  void cancel(DownloadTask task) {
    _cancel(task);
    notifyListeners();
    _saveState();
  }

  void cancelAll() {
    for (final albumId in _albums.keys.toList()) {
      if (_albums[albumId]!.isActive) cancelAlbum(albumId);
    }
    for (final task in _queue.where((t) => t.isActive).toList()) {
      _cancel(task);
    }
    notifyListeners();
    _saveState();
  }

  void retry(DownloadTask task) {
    _reset(task);
    notifyListeners();
    _saveState();
    _processQueue();
  }

  void _cancel(DownloadTask task) {
    task.isCancelled = true;
    if (!task.cancelToken.isCancelled) task.cancelToken.cancel();
    _queue.remove(task);
    for (final album in _albums.values.toList()) {
      if (!album.tasks.remove(task)) continue;
      album.total--;
      if (album.total <= 0 && !album.isPreparing) _albums.remove(album.id);
      _dismissAlbumIfDone(album);
    }
  }

  void _reset(DownloadTask task) {
    task
      ..hasError = false
      ..errorMessage = null
      ..isCancelled = false
      ..progress = 0
      ..cancelToken = CancelToken();
    if (!_queue.contains(task)) _queue.add(task);
  }

  // ------------------------------------------------------------------- Cola

  Future<void> _processQueue() async {
    if (!_autoProcess || _isProcessing) return;
    _isProcessing = true;
    const waitingMessage = 'Sin internet. Se reanudará al volver la conexión.';

    try {
      while (true) {
        final task = _queue.where((t) => t.isPending).firstOrNull;
        if (task == null) break;

        if (!await _hasInternetConnection()) {
          task.errorMessage = waitingMessage;
          _scheduleReconnect();
          notifyListeners();
          _saveState();
          break;
        }

        task.isDownloading = true;
        task.errorMessage = null;
        notifyListeners();
        _saveState();
        var stopForConnection = false;

        try {
          void onProgress(int received, int total) {
            if (total <= 0) return;
            final next = (received / total).clamp(0.0, 1.0);
            // Avisar solo cuando cambia el porcentaje visible: cada aviso
            // redibuja las listas y llegan decenas por segundo.
            final changed =
                (next * 100).toInt() != (task.progress * 100).toInt();
            task.progress = next;
            if (changed) notifyListeners();
          }

          final path = task.isVideo
              ? await _downloadService.downloadVideo(
                  task.id,
                  task.title,
                  onProgress,
                  artistName: task.artistName,
                  itag: task.itag,
                  audioItag: task.audioItag,
                  isMuxed: task.isMuxed,
                  qualityLabel: task.qualityLabel,
                  cancelToken: task.cancelToken,
                )
              : await _downloadService.downloadAudio(
                  task.id,
                  task.title,
                  task.artworkUrl,
                  task.artistName,
                  onProgress,
                  albumName: task.albumName,
                  itag: task.itag,
                  targetBitrate: task.targetBitrate,
                  cancelToken: task.cancelToken,
                );

          if (path != null) {
            _onCompleted(task, path);
          } else if (await _hasInternetConnection(force: true)) {
            task.hasError = true;
            task.errorMessage = 'No se pudo descargar';
          } else {
            task.hasError = false;
            task.errorMessage = waitingMessage;
            stopForConnection = true;
          }
        } on DownloadCancelledException {
          debugPrint('Descarga cancelada: ${task.title}');
        } on YoutubeBlockedException catch (e) {
          task.hasError = true;
          task.errorMessage = e.message;
        } catch (e) {
          debugPrint('Error processing download ${task.title}: $e');
          if (await _hasInternetConnection(force: true)) {
            task.hasError = true;
            task.errorMessage = e.toString();
          } else {
            task.hasError = false;
            task.errorMessage = waitingMessage;
            stopForConnection = true;
          }
        } finally {
          task.isDownloading = false;
          for (final album in _albums.values) {
            if (album.tasks.contains(task)) _dismissAlbumIfDone(album);
          }
          notifyListeners();
          _saveState();
        }
        if (stopForConnection) {
          _scheduleReconnect();
          break;
        }
      }
    } finally {
      _isProcessing = false;
    }
  }

  void _onCompleted(DownloadTask task, String path) {
    task
      ..isCompleted = true
      ..isDownloading = false
      ..hasError = false
      ..errorMessage = null
      ..outputPath = path
      ..progress = 1.0;

    final playlistName = task.playlistName;
    var handledByGroup = false;
    for (final album in _albums.values) {
      if (!album.isPlaylist || !album.tasks.contains(task)) continue;
      final position = task.playlistPosition ?? album.tasks.indexOf(task);
      album.playlistPaths[position] = path;
      _syncPlaylist(album);
      handledByGroup = true;
    }
    if (!handledByGroup && playlistName != null) {
      PlaylistManager().addToPlaylist(playlistName, path);
    }

    if (!task.isVideo) {
      _downloadedIds.add(task.id);
      _downloadedIdPaths[task.id] = path;
      final name = _nameKey(task.artistName, task.title);
      _downloadedNames.add(name);
      _downloadedNamePaths[name] = path;
      AudioManager().loadSongs().catchError(
        (e) => debugPrint('Error reloading songs: $e'),
      );
      Future.delayed(const Duration(seconds: 3), () {
        AudioManager().loadSongs();
      });
    }

    Future.delayed(const Duration(seconds: 3), () {
      _queue.removeWhere((t) => identical(t, task));
      notifyListeners();
      _saveState();
    });
  }

  void _syncPlaylist(AlbumDownload album) {
    final name = album.localPlaylistName;
    if (name == null || name.isEmpty) return;
    PlaylistManager().setPlaylistPaths(name, album.orderedPlaylistPaths);
  }

  /// Quita de la lista lo terminado y lo fallido; lo activo no se toca.
  void clearFinished() {
    _queue.removeWhere((task) => task.isCompleted || task.hasError);
    for (final album in _albums.values.toList()) {
      if (album.isActive) continue;
      if (album.isCompleted) {
        album.isDismissed = true;
      } else {
        _albums.remove(album.id);
      }
    }
    notifyListeners();
    _saveState();
  }
}
