import 'package:dart_ytmusic_api/dart_ytmusic_api.dart' as ytmusic;
import 'package:dart_ytmusic_api/utils/traverse.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class AlbumItem {
  final String id; // browseId de YTMusic (MPREb_...) o UUID de MusicBrainz
  final String? playlistId; // OLAK5uy_... en YTMusic
  final String title;
  final String? artist;
  final String? releaseDate;
  final String? artworkUrl;
  final bool isFromYtMusic;

  const AlbumItem({
    required this.id,
    this.playlistId,
    required this.title,
    this.artist,
    this.releaseDate,
    this.artworkUrl,
    this.isFromYtMusic = true,
  });
}

class AlbumTrackItem {
  final String? videoId; // directo en YTMusic; null si viene de respaldo MusicBrainz
  final String title;
  final String artist;
  final Duration? duration;
  final String? artworkUrl;

  const AlbumTrackItem({
    this.videoId,
    required this.title,
    required this.artist,
    this.duration,
    this.artworkUrl,
  });
}

class MusicBrainzService {
  final ytmusic.YTMusic _ytm = ytmusic.YTMusic();
  bool _ytmInitialized = false;

  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: 'https://musicbrainz.org/ws/2',
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 25),
      headers: {
        'User-Agent': 'AetherMusicPlayer/1.2.0 (https://github.com/NekoCoder-en)',
        'Accept': 'application/json',
      },
    ),
  );

  Future<void> _ensureYtm() async {
    if (_ytmInitialized) return;
    await _ytm.initialize();
    _ytmInitialized = true;
  }

  String? _upgradeThumbUrl(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return raw.replaceFirst(RegExp(r'=w\d+-h\d+.*'), '=w1080-h1080');
  }

  int? _parseDurationSeconds(String? text) {
    if (text == null || !RegExp(r'^\d+:\d{2}(:\d{2})?$').hasMatch(text.trim())) {
      return null;
    }
    final parts = text.trim().split(':').map(int.parse).toList();
    if (parts.length == 2) return parts[0] * 60 + parts[1];
    if (parts.length == 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    return null;
  }

  /// Busca álbumes usando YouTube Music (con portadas HD, artista por nombre o
  /// título de álbum y IDs directos) y usa MusicBrainz como respaldo.
  Future<List<AlbumItem>> searchAlbums(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      await _ensureYtm();
      final searchData = await _ytm.constructRequest(
        'search',
        body: {
          'query': trimmed,
          'params': 'Eg-KAQwIABAAGAEgACgAMABqChAEEAMQCRAFEAo%3D',
        },
      );

      final rawItems =
          traverseList(searchData, ['musicResponsiveListItemRenderer']);
      final List<AlbumItem> parsed = [];
      final Set<String> seenIds = {};

      for (final item in rawItems) {
        try {
          final browseIds =
              traverseList(item, ['browseId']).whereType<String>().toList();
          // El browseId del álbum empieza por MPREb_ (los de artista empiezan por UC).
          final albumId = browseIds.firstWhere(
            (b) => b.startsWith('MPRE'),
            orElse: () => browseIds.isNotEmpty ? browseIds.last : '',
          );
          if (albumId.isEmpty || !seenIds.add(albumId)) continue;

          final columns = traverseList(item, ['flexColumns', 'runs'])
              .expand((e) => e is List ? e : [e])
              .toList();
          if (columns.isEmpty) continue;

          final title = traverseString(columns.first, ['text'])?.trim() ?? '';
          if (title.isEmpty) continue;

          // Buscar run de artista (con browseId UC...) o caer al texto intermedio.
          String? artistName;
          for (final col in columns.skip(1)) {
            final bId = traverseString(col, ['browseId']) ?? '';
            if (bId.startsWith('UC')) {
              artistName = traverseString(col, ['text'])?.trim();
              break;
            }
          }
          if (artistName == null || artistName.isEmpty) {
            for (final col in columns.skip(1)) {
              final txt = traverseString(col, ['text'])?.trim() ?? '';
              if (txt.isEmpty ||
                  txt == '•' ||
                  txt == 'Album' ||
                  txt == 'Álbum' ||
                  txt == 'EP' ||
                  txt == 'Single' ||
                  txt == 'Sencillo' ||
                  RegExp(r'^\d{4}$').hasMatch(txt)) {
                continue;
              }
              artistName = txt;
              break;
            }
          }

          String? year;
          for (final col in columns.reversed) {
            final txt = traverseString(col, ['text'])?.trim() ?? '';
            if (RegExp(r'^\d{4}$').hasMatch(txt)) {
              year = txt;
              break;
            }
          }

          final playlistId =
              traverseString(item, ['overlay', 'playlistId']) ??
                  traverseString(item, ['thumbnailOverlay', 'playlistId']);

          final thumbs = traverseList(item, ['thumbnails']);
          String? thumbUrl;
          if (thumbs.isNotEmpty) {
            final lastThumb = thumbs.last;
            if (lastThumb is Map && lastThumb['url'] is String) {
              thumbUrl = _upgradeThumbUrl(lastThumb['url'] as String);
            }
          }

          parsed.add(
            AlbumItem(
              id: albumId,
              playlistId: playlistId,
              title: title,
              artist: artistName ?? 'Varios Artistas',
              releaseDate: year,
              artworkUrl: thumbUrl,
              isFromYtMusic: true,
            ),
          );
        } catch (e) {
          debugPrint('Error parseando álbum individual YTM: $e');
        }
      }

      if (parsed.isNotEmpty) return parsed;
    } catch (e) {
      debugPrint('Error buscando álbumes en YTMusic, usando respaldo MusicBrainz: $e');
    }

    return _searchMusicBrainzFallback(trimmed);
  }

  Future<List<AlbumItem>> _searchMusicBrainzFallback(String query) async {
    try {
      final safeQuery = query.replaceAll('"', '').trim();
      final response = await _dio.get(
        '/release-group',
        queryParameters: {
          'query':
              'release-group:"$safeQuery" OR artist:"$safeQuery" OR release:"$safeQuery"',
          'fmt': 'json',
          'limit': 20,
        },
      );

      final List groups = (response.data['release-groups'] as List?) ?? [];
      return groups.map((g) {
        String? artistName;
        if (g['artist-credit'] is List && (g['artist-credit'] as List).isNotEmpty) {
          artistName = g['artist-credit'][0]['name']?.toString();
        }
        final id = g['id'].toString();
        final rawDate = g['first-release-date']?.toString();
        final year = (rawDate != null && rawDate.length >= 4)
            ? rawDate.substring(0, 4)
            : rawDate;
        return AlbumItem(
          id: id,
          title: g['title']?.toString() ?? 'Álbum',
          artist: artistName ?? 'Varios Artistas',
          releaseDate: year,
          artworkUrl: 'https://coverartarchive.org/release-group/$id/front-500',
          isFromYtMusic: false,
        );
      }).toList();
    } catch (e) {
      debugPrint('MusicBrainz Search Error: $e');
      return const [];
    }
  }

  /// Obtiene todas las pistas del álbum en su orden oficial, con `videoId`
  /// directo para reproducir vista previa o descargar al instante.
  Future<List<AlbumTrackItem>> getAlbumTracks(AlbumItem album) async {
    if (album.isFromYtMusic) {
      try {
        await _ensureYtm();
        final data = await _ytm.constructRequest(
          'browse',
          body: {'browseId': album.id},
        );

        String? coverUrl = album.artworkUrl;
        final bgThumbs = traverseList(data, ['background', 'thumbnails']);
        if (bgThumbs.isNotEmpty && bgThumbs.last is Map) {
          coverUrl =
              _upgradeThumbUrl((bgThumbs.last as Map)['url']?.toString()) ??
                  coverUrl;
        }

        final items = traverseList(data, ['musicResponsiveListItemRenderer']);
        final List<AlbumTrackItem> tracks = [];

        for (final item in items) {
          try {
            final videoId =
                traverseString(item, ['watchEndpoint', 'videoId']) ??
                    traverseString(item, ['playlistItemData', 'videoId']) ??
                    '';
            final flexRuns = traverseList(item, ['flexColumns', 'runs'])
                .expand((e) => e is List ? e : [e])
                .toList();
            if (flexRuns.isEmpty) continue;

            // El primer run con watchEndpoint o primer texto es el título.
            String title = '';
            for (final r in flexRuns) {
              if (traverseString(r, ['watchEndpoint', 'videoId']) != null) {
                title = traverseString(r, ['text'])?.trim() ?? '';
                if (title.isNotEmpty) break;
              }
            }
            if (title.isEmpty) {
              title = traverseString(flexRuns.first, ['text'])?.trim() ?? '';
            }
            if (title.isEmpty) continue;

            // Artista individual de la pista (por si es colaboración/compilado).
            String? trackArtist;
            for (final r in flexRuns.skip(1)) {
              final bId = traverseString(r, ['browseId']) ?? '';
              if (bId.startsWith('UC')) {
                trackArtist = traverseString(r, ['text'])?.trim();
                break;
              }
            }

            // Duración desde fixedColumns o flexColumns.
            int? durSec;
            final fixedRuns = traverseList(item, ['fixedColumns', 'runs'])
                .expand((e) => e is List ? e : [e]);
            for (final r in [...fixedRuns, ...flexRuns]) {
              final txt = traverseString(r, ['text'])?.trim();
              final parsedDur = _parseDurationSeconds(txt);
              if (parsedDur != null) {
                durSec = parsedDur;
                break;
              }
            }

            tracks.add(
              AlbumTrackItem(
                videoId: videoId.isNotEmpty ? videoId : null,
                title: title,
                artist: (trackArtist != null && trackArtist.isNotEmpty)
                    ? trackArtist
                    : (album.artist ?? 'Unknown Artist'),
                duration: durSec != null ? Duration(seconds: durSec) : null,
                artworkUrl: coverUrl,
              ),
            );
          } catch (e) {
            debugPrint('Error parseando pista del álbum: $e');
          }
        }

        if (tracks.isNotEmpty) return tracks;

        // Respaldo por playlistId (OLAK5uy_...) si el browse del álbum cambió.
        if (album.playlistId != null && album.playlistId!.isNotEmpty) {
          final plVideos = await _ytm.getPlaylistVideos('VL${album.playlistId!}');
          if (plVideos.isNotEmpty) {
            return plVideos
                .map(
                  (v) => AlbumTrackItem(
                    videoId: v.videoId.isNotEmpty ? v.videoId : null,
                    title: v.name,
                    artist: v.artist.name.isNotEmpty
                        ? v.artist.name
                        : (album.artist ?? 'Unknown Artist'),
                    duration: v.duration != null
                        ? Duration(seconds: v.duration!)
                        : null,
                    artworkUrl: coverUrl,
                  ),
                )
                .toList();
          }
        }
      } catch (e) {
        debugPrint('Error obteniendo pistas del álbum en YTMusic: $e');
      }
      // El id es de YouTube Music: MusicBrainz no lo reconocería.
      return const [];
    }

    return _getMusicBrainzTracksFallback(
      album.id,
      album.artist ?? 'Unknown Artist',
      album.artworkUrl,
    );
  }

  Future<List<AlbumTrackItem>> _getMusicBrainzTracksFallback(
    String releaseGroupId,
    String albumArtist,
    String? artworkUrl,
  ) async {
    try {
      final releaseResponse = await _dio.get(
        '/release-group/$releaseGroupId',
        queryParameters: {'inc': 'releases', 'fmt': 'json'},
      );

      final releases = releaseResponse.data['releases'] as List?;
      if (releases == null || releases.isEmpty) return const [];

      final mainReleaseId = releases.first['id'];
      final tracksResponse = await _dio.get(
        '/release/$mainReleaseId',
        queryParameters: {'inc': 'recordings', 'fmt': 'json'},
      );

      final media = tracksResponse.data['media'] as List?;
      if (media == null || media.isEmpty) return const [];

      final List<AlbumTrackItem> allTracks = [];
      for (final disc in media) {
        final tracks = (disc['tracks'] as List?) ?? const [];
        for (final t in tracks) {
          final recording = t['recording'];
          if (recording == null) continue;
          final durMs = recording['length'] as int?;
          allTracks.add(
            AlbumTrackItem(
              title: recording['title']?.toString() ?? 'Pista',
              artist: albumArtist,
              duration:
                  durMs != null ? Duration(milliseconds: durMs) : null,
              artworkUrl: artworkUrl,
            ),
          );
        }
      }
      return allTracks;
    } catch (e) {
      debugPrint('MusicBrainz Tracks Error: $e');
      return const [];
    }
  }
}
