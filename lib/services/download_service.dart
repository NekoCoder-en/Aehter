import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:screen_recorder/services/audio_manager.dart';
import 'package:screen_recorder/services/lyrics_service.dart';
import 'package:screen_recorder/services/youtube_stream_service.dart';
import 'package:screen_recorder/utils/audio_tag_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
}

class DownloadService {
  static final DownloadService _instance = DownloadService._internal();
  factory DownloadService() => _instance;
  DownloadService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 120),
    ),
  );

  final YouTubeStreamService _ytStreams = YouTubeStreamService();

  String _sanitizeFileName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/*?:"<>|]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\.+$'), '');
    return cleaned.isEmpty
        ? 'Aether_${DateTime.now().millisecondsSinceEpoch}'
        : cleaned;
  }

  /// Devuelve una ruta escribible dentro de [dir] con nombre [baseName] y
  /// extensión [ext]. Si existe un archivo previo de otra instalación que
  /// Android Scoped Storage no permite sobrescribir, genera `nombre (1).ext`.
  Future<String> _resolveWritablePath(
    Directory dir,
    String baseName,
    String ext,
  ) async {
    String candidate = '${dir.path}/$baseName.$ext';
    final existing = File(candidate);
    if (await existing.exists()) {
      try {
        await existing.delete();
      } catch (_) {
        // Archivo perteneciente a un UID anterior: buscar sufijo libre.
        int counter = 1;
        while (await File('${dir.path}/$baseName ($counter).$ext').exists()) {
          counter++;
        }
        candidate = '${dir.path}/$baseName ($counter).$ext';
      }
    }
    return candidate;
  }

  void _throwIfCancelled(CancelToken? token) {
    if (token?.isCancelled ?? false) throw const DownloadCancelledException();
  }

  Future<void> _deleteQuietly(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Si el usuario había eliminado esta canción y la vuelve a bajar, dejar de
  /// ocultarla; si no, la descarga termina pero nunca aparece en Inicio.
  Future<void> _forgetDeleted(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final deleted = prefs.getStringList('deleted_songs') ?? [];
    if (!deleted.remove(path)) return;
    await prefs.setStringList('deleted_songs', deleted);
    AudioManager().deletedSongs.remove(path);
  }

  Future<String?> downloadAudio(
    String videoId,
    String title,
    String? artworkUrl,
    String? artistName,
    void Function(int, int) onProgress, {
    String? albumName,
    int? itag,
    int? targetBitrate,
    CancelToken? cancelToken,
  }) async {
    File? tempFile;
    String? createdPath; // archivo final a medias, para borrarlo si algo falla
    try {
      debugPrint('Iniciando descarga de audio: $title (itag=$itag)');
      if (!await _requestPermissions(isVideo: false)) {
        debugPrint('Permisos de audio denegados');
        return null;
      }

      final manifest = await _ytStreams.getManifest(
        videoId,
        title: title,
        artist: artistName,
      );
      _throwIfCancelled(cancelToken);

      StreamInfo? streamInfo;
      if (itag != null) {
        streamInfo = manifest.audioOnly
                .where((s) => s.tag == itag)
                .firstOrNull ??
            manifest.streams.where((s) => s.tag == itag).firstOrNull;
      }
      if (streamInfo == null && targetBitrate != null) {
        final audioOpts = _ytStreams.getAudioQualityOptions(manifest);
        if (audioOpts.isNotEmpty) {
          audioOpts.sort((a, b) => (a.bitrateBps - targetBitrate)
              .abs()
              .compareTo((b.bitrateBps - targetBitrate).abs()));
          streamInfo = audioOpts.first.streamInfo;
        }
      }
      if (streamInfo == null) {
        final mp4Audio = manifest.audioOnly
            .where((s) => s.container == StreamContainer.mp4)
            .toList()
          ..sort((a, b) =>
              b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
        if (mp4Audio.isNotEmpty) {
          streamInfo = mp4Audio.first;
        } else if (manifest.audioOnly.isNotEmpty) {
          final sorted = manifest.audioOnly.toList()
            ..sort((a, b) =>
                b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
          streamInfo = sorted.first;
        } else if (manifest.muxed.isNotEmpty) {
          final sorted = manifest.muxed.toList()
            ..sort((a, b) =>
                b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
          streamInfo = sorted.first;
        }
      }

      if (streamInfo == null) {
        debugPrint('No hay pista de audio disponible para $videoId');
        return null;
      }

      final tempDir = await getTemporaryDirectory();
      final tempPath =
          '${tempDir.path}/dl_aud_${videoId}_${streamInfo.tag}_${DateTime.now().millisecondsSinceEpoch}.${streamInfo.container.name}';
      tempFile = File(tempPath);

      await _ytStreams.downloadStreamToFile(
        streamInfo,
        tempPath,
        onProgress: (received, total) {
          if (total > 0) {
            onProgress((received * 0.90).round(), total);
          }
        },
        cancelToken: cancelToken,
      );
      _throwIfCancelled(cancelToken);

      // La ruta final se prepara hasta tener el audio completo: hacerlo borra
      // la copia anterior, y si la descarga fallara se perdería la canción.
      // En álbumes se repiten títulos ("Intro", "Interlude"...): con el artista
      // en el nombre no se borra la canción de otro álbum ya descargado.
      final fileTitle = albumName != null &&
              artistName != null &&
              artistName.trim().isNotEmpty
          ? '${artistName.trim()} - $title'
          : title;
      final finalSavePath = await _getAudioDownloadPath(fileTitle);
      if (finalSavePath == null) {
        debugPrint('No se pudo obtener ruta de guardado para audio');
        return null;
      }
      createdPath = finalSavePath;

      // Convertir o remuxear a un archivo .m4a estándar (no fragmentado) para
      // garantizar compatibilidad con etiquetas, portadas y reproductores.
      try {
        await _ytStreams.convertToM4a(
          inputPath: tempPath,
          outputPath: finalSavePath,
          bitrate: targetBitrate ?? 128000,
        );
      } catch (e) {
        debugPrint('convertToM4a falló, usando copia directa si es MP4: $e');
        if (streamInfo.container == StreamContainer.mp4) {
          await tempFile.copy(finalSavePath);
        } else {
          rethrow;
        }
      }

      _throwIfCancelled(cancelToken);
      createdPath = null; // audio completo: si falla algo después, se conserva

      final totalBytes = streamInfo.size.totalBytes > 0
          ? streamInfo.size.totalBytes
          : 100;
      onProgress((totalBytes * 0.95).round(), totalBytes);

      // Preparar metadatos de artista y título limpios.
      String artist = (artistName != null &&
              artistName.trim().isNotEmpty &&
              !RegExp(r'^\d+:\d+$').hasMatch(artistName.trim()))
          ? artistName.trim()
          : 'Unknown Artist';
      String songTitle = title.trim();

      if (title.contains(' - ') && artist == 'Unknown Artist') {
        final parts = title.split(' - ');
        artist = parts[0].trim();
        songTitle = parts.sublist(1).join(' - ').trim();
      }

      // Descargar la portada HD para guardarla localmente e inyectarla al M4A.
      List<int>? artworkBytes;
      String? localArtworkPath;
      if (artworkUrl != null && artworkUrl.isNotEmpty) {
        try {
          final hdArtworkUrl = artworkUrl.replaceFirst(
            RegExp(r'=w\d+-h\d+.*'),
            '=w1080-h1080',
          );
          final res = await _dio.get<List<int>>(
            hdArtworkUrl,
            options: Options(responseType: ResponseType.bytes),
          );
          artworkBytes = res.data;

          if (artworkBytes != null && artworkBytes.isNotEmpty) {
            final docDir = await getApplicationDocumentsDirectory();
            final coversDir = Directory('${docDir.path}/covers');
            if (!await coversDir.exists()) {
              await coversDir.create(recursive: true);
            }

            final safeTitle = _sanitizeFileName(fileTitle);
            final coverFile = File('${coversDir.path}/$safeTitle.jpg');
            await coverFile.writeAsBytes(artworkBytes);
            localArtworkPath = 'file://${coverFile.path}';
          }
        } catch (e) {
          debugPrint('Error descargando portada para etiquetas: $e');
        }
      }

      try {
        await AudioTagUtils.write(
          finalSavePath,
          title: songTitle,
          artist: artist,
          album: albumName,
          covers:
              artworkBytes != null ? [Uint8List.fromList(artworkBytes)] : [],
        );
      } catch (e) {
        debugPrint('Error escribiendo etiquetas M4A: $e');
      }

      // Sincronizar en memoria y disco en AudioManager para que aparezca de
      // inmediato con portada y artista sin pisar cambios concurrentes.
      await _forgetDeleted(finalSavePath);
      await AudioManager().importMetadata({
        finalSavePath: {
          'artist': artist,
          'title': songTitle,
          'album': ?albumName,
          'artworkUrl': localArtworkPath ?? artworkUrl,
          'coverSearched': true,
          'videoId': videoId,
        },
      });

      LyricsService()
          .prefetchLyrics(finalSavePath, artist, songTitle)
          .catchError((e) {
        debugPrint('Error precargando letra: $e');
      });

      await _ytStreams.scanMedia(finalSavePath);
      onProgress(totalBytes, totalBytes);

      debugPrint('Descarga de audio completada: $finalSavePath');
      return finalSavePath;
    } on YoutubeBlockedException {
      rethrow;
    } catch (e, stacktrace) {
      await _deleteQuietly(createdPath);
      _throwIfCancelled(cancelToken);
      debugPrint('Error en descarga de audio: $e\n$stacktrace');
      return null;
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<String?> downloadVideo(
    String videoId,
    String title,
    void Function(int, int) onProgress, {
    String? artistName,
    int? itag,
    int? audioItag,
    bool isMuxed = false,
    String? qualityLabel,
    CancelToken? cancelToken,
  }) async {
    String? createdPath; // archivo final a medias, para borrarlo si algo falla
    File? tempVideoFile;
    File? tempAudioFile;
    try {
      debugPrint(
        'Iniciando descarga de video: $title (itag=$itag, audioItag=$audioItag, isMuxed=$isMuxed, quality=$qualityLabel)',
      );
      if (!await _requestPermissions(isVideo: true)) {
        debugPrint('Permisos de video denegados');
        return null;
      }

      final manifest = await _ytStreams.getManifest(
        videoId,
        title: title,
        artist: artistName,
      );
      _throwIfCancelled(cancelToken);

      final finalSavePath =
          await _getVideoDownloadPath(title, qualityLabel: qualityLabel);
      if (finalSavePath == null) {
        debugPrint('No se pudo obtener ruta de guardado para video');
        return null;
      }
      createdPath = finalSavePath;

      // 1. Si se pidió un stream muxed o coincide con uno muxed: descarga directa.
      final matchedMuxed = itag != null
          ? manifest.muxed.where((s) => s.tag == itag).firstOrNull
          : null;

      if (isMuxed && matchedMuxed != null) {
        await _ytStreams.downloadStreamToFile(
          matchedMuxed,
          finalSavePath,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        await _ytStreams.scanMedia(finalSavePath);
        return finalSavePath;
      }

      // 2. Buscar pista videoOnly MP4 + pista audioOnly MP4 (AAC) y unirlas
      //    con MediaMuxer nativo.
      VideoOnlyStreamInfo? videoStream;
      if (itag != null) {
        videoStream = manifest.videoOnly
            .where((s) => s.tag == itag)
            .firstOrNull;
      }
      if (videoStream == null) {
        final mp4Videos = manifest.videoOnly
            .where((s) => s.container == StreamContainer.mp4)
            .toList()
          ..sort((a, b) =>
              b.videoResolution.height.compareTo(a.videoResolution.height));
        videoStream = mp4Videos.firstOrNull;
      }

      AudioOnlyStreamInfo? audioStream;
      if (audioItag != null) {
        audioStream = manifest.audioOnly
            .where((s) => s.tag == audioItag)
            .firstOrNull;
      }
      if (audioStream == null) {
        final mp4Audios = manifest.audioOnly
            .where((s) => s.container == StreamContainer.mp4)
            .toList()
          ..sort((a, b) =>
              b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
        audioStream = mp4Audios.firstOrNull;
      }

      // Si no hay pares videoOnly + audioOnly MP4, caer a cualquier muxed disponible.
      if (videoStream == null || audioStream == null) {
        final fallbackMuxed = matchedMuxed ??
            (manifest.muxed.isNotEmpty
                ? (manifest.muxed.toList()
                      ..sort((a, b) => b.bitrate.bitsPerSecond
                          .compareTo(a.bitrate.bitsPerSecond)))
                    .first
                : null);
        if (fallbackMuxed == null) {
          debugPrint('No hay streams de video compatibles para $videoId');
          return null;
        }
        await _ytStreams.downloadStreamToFile(
          fallbackMuxed,
          finalSavePath,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        await _ytStreams.scanMedia(finalSavePath);
        return finalSavePath;
      }

      final tempDir = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final tempVidPath =
          '${tempDir.path}/dl_vid_${videoId}_${videoStream.tag}_$stamp.mp4';
      final tempAudPath =
          '${tempDir.path}/dl_vaud_${videoId}_${audioStream.tag}_$stamp.m4a';
      tempVideoFile = File(tempVidPath);
      tempAudioFile = File(tempAudPath);

      final vidBytes = videoStream.size.totalBytes;
      final audBytes = audioStream.size.totalBytes;
      final combinedTotal = (vidBytes + audBytes) > 0 ? (vidBytes + audBytes) : 100;

      int gotVideo = 0;
      int gotAudio = 0;

      void reportCombined() {
        final current = ((gotVideo + gotAudio) * 0.95).round();
        onProgress(current, combinedTotal);
      }

      await _ytStreams.downloadStreamToFile(
        videoStream,
        tempVidPath,
        onProgress: (received, _) {
          gotVideo = received;
          reportCombined();
        },
        cancelToken: cancelToken,
      );

      await _ytStreams.downloadStreamToFile(
        audioStream,
        tempAudPath,
        onProgress: (received, _) {
          gotAudio = received;
          reportCombined();
        },
        cancelToken: cancelToken,
      );
      _throwIfCancelled(cancelToken);

      await _ytStreams.muxVideoAndAudio(
        videoPath: tempVidPath,
        audioPath: tempAudPath,
        outputPath: finalSavePath,
      );

      await _ytStreams.scanMedia(finalSavePath);
      onProgress(combinedTotal, combinedTotal);

      debugPrint('Descarga de video completada: $finalSavePath');
      return finalSavePath;
    } on YoutubeBlockedException {
      rethrow;
    } catch (e, stacktrace) {
      await _deleteQuietly(createdPath);
      _throwIfCancelled(cancelToken);
      debugPrint('Error en descarga de video: $e\n$stacktrace');
      return null;
    } finally {
      for (final f in [tempVideoFile, tempAudioFile]) {
        if (f != null) {
          try {
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
  }

  Future<String?> _getVideoDownloadPath(
    String title, {
    String? qualityLabel,
  }) async {
    Directory? directory;
    if (Platform.isAndroid) {
      directory = Directory('/storage/emulated/0/Movies');
      if (!await directory.exists()) {
        try {
          await directory.create(recursive: true);
        } catch (_) {
          directory = await getExternalStorageDirectory();
        }
      }
    } else {
      directory = await getApplicationDocumentsDirectory();
    }

    if (directory == null) return null;

    final customDir = Directory('${directory.path}/AppRec');
    if (!await customDir.exists()) {
      await customDir.create(recursive: true);
    }

    final cleanTitle = _sanitizeFileName(title);
    final suffix =
        (qualityLabel != null && qualityLabel.isNotEmpty) ? ' ($qualityLabel)' : '';
    return _resolveWritablePath(customDir, '$cleanTitle$suffix', 'mp4');
  }

  Future<bool> _requestPermissions({required bool isVideo}) async {
    if (!Platform.isAndroid) return true;

    if (isVideo) {
      if (await Permission.videos.isGranted ||
          await Permission.storage.isGranted) {
        return true;
      }
      final statuses = await [
        Permission.videos,
        Permission.storage,
      ].request();
      if (statuses[Permission.videos]?.isGranted == true ||
          statuses[Permission.storage]?.isGranted == true) {
        return true;
      }
      // En Android 11+ Scoped Storage permite crear archivos propios en Movies/
      // aunque el usuario aún no haya concedido lectura global de videos.
      return true;
    } else {
      if (await Permission.audio.isGranted ||
          await Permission.storage.isGranted) {
        return true;
      }
      final statuses = await [
        Permission.audio,
        Permission.storage,
      ].request();
      return statuses[Permission.audio]?.isGranted == true ||
          statuses[Permission.storage]?.isGranted == true;
    }
  }

  Future<String?> _getAudioDownloadPath(String title) async {
    Directory? directory;
    if (Platform.isAndroid) {
      directory = Directory('/storage/emulated/0/Music');
      if (!await directory.exists()) {
        directory = await getExternalStorageDirectory();
      }
    } else {
      directory = await getApplicationDocumentsDirectory();
    }

    if (directory == null) return null;

    final customDir = Directory('${directory.path}/AppRec');
    if (!await customDir.exists()) {
      await customDir.create(recursive: true);
    }

    final cleanTitle = _sanitizeFileName(title);
    return _resolveWritablePath(customDir, cleanTitle, 'm4a');
  }
}
