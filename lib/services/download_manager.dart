/* lib/services/download_manager.dart */
import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import 'audio_manager.dart';
import 'download_service.dart';
import 'youtube_stream_service.dart';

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
    this.progress = 0.0,
    this.isDownloading = false,
    this.isCompleted = false,
    this.hasError = false,
  });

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

  /// Canciones del álbum que se pueden descargar (incluye las que ya estaban).
  int total = 0;

  /// Canciones que ya estaban en el teléfono y no hizo falta bajar.
  int alreadyDownloaded = 0;
  bool isPreparing = true;
  bool isCancelled = false;
  bool isDismissed = false;

  AlbumDownload({required this.id, required this.title, this.artworkUrl});

  int get completedCount =>
      alreadyDownloaded + tasks.where((t) => t.isCompleted).length;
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
  final DownloadService _downloadService = DownloadService();
  final List<DownloadTask> _queue = [];
  final Map<String, AlbumDownload> _albums = {};
  bool _isProcessing = false;

  // Índice de lo ya descargado, para no volver a bajarlo.
  final Set<String> _downloadedIds = {};
  final Set<String> _downloadedNames = {};

  List<DownloadTask> get queue => List.unmodifiable(_queue);

  /// Descargas sueltas (las de álbum se muestran agrupadas en [albums]).
  List<DownloadTask> get singles =>
      _queue.where((t) => t.albumId == null).toList();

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
      '${artist ?? ''}|${title ?? ''}'.trim().toLowerCase();

  /// Relee qué canciones descargadas siguen en el teléfono. Se llama al buscar
  /// o abrir un álbum, no en cada redibujado, porque consulta el disco.
  void refreshDownloadedIndex() {
    _downloadedIds.clear();
    _downloadedNames.clear();
    final audioManager = AudioManager();
    for (final entry in audioManager.simulatedMetadata.entries) {
      final path = entry.key;
      if (!path.contains('/AppRec/')) continue;
      if (audioManager.deletedSongs.contains(path)) continue;
      if (!File(path).existsSync()) continue;
      final videoId = entry.value['videoId']?.toString();
      if (videoId != null) {
        _downloadedIds.add(videoId);
      } else {
        // Descargas de versiones anteriores, que no guardaban el videoId.
        _downloadedNames.add(
          _nameKey(
            entry.value['artist']?.toString(),
            entry.value['title']?.toString(),
          ),
        );
      }
    }
  }

  bool isAudioDownloaded(String videoId, {String? title, String? artist}) =>
      (videoId.isNotEmpty && _downloadedIds.contains(videoId)) ||
      _downloadedNames.contains(_nameKey(artist, title));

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
    return album;
  }

  void setAlbumTotal(AlbumDownload album, int total) {
    album.total = total;
    notifyListeners();
  }

  /// Agrega una canción al álbum. Si ya está en el teléfono no la vuelve a
  /// bajar, y si ya estaba en cola por separado reutiliza esa descarga.
  void addAlbumTrack(
    AlbumDownload album,
    String videoId,
    String title, {
    String? artworkUrl,
    String? artistName,
  }) {
    if (album.isCancelled) return;

    final queued = _queue
        .where((t) => t.id == videoId && !t.isVideo && t.isActive)
        .firstOrNull;
    if (queued != null) {
      if (album.tasks.contains(queued)) {
        album.total--; // la misma pista repetida dentro del álbum
      } else {
        album.tasks.add(queued);
      }
    } else if (isAudioDownloaded(videoId, title: title, artist: artistName)) {
      album.alreadyDownloaded++;
    } else {
      final task = DownloadTask(
        id: videoId,
        title: title,
        artworkUrl: artworkUrl,
        artistName: artistName,
        albumName: album.title,
        albumId: album.id,
      );
      album.tasks.add(task);
      _queue.add(task);
    }
    notifyListeners();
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
  }

  void retryAlbum(String albumId) {
    final album = _albums[albumId];
    if (album == null) return;
    for (final task in album.tasks.where((t) => t.hasError)) {
      _reset(task);
    }
    notifyListeners();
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
  }

  void _dismissAlbumIfDone(AlbumDownload album) {
    if (!album.isCompleted) return;
    // Sale de "Descargas" a los segundos, pero el buscador sigue mostrándolo
    // como descargado.
    Future.delayed(const Duration(seconds: 3), () {
      album.isDismissed = true;
      notifyListeners();
    });
  }

  // ---------------------------------------------------- Cancelar y reintentar

  void cancel(DownloadTask task) {
    _cancel(task);
    notifyListeners();
  }

  void cancelAll() {
    for (final albumId in _albums.keys.toList()) {
      if (_albums[albumId]!.isActive) cancelAlbum(albumId);
    }
    for (final task in _queue.where((t) => t.isActive).toList()) {
      _cancel(task);
    }
    notifyListeners();
  }

  void retry(DownloadTask task) {
    _reset(task);
    notifyListeners();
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
    if (_isProcessing) return;
    _isProcessing = true;

    while (true) {
      final task = _queue.where((t) => t.isPending).firstOrNull;
      if (task == null) break;

      task.isDownloading = true;
      notifyListeners();

      try {
        void onProgress(int received, int total) {
          if (total <= 0) return;
          final next = (received / total).clamp(0.0, 1.0);
          // Avisar solo cuando cambia el porcentaje visible: cada aviso
          // redibuja las listas y llegan decenas por segundo.
          final changed = (next * 100).toInt() != (task.progress * 100).toInt();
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
          _onCompleted(task);
        } else {
          task.hasError = true;
          task.errorMessage = 'No se pudo descargar';
        }
      } on DownloadCancelledException {
        debugPrint('Descarga cancelada: ${task.title}');
      } on YoutubeBlockedException catch (e) {
        task.hasError = true;
        task.errorMessage = e.message;
      } catch (e) {
        debugPrint('Error processing download ${task.title}: $e');
        task.hasError = true;
        task.errorMessage = e.toString();
      } finally {
        task.isDownloading = false;
        for (final album in _albums.values) {
          if (album.tasks.contains(task)) _dismissAlbumIfDone(album);
        }
        notifyListeners();
      }
    }

    _isProcessing = false;
  }

  void _onCompleted(DownloadTask task) {
    task
      ..isCompleted = true
      ..isDownloading = false
      ..hasError = false
      ..errorMessage = null
      ..progress = 1.0;

    if (!task.isVideo) {
      _downloadedIds.add(task.id);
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
    });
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
  }
}
