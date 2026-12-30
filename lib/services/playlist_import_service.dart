import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:screen_recorder/models/imported_playlist.dart';
import 'package:screen_recorder/services/yt_music_client.dart';

/// Obtiene únicamente metadatos públicos. Nunca extrae audio de los servicios
/// de origen ni solicita sus credenciales.
class PlaylistImportService {
  final Dio _dio;

  PlaylistImportService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 60),
              headers: {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36',
                'Accept-Language': 'es-MX,es;q=0.9,en;q=0.7',
              },
            ),
          );

  Future<ImportedPlaylist> importUrl(String input) async {
    final url = _extractUrl(input);
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw const PlaylistImportException('No se encontró un enlace válido.');
    }
    final host = uri.host.toLowerCase();
    try {
      if (host == 'spotify.link' || host == 'deezer.page.link') {
        final response = await _dio.get<String>(url);
        final resolved = response.realUri.toString();
        if (resolved == url) {
          throw const PlaylistImportException(
            'No se pudo abrir el enlace acortado.',
          );
        }
        return await importUrl(resolved);
      }
      if (host == 'open.spotify.com' || host.endsWith('.spotify.com')) {
        return await _importSpotify(uri);
      }
      if (host == 'music.youtube.com' ||
          host == 'youtube.com' ||
          host.endsWith('.youtube.com')) {
        return await _importYoutubeMusic(uri);
      }
      if (host == 'deezer.com' || host.endsWith('.deezer.com')) {
        return await _importDeezer(uri);
      }
      if (host == 'music.apple.com') {
        return await _importAppleMusic(uri);
      }
    } on PlaylistImportException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404) {
        throw const PlaylistImportException(
          'La playlist no existe, es privada o ya no está disponible.',
        );
      }
      if (status == 403 || status == 429) {
        throw const PlaylistImportException(
          'El servicio está limitando las solicitudes. Espera un momento e inténtalo de nuevo.',
        );
      }
      throw const PlaylistImportException(
        'No se pudo conectar. Revisa tu internet e inténtalo de nuevo.',
      );
    } catch (_) {
      throw const PlaylistImportException(
        'El servicio cambió su formato o la playlist no es pública. También puedes importar un CSV.',
      );
    }
    throw const PlaylistImportException(
      'Servicio no reconocido. Usa Spotify, YouTube Music, Deezer, Apple Music o un archivo CSV.',
    );
  }

  String _extractUrl(String input) {
    final match = RegExp(
      r'https?://[^\s<>]+',
      caseSensitive: false,
    ).firstMatch(input.trim());
    if (match == null) {
      throw const PlaylistImportException(
        'Pega un enlace que comience con http:// o https://',
      );
    }
    return match.group(0)!.replaceFirst(RegExp(r'[\]),;.!?]+$'), '');
  }

  // -------------------------------------------------------------- Spotify

  Future<ImportedPlaylist> _importSpotify(Uri uri) async {
    final kind = _pathKind(uri, const {'playlist', 'album', 'track'});
    if (kind == null) {
      throw const PlaylistImportException(
        'El enlace de Spotify no contiene una playlist o un álbum.',
      );
    }
    final id = _idAfterKind(uri, kind);
    final response = await _dio.get<String>(
      'https://open.spotify.com/embed/$kind/$id',
    );
    return parseSpotify(
      response.data ?? '',
      sourceUrl: uri.toString(),
      requestedId: id,
    );
  }

  static ImportedPlaylist parseSpotify(
    String html, {
    String? sourceUrl,
    String? requestedId,
  }) {
    final jsonText = _scriptContents(html, '__NEXT_DATA__');
    final decoded = jsonDecode(jsonText);
    final entity = _firstValue(decoded, 'entity');
    if (entity is! Map) {
      throw const PlaylistImportException(
        'Spotify no devolvió las canciones de esta playlist.',
      );
    }
    final kind = '${entity['type'] ?? ''}';
    final rawTracks = entity['trackList'] is List
        ? entity['trackList'] as List
        : const [];
    final artwork = _spotifyArtwork(entity['coverArt']);
    final albumName = kind == 'album'
        ? '${entity['title'] ?? entity['name'] ?? ''}'
        : null;
    final tracks = <ImportedTrack>[];

    if (kind == 'track') {
      final track = _spotifyTrack(entity, 0, artwork);
      if (track != null) tracks.add(track);
    } else {
      for (var i = 0; i < rawTracks.length; i++) {
        final row = rawTracks[i];
        if (row is! Map) continue;
        final track = _spotifyTrack(
          row,
          tracks.length,
          artwork,
          albumName: albumName,
        );
        if (track != null) tracks.add(track);
      }
    }
    if (tracks.isEmpty) {
      throw const PlaylistImportException(
        'No hay canciones públicas disponibles en este enlace.',
      );
    }
    return ImportedPlaylist(
      source: MusicImportSource.spotify,
      sourceId: '${entity['id'] ?? requestedId ?? 'spotify'}',
      sourceUrl: sourceUrl,
      title: '${entity['title'] ?? entity['name'] ?? 'Playlist de Spotify'}',
      artworkUrl: artwork,
      isAlbum: kind == 'album',
      tracks: tracks,
      // El embed público puede devolver solo una parte de playlists extensas.
      isPartial: kind == 'playlist' && tracks.length >= 100,
      declaredTotal: tracks.length >= 100 ? null : tracks.length,
    );
  }

  static ImportedTrack? _spotifyTrack(
    Map row,
    int position,
    String? playlistArtwork, {
    String? albumName,
  }) {
    final title = '${row['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    final uri = '${row['uri'] ?? ''}';
    final millis = row['duration'] is num
        ? (row['duration'] as num).round()
        : null;
    return ImportedTrack(
      sourceId: uri.isNotEmpty ? uri : '${row['uid'] ?? 'spotify-$position'}',
      position: position,
      title: title,
      artist: '${row['subtitle'] ?? ''}'.replaceAll('\u00a0', ' ').trim(),
      album: albumName?.trim().isEmpty == true ? null : albumName?.trim(),
      duration: millis == null ? null : Duration(milliseconds: millis),
      artworkUrl: _spotifyArtwork(row['coverArt']) ?? playlistArtwork,
      sourceUrl: uri.startsWith('spotify:track:')
          ? 'https://open.spotify.com/track/${uri.split(':').last}'
          : null,
    );
  }

  static String? _spotifyArtwork(dynamic cover) {
    if (cover is! Map || cover['sources'] is! List) return null;
    final sources = cover['sources'] as List;
    for (final source in sources.reversed) {
      if (source is Map && source['url'] is String) {
        return source['url'] as String;
      }
    }
    return null;
  }

  // ---------------------------------------------------------- Apple Music

  Future<ImportedPlaylist> _importAppleMusic(Uri uri) async {
    final kind = _pathKind(uri, const {'playlist', 'album'});
    if (kind == null || uri.pathSegments.isEmpty) {
      throw const PlaylistImportException(
        'El enlace de Apple Music no contiene una playlist o un álbum.',
      );
    }
    final response = await _dio.get<String>(uri.toString());
    return parseAppleMusic(
      response.data ?? '',
      sourceUrl: uri.toString(),
      sourceId: uri.pathSegments.last,
      isAlbum: kind == 'album',
    );
  }

  static ImportedPlaylist parseAppleMusic(
    String html, {
    String? sourceUrl,
    String sourceId = 'apple',
    bool isAlbum = false,
  }) {
    final decoded = jsonDecode(_scriptContents(html, 'serialized-server-data'));
    final root = decoded is Map ? decoded['data'] : decoded;
    final page = root is List ? _firstValue(root, 'sections') : null;
    if (page is! List) {
      throw const PlaylistImportException(
        'Apple Music no devolvió el contenido de esta playlist.',
      );
    }
    // _firstValue devolvió las secciones; recupera su contenedor para leer el título.
    final pageData = _findMapWithKey(root, 'sections');
    final sections = pageData?['sections'] as List? ?? page;
    final trackSection = sections.whereType<Map>().firstWhere(
      (section) => '${section['id'] ?? ''}'.startsWith('track-list'),
      orElse: () => const {},
    );
    final items = trackSection['items'] is List
        ? trackSection['items'] as List
        : const [];
    final tracks = <ImportedTrack>[];
    for (final item in items) {
      if (item is! Map) continue;
      final title = '${item['title'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      final descriptor = item['contentDescriptor'];
      final identifiers = descriptor is Map ? descriptor['identifiers'] : null;
      final adamId = identifiers is Map
          ? '${identifiers['storeAdamID'] ?? ''}'
          : '';
      final artistLinks = item['subtitleLinks'] is List
          ? item['subtitleLinks'] as List
          : const [];
      final artists = artistLinks
          .whereType<Map>()
          .map((link) => '${link['title'] ?? ''}'.trim())
          .where((name) => name.isNotEmpty)
          .join(', ');
      final albumLinks = item['tertiaryLinks'] is List
          ? item['tertiaryLinks'] as List
          : const [];
      final album = albumLinks
          .whereType<Map>()
          .map((link) => '${link['title'] ?? ''}')
          .firstWhere((name) => name.trim().isNotEmpty, orElse: () => '');
      final millis = item['duration'] is num
          ? (item['duration'] as num).round()
          : null;
      tracks.add(
        ImportedTrack(
          sourceId: adamId.isNotEmpty
              ? adamId
              : '${item['id'] ?? 'apple-${tracks.length}'}',
          position: tracks.length,
          title: title,
          artist: '${item['artistName'] ?? artists}',
          album: album.trim().isEmpty ? null : album.trim(),
          duration: millis == null ? null : Duration(milliseconds: millis),
          artworkUrl: _appleArtwork(item['artwork']),
          sourceUrl: descriptor is Map ? descriptor['url'] as String? : null,
        ),
      );
    }
    if (tracks.isEmpty) {
      throw const PlaylistImportException(
        'Apple Music no expuso canciones públicas para este enlace.',
      );
    }
    final header = sections.whereType<Map>().where((section) {
      final id = '${section['id'] ?? ''}';
      return id.startsWith('playlist-detail-header') ||
          id.startsWith('album-detail-header');
    }).firstOrNull;
    final headerItem =
        header?['items'] is List && (header!['items'] as List).isNotEmpty
        ? (header['items'] as List).first
        : null;
    final seo = pageData?['seoData'];
    var title = headerItem is Map
        ? '${headerItem['title'] ?? headerItem['name'] ?? ''}'
        : '';
    if (title.trim().isEmpty && seo is Map) title = '${seo['title'] ?? ''}';
    title = title.replaceAll(RegExp(r'\s+[-–]\s+Apple Music\s*$'), '').trim();
    if (title.isEmpty) {
      title = isAlbum ? 'Álbum de Apple Music' : 'Playlist de Apple Music';
    }
    return ImportedPlaylist(
      source: MusicImportSource.appleMusic,
      sourceId: sourceId,
      sourceUrl: sourceUrl,
      title: title,
      artworkUrl:
          _appleArtwork(headerItem is Map ? headerItem['artwork'] : null) ??
          _appleArtwork(trackSection['containerArtwork']) ??
          tracks.first.artworkUrl,
      isAlbum: isAlbum,
      tracks: tracks,
      isPartial: tracks.length >= 100,
      declaredTotal: tracks.length >= 100 ? null : tracks.length,
    );
  }

  static String? _appleArtwork(dynamic artwork) {
    if (artwork is! Map) return null;
    final dictionary = artwork['dictionary'] is Map
        ? artwork['dictionary'] as Map
        : artwork;
    final url = dictionary['url'];
    if (url is! String || url.isEmpty) return null;
    return url
        .replaceAll('{w}', '1000')
        .replaceAll('{h}', '1000')
        .replaceAll('{f}', 'jpg');
  }

  // ---------------------------------------------------------------- Deezer

  Future<ImportedPlaylist> _importDeezer(Uri uri) async {
    final kind = _pathKind(uri, const {'playlist', 'album', 'track'});
    if (kind == null) {
      throw const PlaylistImportException(
        'El enlace de Deezer no contiene una playlist o un álbum.',
      );
    }
    final id = _idAfterKind(uri, kind);
    final metadata = await _getJson('https://api.deezer.com/$kind/$id');
    if (metadata is! Map || metadata['error'] != null) {
      throw const PlaylistImportException(
        'Deezer no encontró esta playlist pública.',
      );
    }
    if (kind == 'track') {
      final track = _deezerTrack(metadata, 0, null, null);
      return ImportedPlaylist(
        source: MusicImportSource.deezer,
        sourceId: id,
        sourceUrl: uri.toString(),
        title: track.title,
        artworkUrl: track.artworkUrl,
        tracks: [track],
      );
    }

    final declaredTotal = metadata['nb_tracks'] is num
        ? (metadata['nb_tracks'] as num).round()
        : null;
    final rows = <Map>[];
    var next = 'https://api.deezer.com/$kind/$id/tracks?limit=100&index=0';
    var pageCount = 0;
    while (next.isNotEmpty && pageCount++ < 20 && rows.length < 2000) {
      final page = await _getJson(next);
      if (page is! Map || page['error'] != null) break;
      final data = page['data'] is List ? page['data'] as List : const [];
      rows.addAll(data.whereType<Map>());
      next = '${page['next'] ?? ''}';
      if (data.isEmpty) break;
      if (next.isEmpty &&
          declaredTotal != null &&
          rows.length < declaredTotal) {
        next =
            'https://api.deezer.com/$kind/$id/tracks?limit=100&index=${rows.length}';
      }
    }
    final artwork =
        '${metadata['picture_xl'] ?? metadata['cover_xl'] ?? metadata['picture_big'] ?? metadata['cover_big'] ?? ''}';
    final defaultArtist = metadata['artist'] is Map
        ? '${metadata['artist']['name'] ?? ''}'
        : '';
    final albumName = kind == 'album' ? '${metadata['title'] ?? ''}' : null;
    final tracks = <ImportedTrack>[];
    for (final row in rows) {
      try {
        tracks.add(
          _deezerTrack(
            row,
            tracks.length,
            artwork,
            defaultArtist,
            albumName: albumName,
          ),
        );
      } catch (_) {
        // Una pista dañada no invalida el resto.
      }
    }
    if (tracks.isEmpty) {
      throw const PlaylistImportException(
        'Deezer no devolvió canciones para este enlace.',
      );
    }
    return ImportedPlaylist(
      source: MusicImportSource.deezer,
      sourceId: id,
      sourceUrl: uri.toString(),
      title: '${metadata['title'] ?? 'Playlist de Deezer'}',
      artworkUrl: artwork.isEmpty ? tracks.first.artworkUrl : artwork,
      isAlbum: kind == 'album',
      tracks: tracks,
      declaredTotal: declaredTotal,
      isPartial: declaredTotal != null && tracks.length < declaredTotal,
    );
  }

  static ImportedTrack parseDeezerTrack(
    Map row, {
    int position = 0,
    String? playlistArtwork,
    String? defaultArtist,
    String? albumName,
  }) => _deezerTrack(
    row,
    position,
    playlistArtwork,
    defaultArtist,
    albumName: albumName,
  );

  static ImportedTrack _deezerTrack(
    Map row,
    int position,
    String? playlistArtwork,
    String? defaultArtist, {
    String? albumName,
  }) {
    final title = '${row['title'] ?? row['title_short'] ?? ''}'.trim();
    if (title.isEmpty) throw const FormatException('Missing title');
    final artist = row['artist'] is Map ? '${row['artist']['name'] ?? ''}' : '';
    final album = row['album'] is Map ? row['album'] as Map : const {};
    final artwork =
        '${album['cover_xl'] ?? album['cover_big'] ?? album['cover_medium'] ?? ''}';
    final seconds = row['duration'] is num
        ? (row['duration'] as num).round()
        : null;
    return ImportedTrack(
      sourceId: '${row['id'] ?? 'deezer-$position'}',
      position: position,
      title: title,
      artist: artist.trim().isNotEmpty ? artist : (defaultArtist ?? ''),
      album:
          albumName ??
          ('${album['title'] ?? ''}'.trim().isEmpty
              ? null
              : '${album['title']}'),
      duration: seconds == null ? null : Duration(seconds: seconds),
      artworkUrl: artwork.isEmpty ? playlistArtwork : artwork,
      sourceUrl: row['link'] as String?,
    );
  }

  // --------------------------------------------------------- YouTube Music

  Future<ImportedPlaylist> _importYoutubeMusic(Uri uri) async {
    final id = uri.queryParameters['list'] ?? '';
    if (id.isEmpty || id.startsWith('RD') || id == 'LM') {
      throw const PlaylistImportException(
        'Usa el enlace de una playlist normal. Los mixes y Me gusta privados no se pueden importar.',
      );
    }
    final tracks = <ImportedTrack>[];
    final seen = <String>{};
    String? continuation;
    String title = id.startsWith('OLAK5uy_')
        ? 'Álbum de YouTube Music'
        : 'Playlist de YouTube Music';
    String? artwork;
    var complete = true;
    var pageNumber = 0;

    do {
      final page = await YtMusicClient.playlistPage(
        id,
        continuation: continuation,
      );
      if (pageNumber == 0) {
        final header =
            _allValues(
              page,
              'musicResponsiveHeaderRenderer',
            ).whereType<Map>().firstOrNull ??
            _allValues(
              page,
              'musicDetailHeaderRenderer',
            ).whereType<Map>().firstOrNull;
        if (header != null) {
          title = _runsText(header['title']).trim().isEmpty
              ? title
              : _runsText(header['title']).trim();
          artwork = _lastThumbnail(header);
        }
      }
      var added = 0;
      for (final row in _allValues(page, 'musicResponsiveListItemRenderer')) {
        final parsed = YtMusicClient.parseTrackRow(row);
        if (parsed == null ||
            parsed.videoId.isEmpty ||
            !seen.add(parsed.videoId)) {
          continue;
        }
        tracks.add(
          ImportedTrack(
            sourceId: parsed.videoId,
            position: tracks.length,
            title: parsed.title,
            artist: parsed.artist,
            duration: parsed.seconds == null
                ? null
                : Duration(seconds: parsed.seconds!),
            artworkUrl: parsed.artworkUrl,
            sourceUrl: 'https://music.youtube.com/watch?v=${parsed.videoId}',
            directVideoId: parsed.videoId,
          ),
        );
        added++;
      }
      final next = _playlistContinuation(page);
      if (added == 0 && tracks.isEmpty) {
        throw const PlaylistImportException(
          'YouTube Music no devolvió canciones. Comprueba que la playlist sea pública o no listada.',
        );
      }
      if (next == continuation) break;
      continuation = next;
      if (pageNumber >= 19 && continuation != null) complete = false;
      pageNumber++;
    } while (continuation != null && pageNumber < 20);

    return ImportedPlaylist(
      source: MusicImportSource.youtubeMusic,
      sourceId: id,
      sourceUrl: uri.toString(),
      title: title,
      artworkUrl: artwork ?? tracks.firstOrNull?.artworkUrl,
      isAlbum: id.startsWith('OLAK5uy_'),
      tracks: tracks,
      isPartial: !complete,
    );
  }

  static String? _playlistContinuation(dynamic page) {
    // En playlists normales YouTube pone el token en sectionListRenderer,
    // no en un continuationItemRenderer visible.
    for (final data in _allValues(page, 'nextContinuationData')) {
      if (data is Map && data['continuation'] is String) {
        final token = data['continuation'] as String;
        if (token.isNotEmpty) return token;
      }
    }
    for (final renderer in _allValues(page, 'continuationItemRenderer')) {
      if (renderer is! Map) continue;
      final token = _firstValue(renderer, 'token');
      if (token is String && token.isNotEmpty) return token;
      final continuation = _firstValue(renderer, 'continuation');
      if (continuation is String && continuation.isNotEmpty) {
        return continuation;
      }
    }
    return null;
  }

  // ----------------------------------------------------------- CSV y texto

  ImportedPlaylist importText(
    String input, {
    String title = 'Lista importada',
    MusicImportSource source = MusicImportSource.text,
  }) {
    final text = input.replaceFirst('\ufeff', '').trim();
    if (text.isEmpty) {
      throw const PlaylistImportException('Pega al menos una canción.');
    }
    if ((text.startsWith('[') || text.startsWith('{')) && text.length > 2) {
      try {
        return _importJson(jsonDecode(text), title);
      } on PlaylistImportException {
        rethrow;
      } catch (_) {
        // Si no es JSON válido, se procesa como texto normal.
      }
    }

    final lines = text.split(RegExp(r'\r?\n'));
    final delimiter = _csvDelimiter(lines.first);
    final firstRow = _parseCsvLine(lines.first, delimiter);
    final hasHeader = firstRow.any(
      (cell) => const {
        'title',
        'track',
        'track name',
        'track_title',
        'cleaned_title',
        'cancion',
        'canción',
        'artist',
        'artists',
        'artist name',
        'artista',
        'album',
        'álbum',
      }.contains(_normalizeHeader(cell)),
    );

    final tracks = <ImportedTrack>[];
    if (hasHeader) {
      final rows = _parseCsv(text, delimiter);
      final headers = rows.first.map(_normalizeHeader).toList();
      for (final row in rows.skip(1)) {
        final values = <String, String>{};
        for (var i = 0; i < headers.length && i < row.length; i++) {
          values[headers[i]] = row[i].trim();
        }
        final name = _firstColumn(values, const [
          'title',
          'track',
          'track name',
          'track_title',
          'cleaned_title',
          'cancion',
          'canción',
        ]);
        final artist = _firstColumn(values, const [
          'artist',
          'artists',
          'artist name',
          'artista',
        ]);
        if (name.isEmpty) continue;
        final durationText = _firstColumn(values, const [
          'duration',
          'duration_seconds',
          'duration_ms',
          'duracion',
          'duración',
        ]);
        final durationKey = values.keys
            .where(
              (key) => const [
                'duration',
                'duration_seconds',
                'duration_ms',
                'duracion',
                'duración',
              ].contains(key),
            )
            .firstOrNull;
        final videoId = _firstColumn(values, const [
          'videoid',
          'video_id',
          'yt_video_id',
        ]);
        tracks.add(
          ImportedTrack(
            sourceId: 'file-${tracks.length}',
            position: tracks.length,
            title: name,
            artist: artist,
            album: _emptyToNull(_firstColumn(values, const ['album', 'álbum'])),
            duration: _parseDuration(
              durationText,
              milliseconds: durationKey == 'duration_ms',
            ),
            directVideoId: videoId.length == 11 ? videoId : null,
            artworkUrl: _emptyToNull(
              _firstColumn(values, const [
                'artwork',
                'artworkurl',
                'artwork_url',
                'cover',
              ]),
            ),
          ),
        );
      }
    } else {
      for (final rawLine in lines) {
        final line = rawLine.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(RegExp(r'\s+[-–—]\s+'));
        final titleText = parts.length > 1
            ? parts.sublist(1).join(' - ').trim()
            : line;
        final artist = parts.length > 1 ? parts.first.trim() : '';
        if (titleText.isEmpty) continue;
        tracks.add(
          ImportedTrack(
            sourceId: 'text-${tracks.length}',
            position: tracks.length,
            title: titleText,
            artist: artist,
          ),
        );
      }
    }
    if (tracks.isEmpty) {
      throw const PlaylistImportException(
        'No se reconoció ninguna canción en el texto.',
      );
    }
    return ImportedPlaylist(
      source: source,
      sourceId: '${source.name}-${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      tracks: tracks,
    );
  }

  ImportedPlaylist _importJson(dynamic decoded, String title) {
    final lists = <dynamic>[];
    if (decoded is List) {
      lists.add(decoded);
    } else {
      lists.addAll(_allValues(decoded, 'tracks'));
      lists.addAll(_allValues(decoded, 'items'));
    }
    final tracks = <ImportedTrack>[];
    for (final list in lists.whereType<List>()) {
      for (final item in list) {
        if (item is! Map) continue;
        final name =
            '${item['title'] ?? item['trackName'] ?? item['name'] ?? ''}'
                .trim();
        if (name.isEmpty) continue;
        final artistObject = item['artist'];
        final artist = artistObject is Map
            ? '${artistObject['name'] ?? ''}'
            : '${item['artistName'] ?? item['artist'] ?? item['artists'] ?? ''}';
        final albumObject = item['album'];
        final album = albumObject is Map
            ? '${albumObject['name'] ?? albumObject['title'] ?? ''}'
            : '${item['album'] ?? ''}';
        final duration = _parseDuration(
          '${item['duration'] ?? item['duration_seconds'] ?? ''}',
        );
        final videoId = '${item['videoId'] ?? item['video_id'] ?? ''}';
        tracks.add(
          ImportedTrack(
            sourceId: '${item['id'] ?? 'json-${tracks.length}'}',
            position: tracks.length,
            title: name,
            artist: artist,
            album: _emptyToNull(album),
            duration: duration,
            directVideoId: videoId.length == 11 ? videoId : null,
          ),
        );
      }
      if (tracks.isNotEmpty) break;
    }
    if (tracks.isEmpty) {
      throw const PlaylistImportException(
        'El JSON no contiene una lista de canciones reconocible.',
      );
    }
    return ImportedPlaylist(
      source: MusicImportSource.file,
      sourceId: 'json-${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      tracks: tracks,
    );
  }

  static String _firstColumn(Map<String, String> values, List<String> names) {
    for (final name in names) {
      final value = values[name];
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  static String? _emptyToNull(String value) =>
      value.trim().isEmpty ? null : value.trim();

  static Duration? _parseDuration(String value, {bool milliseconds = false}) {
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.contains(':')) {
      final parts = text
          .split(':')
          .map((part) => int.tryParse(part.trim()))
          .toList();
      if (parts.any((part) => part == null)) return null;
      var seconds = 0;
      for (final part in parts) {
        seconds = seconds * 60 + part!;
      }
      return Duration(seconds: seconds);
    }
    final number = num.tryParse(text);
    if (number == null) return null;
    return milliseconds
        ? Duration(milliseconds: number.round())
        : Duration(seconds: number.round());
  }

  static String _normalizeHeader(String value) => value
      .replaceFirst('\ufeff', '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');

  static String _csvDelimiter(String line) {
    final candidates = [',', ';', '\t'];
    var best = ',';
    var count = 0;
    for (final candidate in candidates) {
      final occurrences = _parseCsvLine(line, candidate).length - 1;
      if (occurrences > count) {
        count = occurrences;
        best = candidate;
      }
    }
    return best;
  }

  static List<List<String>> _parseCsv(String text, String delimiter) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == '"') {
        if (quoted && i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (char == delimiter && !quoted) {
        row.add(cell.toString());
        cell.clear();
      } else if ((char == '\n' || char == '\r') && !quoted) {
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(cell.toString());
        cell.clear();
        if (row.any((value) => value.trim().isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(char);
      }
    }
    row.add(cell.toString());
    if (row.any((value) => value.trim().isNotEmpty)) rows.add(row);
    return rows;
  }

  static List<String> _parseCsvLine(String line, String delimiter) {
    final rows = _parseCsv(line, delimiter);
    return rows.isEmpty ? [line] : rows.first;
  }

  // -------------------------------------------------------------- Utilidades

  Future<dynamic> _getJson(String url) async {
    final response = await _dio.get<dynamic>(url);
    final data = response.data;
    return data is String ? jsonDecode(data) : data;
  }

  static String? _pathKind(Uri uri, Set<String> allowed) {
    for (final segment in uri.pathSegments) {
      final normalized = segment.toLowerCase();
      if (allowed.contains(normalized)) return normalized;
    }
    return null;
  }

  static String _idAfterKind(Uri uri, String kind) {
    final segments = uri.pathSegments;
    final index = segments.indexWhere(
      (segment) => segment.toLowerCase() == kind,
    );
    if (index < 0 || index + 1 >= segments.length) {
      throw const PlaylistImportException(
        'No se pudo leer el identificador del enlace.',
      );
    }
    final id = segments[index + 1].trim();
    if (id.isEmpty) {
      throw const PlaylistImportException(
        'No se pudo leer el identificador del enlace.',
      );
    }
    return id;
  }

  static String _scriptContents(String html, String id) {
    final escaped = RegExp.escape(id);
    final match = RegExp(
      '<script[^>]*id=["\']$escaped["\'][^>]*>(.*?)</script>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (match == null || match.group(1)!.trim().isEmpty) {
      throw const PlaylistImportException(
        'La página no incluyó los datos públicos necesarios.',
      );
    }
    return match.group(1)!.trim();
  }

  static dynamic _firstValue(dynamic node, String key) {
    if (node is Map) {
      if (node.containsKey(key)) return node[key];
      for (final value in node.values) {
        final result = _firstValue(value, key);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _firstValue(value, key);
        if (result != null) return result;
      }
    }
    return null;
  }

  static Map? _findMapWithKey(dynamic node, String key) {
    if (node is Map) {
      if (node.containsKey(key)) return node;
      for (final value in node.values) {
        final result = _findMapWithKey(value, key);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findMapWithKey(value, key);
        if (result != null) return result;
      }
    }
    return null;
  }

  static List<dynamic> _allValues(dynamic node, String key) {
    final result = <dynamic>[];
    void visit(dynamic value) {
      if (value is Map) {
        if (value.containsKey(key)) result.add(value[key]);
        for (final child in value.values) {
          visit(child);
        }
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(node);
    return result;
  }

  static String _runsText(dynamic value) {
    if (value is String) return value;
    if (value is! Map) return '';
    if (value['simpleText'] is String) return value['simpleText'] as String;
    final runs = value['runs'];
    if (runs is List) {
      return runs.whereType<Map>().map((run) => '${run['text'] ?? ''}').join();
    }
    return '';
  }

  static String? _lastThumbnail(dynamic node) {
    final groups = _allValues(node, 'thumbnails');
    for (final group in groups.reversed) {
      if (group is! List) continue;
      for (final thumbnail in group.reversed) {
        if (thumbnail is Map && thumbnail['url'] is String) {
          return thumbnail['url'] as String;
        }
      }
    }
    return null;
  }
}
