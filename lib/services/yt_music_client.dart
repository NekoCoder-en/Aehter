import 'dart:convert';

import 'package:dart_ytmusic_api/dart_ytmusic_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:screen_recorder/utils/music_match.dart';

/// Canción o video encontrado en YouTube Music.
typedef YtTrack = ({
  String videoId,
  String title,
  String artist,
  int? seconds,
  String? artworkUrl,
});

/// YouTube está limitando a esta conexión por hacer demasiadas búsquedas.
class YtMusicLimitedException implements Exception {
  @override
  String toString() => 'YouTube Music está limitando las búsquedas';
}

/// Búsquedas en YouTube Music.
///
/// Usa dart_ytmusic_api solo para la conexión: su lectura de resultados falla
/// completa si una sola fila viene distinta, y entonces Explorar terminaba
/// usando YouTube normal, con miniaturas de video en vez de portadas.
class YtMusicClient {
  static const String _songsFilter =
      'Eg-KAQwIARAAGAAgACgAMABqChAEEAMQCRAFEAo%3D';
  static const String _videosFilter =
      'Eg-KAQwIABABGAAgACgAMABqChAEEAMQCRAFEAo%3D';

  // El paquete ya es una sola instancia para toda la app.
  static final YTMusic _api = YTMusic();
  static Future<void>? _starting;

  /// Conexión lista para usar, compartida por toda la app.
  static Future<YTMusic> ready() async {
    if (!_isReady) {
      try {
        await (_starting ??= _start());
      } finally {
        _starting = null;
      }
    }
    return _api;
  }

  // El paquete se da por iniciado aunque la página haya llegado incompleta, y
  // así fallaba todo hasta reiniciar la app.
  static bool get _isReady =>
      _api.hasInitialized &&
      (_api.config['INNERTUBE_API_VERSION'] ?? '').isNotEmpty;

  static Future<void> _start() async {
    _api.hasInitialized = false;
    await _api.initialize();
    if (_isReady) return;
    _api.hasInitialized = false;
    throw StateError('YouTube Music respondió sin configuración');
  }

  static Future<List<YtTrack>> searchSongs(String query) =>
      _search(query, _songsFilter);

  /// Una página de una playlist pública. Las páginas siguientes usan el token
  /// de continuación devuelto por YouTube, sin necesidad de iniciar sesión.
  static Future<dynamic> playlistPage(
    String playlistId, {
    String? continuation,
  }) async {
    final api = await ready();
    final body = continuation == null
        ? {
            'browseId': playlistId.startsWith('VL')
                ? playlistId
                : 'VL$playlistId',
          }
        : {'continuation': continuation};
    try {
      return await api.constructRequest('browse', body: body);
    } catch (e) {
      if (RegExp(r' - (403|429) - ').hasMatch('$e')) {
        throw YtMusicLimitedException();
      }
      rethrow;
    }
  }

  /// Expone el mismo parseo tolerante que usan las búsquedas. Una fila dañada
  /// se descarta sin impedir que se importe el resto de la playlist.
  static YtTrack? parseTrackRow(dynamic row) => _parse(row);

  static Future<List<YtTrack>> searchVideos(String query) =>
      _search(query, _videosFilter);

  static Future<List<YtTrack>> _search(String query, String filter) async {
    dynamic data;
    try {
      data = await _request(query, filter);
    } on YtMusicLimitedException {
      rethrow;
    } catch (e) {
      // La configuración pudo caducar: renovarla y probar una vez más.
      debugPrint('YouTube Music falló, reintentando: $e');
      _api.hasInitialized = false;
      data = await _request(query, filter);
    }

    final tracks = <YtTrack>[];
    final seen = <String>{};
    for (final row in traverseList(data, ['musicResponsiveListItemRenderer'])) {
      try {
        final track = _parse(row);
        if (track != null && seen.add(track.videoId)) tracks.add(track);
      } catch (e) {
        debugPrint('Resultado de YouTube Music ignorado: $e');
      }
    }
    return tracks;
  }

  static Future<dynamic> _request(String query, String filter) async {
    final api = await ready();
    try {
      return await api.constructRequest(
        'search',
        body: {'query': query, 'params': filter},
      );
    } catch (e) {
      // El paquete solo da el código dentro del texto. Insistir alarga el límite.
      if (RegExp(r' - (403|429) - ').hasMatch('$e')) {
        throw YtMusicLimitedException();
      }
      rethrow;
    }
  }

  static YtTrack? _parse(dynamic row) {
    final videoId =
        traverseString(row, ['playNavigationEndpoint', 'videoId']) ??
        traverseString(row, ['watchEndpoint', 'videoId']) ??
        '';
    final runs = traverseList(row, [
      'flexColumns',
      'runs',
    ]).expand((e) => e is List ? e : [e]).toList();
    if (videoId.isEmpty || runs.isEmpty) return null;

    String text(dynamic run) => traverseString(run, ['text'])?.trim() ?? '';
    final title = text(runs.first);
    if (title.isEmpty) return null;

    final durationPattern = RegExp(r'^(?:\d+:)?\d{1,2}:\d{2}$');
    final details = runs.skip(1).toList();
    // Los enlaces de artista empiezan por UC. Sin enlace, el primer texto que
    // no sea separador, tipo de resultado ni duración.
    const labels = {'song', 'video', 'canción', 'episode', 'episodio'};
    final artistRun =
        details
            .where(
              (run) =>
                  (traverseString(run, ['browseId']) ?? '').startsWith('UC') &&
                  text(run).isNotEmpty,
            )
            .firstOrNull ??
        details.where((run) {
          final value = text(run);
          return value.length > 1 &&
              !labels.contains(value.toLowerCase()) &&
              !durationPattern.hasMatch(value);
        }).firstOrNull;
    final durationText = details
        .map(text)
        .where(durationPattern.hasMatch)
        .firstOrNull;

    final thumbnail = traverseList(row, [
      'thumbnails',
    ]).whereType<Map>().lastOrNull?['url'];
    return (
      videoId: videoId,
      title: title,
      artist: artistRun == null ? '' : text(artistRun),
      seconds: durationText == null ? null : _seconds(durationText),
      artworkUrl: thumbnail is String ? largeArtwork(thumbnail) : null,
    );
  }

  static int _seconds(String text) =>
      text.split(':').fold(0, (total, part) => total * 60 + int.parse(part));

  static String largeArtwork(String url) =>
      url.replaceFirst(RegExp(r'=w\d+-h\d+.*'), '=w1080-h1080');

  /// true si [url] es la miniatura de un video y no la portada de la canción.
  static bool isVideoThumbnail(String url) => url.contains('ytimg.com');

  /// Portada de la canción para algo que solo trae miniatura de video: primero
  /// en YouTube Music y luego en iTunes. Exige que coincidan título y artista;
  /// si no hay ninguna segura, devuelve null.
  static Future<String?> findCover(String title, String? artist) async {
    final singer = (artist ?? '')
        .replaceAll(RegExp(r'\s+-\s+Topic$|VEVO$'), '')
        .trim();
    final cleanTitle = title
        .replaceAll(_bracketed, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final name = cleanTitle.isEmpty ? title : cleanTitle;
    final query =
        singer.isEmpty || name.toLowerCase().contains(singer.toLowerCase())
        ? name
        : '$singer $name';

    final wanted = ' ${normalizeMusicText('$title $singer')} ';
    bool mentions(String value) {
      final phrase = normalizeMusicText(value);
      return phrase.isNotEmpty && wanted.contains(' $phrase ');
    }

    for (final search in [searchSongs, _searchItunes]) {
      try {
        final candidates = (await search(query))
            .take(10)
            .where(
              (t) =>
                  t.artworkUrl != null &&
                  !isVideoThumbnail(t.artworkUrl!) &&
                  mentions(t.artist),
            )
            .toList();
        final match =
            candidates.where((t) => mentions(t.title)).firstOrNull ??
            candidates
                .where((t) => mentions(t.title.replaceAll(_bracketed, ' ')))
                .firstOrNull;
        if (match != null) return match.artworkUrl;
      } catch (e) {
        debugPrint('Portada no disponible en una fuente: $e');
      }
    }
    return null;
  }

  static final RegExp _bracketed = RegExp(r'\([^)]*\)|\[[^\]]*\]');

  static Future<List<YtTrack>> _searchItunes(String query) async {
    final response = await Dio().get<String>(
      'https://itunes.apple.com/search',
      queryParameters: {
        'term': query,
        'media': 'music',
        'entity': 'song',
        'limit': 10,
      },
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    final results =
        (jsonDecode(response.data!) as Map<String, dynamic>)['results'] as List;
    return [
      for (final item in results.whereType<Map<String, dynamic>>())
        (
          videoId: '',
          title: '${item['trackName'] ?? ''}',
          artist: '${item['artistName'] ?? ''}',
          seconds: null,
          artworkUrl: (item['artworkUrl100'] as String?)?.replaceFirst(
            '100x100',
            '1000x1000',
          ),
        ),
    ];
  }
}
