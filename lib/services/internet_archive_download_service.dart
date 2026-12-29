import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:screen_recorder/utils/music_match.dart';

enum InternetArchiveMediaType { audio, video }

class InternetArchiveDownloadException implements Exception {
  final String message;
  const InternetArchiveDownloadException(this.message);

  @override
  String toString() => message;
}

class InternetArchiveItem {
  final String identifier;
  final String title;
  final String creator;
  final String album;

  const InternetArchiveItem({
    required this.identifier,
    this.title = '',
    this.creator = '',
    this.album = '',
  });
}

class InternetArchiveFile {
  final String identifier;
  final String name;
  final String title;
  final String creator;
  final String artist;
  final String format;
  final String source;
  final int sizeBytes;
  final int matchScore;

  const InternetArchiveFile({
    required this.identifier,
    required this.name,
    this.title = '',
    this.creator = '',
    this.artist = '',
    this.format = '',
    this.source = '',
    this.sizeBytes = 0,
    this.matchScore = 0,
  });

  String get extension => name.split('.').last.toLowerCase();

  String get downloadUrl => internetArchiveDownloadUrl(identifier, name);

  InternetArchiveFile copyWithScore(int score) => InternetArchiveFile(
    identifier: identifier,
    name: name,
    title: title,
    creator: creator,
    artist: artist,
    format: format,
    source: source,
    sizeBytes: sizeBytes,
    matchScore: score,
  );
}

class InternetArchiveDownloadedFile {
  final File file;
  final int totalBytes;
  final InternetArchiveFile source;

  const InternetArchiveDownloadedFile({
    required this.file,
    required this.totalBytes,
    required this.source,
  });
}

String _archiveText(dynamic value) {
  if (value is List) return value.map(_archiveText).join(' ');
  return value?.toString() ?? '';
}

String _archivePhrase(String value) {
  final clean = value
      .replaceAll(RegExp(r'[\s]+'), ' ')
      .replaceAll(RegExp(r'["\\]'), ' ')
      .trim();
  return '"$clean"';
}

/// Consultas de más específica a más amplia. La decisión final no depende de
/// estos resultados: los metadatos y los archivos internos se validan después.
List<String> internetArchiveSearchQueries(
  String title, {
  String? artist,
  String? album,
  required InternetArchiveMediaType mediaType,
}) {
  final media = mediaType == InternetArchiveMediaType.audio
      ? 'mediatype:audio'
      : 'mediatype:movies';
  final cleanTitle = title.trim();
  final cleanArtist = artist
      ?.replaceAll(RegExp(r'\s+-\s+Topic\s*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*VEVO\s*$', caseSensitive: false), '')
      .trim();
  final cleanAlbum = album?.trim() ?? '';
  final queries = <String>[
    if (cleanTitle.isNotEmpty && cleanArtist != null && cleanArtist.isNotEmpty)
      '${_archivePhrase(cleanTitle)} AND ${_archivePhrase(cleanArtist)} AND $media',
    if (cleanTitle.isNotEmpty) '${_archivePhrase(cleanTitle)} AND $media',
    if (cleanAlbum.isNotEmpty && cleanArtist != null && cleanArtist.isNotEmpty)
      '${_archivePhrase(cleanAlbum)} AND ${_archivePhrase(cleanArtist)} AND $media',
  ];
  final seen = <String>{};
  return queries.where(seen.add).toList();
}

/// Codifica cada segmento sin convertir las barras de subcarpetas en `%2F`.
String internetArchiveDownloadUrl(String identifier, String fileName) {
  final id = identifier.trim();
  final segments = fileName.replaceAll('\\', '/').split('/');
  if (id.isEmpty ||
      segments.any(
        (segment) => segment.isEmpty || segment == '.' || segment == '..',
      )) {
    throw const InternetArchiveDownloadException(
      'Internet Archive devolvió una ruta de archivo inválida',
    );
  }
  return 'https://archive.org/download/${Uri.encodeComponent(id)}/'
      '${segments.map(Uri.encodeComponent).join('/')}';
}

List<InternetArchiveItem> parseInternetArchiveSearch(String body) {
  try {
    final root = const JsonDecoder().convert(body);
    if (root is! Map) return [];
    final decoded = Map<String, dynamic>.from(root);
    final response = decoded['response'];
    if (response is! Map || response['docs'] is! List) return [];
    final items = <InternetArchiveItem>[];
    final seen = <String>{};
    for (final doc in response['docs'] as List) {
      if (doc is! Map) continue;
      final identifier = _archiveText(doc['identifier']).trim();
      if (identifier.isEmpty || !seen.add(identifier)) continue;
      items.add(
        InternetArchiveItem(
          identifier: identifier,
          title: _archiveText(doc['title']),
          creator: _archiveText(doc['creator']),
          album: _archiveText(doc['album']),
        ),
      );
    }
    return items;
  } catch (_) {
    return [];
  }
}

int _archiveSize(dynamic value) {
  if (value is int) return value.clamp(0, 1 << 62);
  if (value is num) return value.toInt().clamp(0, 1 << 62);
  return int.tryParse(value?.toString() ?? '')?.clamp(0, 1 << 62) ?? 0;
}

const _audioExtensions = {'mp3', 'flac', 'm4a', 'ogg', 'opus', 'wav'};

List<InternetArchiveFile> parseInternetArchiveFiles(
  String identifier,
  Map metadataResponse,
  InternetArchiveMediaType mediaType,
) {
  final rawFiles = metadataResponse['files'];
  if (rawFiles is! List) return [];
  final result = <InternetArchiveFile>[];
  for (final raw in rawFiles) {
    if (raw is! Map) continue;
    final name = _archiveText(raw['name']).trim();
    final extension = name.contains('.')
        ? name.split('.').last.toLowerCase()
        : '';
    final supported = mediaType == InternetArchiveMediaType.audio
        ? _audioExtensions.contains(extension)
        : extension == 'mp4' || extension == 'm4v';
    if (!supported) continue;
    if (_archiveText(raw['private']).toLowerCase() == 'true' ||
        _archiveText(raw['noindex']).toLowerCase() == 'true') {
      continue;
    }
    final size = _archiveSize(raw['size']);
    final maxSize = mediaType == InternetArchiveMediaType.audio
        ? 500 * 1024 * 1024
        : 4 * 1024 * 1024 * 1024;
    if (size < 1024 || size > maxSize) continue;
    // Validar ahora evita que una ruta rara interrumpa toda la selección.
    try {
      internetArchiveDownloadUrl(identifier, name);
    } on InternetArchiveDownloadException {
      continue;
    }
    result.add(
      InternetArchiveFile(
        identifier: identifier,
        name: name,
        title: _archiveText(raw['title']),
        creator: _archiveText(raw['creator']),
        artist: _archiveText(raw['artist']),
        format: _archiveText(raw['format']),
        source: _archiveText(raw['source']),
        sizeBytes: size,
      ),
    );
  }
  return result;
}

bool _containsPhrase(String text, String phrase) {
  if (phrase.isEmpty) return false;
  return text == phrase ||
      text.startsWith('$phrase ') ||
      text.endsWith(' $phrase') ||
      text.contains(' $phrase ');
}

int _formatPreference(InternetArchiveFile file) {
  switch (file.extension) {
    case 'mp3':
      return 90;
    case 'm4a':
      return 80;
    case 'ogg':
    case 'opus':
      return 70;
    case 'flac':
      return 60;
    case 'mp4':
    case 'm4v':
      return 90;
    default:
      return 40;
  }
}

List<String> _archiveFieldValues(dynamic value) {
  if (value is List) return value.expand(_archiveFieldValues).toList();
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? const [] : [text];
}

/// Devuelve el mejor archivo de UN elemento, o null si no hay evidencia fuerte
/// de que sea la grabación pedida. El artista, cuando se conoce, es obligatorio.
InternetArchiveFile? selectInternetArchiveFile({
  required Map metadataResponse,
  required String title,
  String? artist,
  String? album,
  required InternetArchiveMediaType mediaType,
}) {
  final metadata = metadataResponse['metadata'];
  if (metadata is! Map) return null;
  final expectedMediaType = mediaType == InternetArchiveMediaType.audio
      ? 'audio'
      : 'movies';
  if (_archiveText(metadata['mediatype']) != expectedMediaType) return null;

  final identifier = _archiveText(metadata['identifier']).trim();
  if (identifier.isEmpty) return null;
  final files = parseInternetArchiveFiles(
    identifier,
    metadataResponse,
    mediaType,
  );
  if (files.isEmpty) return null;

  final itemText = normalizeMusicText(
    [
      metadata['title'],
      metadata['creator'],
      metadata['album'],
      identifier,
    ].map(_archiveText).join(' '),
  );
  final itemScore = musicMetadataScore(
    itemText,
    title: title,
    artist: artist,
    album: album,
  );
  final artistPhrase = normalizeMusicText(
    artist
            ?.replaceAll(RegExp(r'\s+-\s+Topic\s*$', caseSensitive: false), '')
            .replaceAll(RegExp(r'\s*VEVO\s*$', caseSensitive: false), '') ??
        '',
  );
  final itemArtistText = normalizeMusicText(
    [metadata['title'], identifier].map(_archiveText).join(' '),
  );
  final itemTitle = normalizeMusicText(_archiveText(metadata['title']));
  final titleVariants = titleTokenVariants(title);
  final exactItemTitle = titleVariants.any(
    (tokens) => tokens.join(' ') == itemTitle,
  );
  final itemContainsTitle = titleVariants.any(
    (tokens) => _containsPhrase(itemTitle, tokens.join(' ')),
  );

  final matches = <InternetArchiveFile>[];
  for (final file in files) {
    final explicitArtists =
        <dynamic>[
          ..._archiveFieldValues(metadata['creator']),
          ..._archiveFieldValues(metadata['artist']),
          ..._archiveFieldValues(file.creator),
          ..._archiveFieldValues(file.artist),
        ].map((value) => normalizeMusicText(_archiveText(value))).where((
          value,
        ) {
          const generic = {
            'various artists',
            'varios artistas',
            'unknown',
            'unknown artist',
            'artista desconocido',
          };
          return value.isNotEmpty && !generic.contains(value);
        }).toList();
    final fallbackArtistText = normalizeMusicText(
      [file.name, itemArtistText].join(' '),
    );
    if (artistPhrase.isNotEmpty &&
        (explicitArtists.isNotEmpty
            ? !explicitArtists.contains(artistPhrase)
            : !_containsPhrase(fallbackArtistText, artistPhrase))) {
      continue;
    }

    // Los metadatos ID3 suelen conservar mejor el título que el nombre físico.
    final matchLabel = [
      file.title,
      file.artist,
      file.creator,
      file.name,
    ].where((part) => part.trim().isNotEmpty).join(' - ');
    final matched = matchTracksToPaths(
      [titleVariants],
      [matchLabel],
    ).isNotEmpty;
    if (!matched && !(files.length == 1 && itemContainsTitle)) continue;

    var score = 1000 + itemScore + _formatPreference(file);
    if (file.source == 'original') score += 20;
    if (exactItemTitle) score += 250;
    matches.add(file.copyWithScore(score));
  }
  matches.sort((a, b) {
    final score = b.matchScore.compareTo(a.matchScore);
    return score != 0 ? score : a.sizeBytes.compareTo(b.sizeBytes);
  });
  return matches.firstOrNull;
}

class InternetArchiveDownloadService {
  final Dio _dio;

  InternetArchiveDownloadService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 120),
              responseType: ResponseType.json,
            ),
          );

  Future<List<InternetArchiveItem>> _search(
    String query,
    CancelToken? cancelToken,
  ) async {
    final response = await _dio.get<String>(
      'https://archive.org/advancedsearch.php',
      queryParameters: {
        'q': query,
        'fl[]': ['identifier', 'title', 'creator', 'album'],
        'rows': 10,
        'page': 1,
        'output': 'json',
      },
      options: Options(responseType: ResponseType.plain),
      cancelToken: cancelToken,
    );
    return parseInternetArchiveSearch(response.data ?? '');
  }

  Future<List<InternetArchiveFile>> findMatches({
    required String title,
    String? artist,
    String? album,
    required InternetArchiveMediaType mediaType,
    CancelToken? cancelToken,
  }) async {
    final matches = <String, InternetArchiveFile>{};
    Object? lastSearchError;
    var hadSuccessfulSearch = false;
    final queries = internetArchiveSearchQueries(
      title,
      artist: artist,
      album: album,
      mediaType: mediaType,
    );
    for (final query in queries) {
      List<InternetArchiveItem> items;
      try {
        items = await _search(query, cancelToken);
        hadSuccessfulSearch = true;
      } catch (e) {
        lastSearchError = e;
        continue;
      }
      for (final item in items.take(8)) {
        try {
          final response = await _dio.get<dynamic>(
            'https://archive.org/metadata/${Uri.encodeComponent(item.identifier)}',
            cancelToken: cancelToken,
          );
          final data = response.data;
          if (data is! Map) continue;
          final match = selectInternetArchiveFile(
            metadataResponse: data,
            title: title,
            artist: artist,
            album: album,
            mediaType: mediaType,
          );
          if (match == null) continue;
          final key = '${match.identifier}/${match.name}';
          final previous = matches[key];
          if (previous == null || match.matchScore > previous.matchScore) {
            matches[key] = match;
          }
        } catch (e) {
          debugPrint('Internet Archive: metadata de ${item.identifier}: $e');
        }
      }
      // Una consulta más amplia solo se hace si la específica no produjo
      // coincidencias validadas; así un álbum no multiplica peticiones inútiles.
      if (matches.isNotEmpty) break;
    }
    if (matches.isEmpty && !hadSuccessfulSearch && lastSearchError != null) {
      throw const InternetArchiveDownloadException(
        'No se pudo consultar Internet Archive. Revisa la conexión e inténtalo de nuevo.',
      );
    }
    final result = matches.values.toList()
      ..sort((a, b) => b.matchScore.compareTo(a.matchScore));
    return result;
  }

  Future<InternetArchiveDownloadedFile> download({
    required String title,
    String? artist,
    String? album,
    required InternetArchiveMediaType mediaType,
    required Directory destinationDirectory,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final candidates = await findMatches(
      title: title,
      artist: artist,
      album: album,
      mediaType: mediaType,
      cancelToken: cancelToken,
    );
    if (candidates.isEmpty) {
      throw InternetArchiveDownloadException(
        'Internet Archive no tiene una coincidencia verificada para "$title".',
      );
    }
    if (!await destinationDirectory.exists()) {
      await destinationDirectory.create(recursive: true);
    }

    Object? lastError;
    for (final candidate in candidates.take(3)) {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final path =
          '${destinationDirectory.path}/ia_${mediaType.name}_$stamp.${candidate.extension}';
      final file = File(path);
      try {
        debugPrint(
          'Internet Archive: descargando ${candidate.identifier}/${candidate.name}',
        );
        await _dio.download(
          candidate.downloadUrl,
          path,
          cancelToken: cancelToken,
          onReceiveProgress: (received, total) {
            onProgress(
              received,
              total > 0
                  ? total
                  : candidate.sizeBytes > 0
                  ? candidate.sizeBytes
                  : 100,
            );
          },
        );
        final actualSize = await file.length();
        if (actualSize < 1024 ||
            (candidate.sizeBytes > 0 && actualSize != candidate.sizeBytes)) {
          throw InternetArchiveDownloadException(
            'El archivo descargado está incompleto (${candidate.name})',
          );
        }
        return InternetArchiveDownloadedFile(
          file: file,
          totalBytes: actualSize,
          source: candidate,
        );
      } catch (e) {
        lastError = e;
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        if (cancelToken?.isCancelled ?? false) rethrow;
        debugPrint('Internet Archive: candidato falló (${candidate.name}): $e');
      }
    }
    throw InternetArchiveDownloadException(
      'Se encontró "$title" en Internet Archive, pero la descarga directa falló: '
      '$lastError',
    );
  }
}
