import 'package:flutter_test/flutter_test.dart';
import 'package:screen_recorder/services/internet_archive_download_service.dart';

void main() {
  group('consultas de Internet Archive', () {
    test('prioriza título y artista, y separa audio de video', () {
      final audio = internetArchiveSearchQueries(
        'Canción del Corazón',
        artist: 'Artista - Topic',
        album: 'Mi Álbum',
        mediaType: InternetArchiveMediaType.audio,
      );
      final video = internetArchiveSearchQueries(
        'Canción del Corazón',
        artist: 'Artista',
        mediaType: InternetArchiveMediaType.video,
      );

      expect(
        audio.first,
        '"Canción del Corazón" AND "Artista" AND mediatype:audio',
      );
      expect(audio, contains('"Canción del Corazón" AND mediatype:audio'));
      expect(audio, contains('"Mi Álbum" AND "Artista" AND mediatype:audio'));
      expect(video.first, endsWith('mediatype:movies'));
    });

    test('neutraliza comillas para no romper la consulta', () {
      final query = internetArchiveSearchQueries(
        'Say "Hello"',
        mediaType: InternetArchiveMediaType.audio,
      ).single;
      expect(query, '"Say  Hello" AND mediatype:audio');
    });
  });

  group('URL directa de Internet Archive', () {
    test('codifica cada segmento y conserva subcarpetas', () {
      expect(
        internetArchiveDownloadUrl('item id', 'Artist & Live/01 Song #1.mp3'),
        'https://archive.org/download/item%20id/'
        'Artist%20%26%20Live/01%20Song%20%231.mp3',
      );
    });

    test('rechaza rutas que salen del elemento', () {
      expect(
        () => internetArchiveDownloadUrl('item', '../secreto.mp3'),
        throwsA(isA<InternetArchiveDownloadException>()),
      );
      expect(
        () => internetArchiveDownloadUrl('item', '/absoluto.mp3'),
        throwsA(isA<InternetArchiveDownloadException>()),
      );
    });
  });

  group('metadatos y archivos', () {
    test('interpreta identificadores y campos con listas', () {
      final items = parseInternetArchiveSearch('''
        {"response":{"docs":[
          {"identifier":"album-01","title":"Álbum","creator":["Uno","Dos"]},
          {"identifier":"album-01","title":"Duplicado"},
          {"title":"Sin identificador"}
        ]}}
      ''');
      expect(items, hasLength(1));
      expect(items.single.identifier, 'album-01');
      expect(items.single.creator, 'Uno Dos');
      expect(parseInternetArchiveSearch('no json'), isEmpty);
    });

    test('acepta audio real y excluye imágenes, ZIP y torrents', () {
      final files = parseInternetArchiveFiles('album', {
        'files': [
          {'name': '01 - Tema.mp3', 'size': '5000000'},
          {'name': '01 - Tema.flac', 'size': 15000000},
          {'name': 'album_mp3.zip', 'size': 20000000},
          {'name': 'portada.jpg', 'size': 100000},
          {'name': 'album_archive.torrent', 'size': 10000},
        ],
      }, InternetArchiveMediaType.audio);
      expect(files.map((file) => file.extension), ['mp3', 'flac']);
    });
  });

  group('coincidencia estricta', () {
    Map<String, Object> audioMetadata({
      String creator = 'Artista',
      String fileArtist = 'Artista',
      String fileName = '01 - Cancion del Corazon.mp3',
      String fileTitle = '',
      int size = 5000000,
    }) => {
      'metadata': {
        'identifier': 'artista-mi-album',
        'mediatype': 'audio',
        'title': 'Mi Álbum',
        'creator': creator,
        'album': 'Mi Álbum',
      },
      'files': [
        {
          'name': fileName,
          'title': fileTitle,
          'artist': fileArtist,
          'format': 'VBR MP3',
          'source': 'original',
          'size': size,
        },
      ],
    };

    test('encuentra la pista aunque el nombre no tenga acentos', () {
      final match = selectInternetArchiveFile(
        metadataResponse: audioMetadata(),
        title: 'Canción del Corazón (Official Video)',
        artist: 'Artista',
        album: 'Mi Álbum',
        mediaType: InternetArchiveMediaType.audio,
      );
      expect(match, isNotNull);
      expect(match!.name, '01 - Cancion del Corazon.mp3');
      expect(match.sizeBytes, 5000000);
    });

    test('usa el título ID3 cuando el nombre físico es críptico', () {
      final match = selectInternetArchiveFile(
        metadataResponse: audioMetadata(
          fileName: 'track01.mp3',
          fileTitle: 'Canción del Corazón',
        ),
        title: 'Canción del Corazón',
        artist: 'Artista',
        mediaType: InternetArchiveMediaType.audio,
      );
      expect(match, isNotNull);
    });

    test('rechaza otro artista aunque el título coincida', () {
      final match = selectInternetArchiveFile(
        metadataResponse: audioMetadata(
          creator: 'Otro Artista',
          fileArtist: 'Otro Artista',
        ),
        title: 'Canción del Corazón',
        artist: 'Artista',
        mediaType: InternetArchiveMediaType.audio,
      );
      expect(match, isNull);
    });

    test('rechaza una pista distinta y archivos incompletos', () {
      expect(
        selectInternetArchiveFile(
          metadataResponse: audioMetadata(fileName: '01 - Otra Cancion.mp3'),
          title: 'Canción del Corazón',
          artist: 'Artista',
          mediaType: InternetArchiveMediaType.audio,
        ),
        isNull,
      );
      expect(
        selectInternetArchiveFile(
          metadataResponse: audioMetadata(size: 200),
          title: 'Canción del Corazón',
          artist: 'Artista',
          mediaType: InternetArchiveMediaType.audio,
        ),
        isNull,
      );
    });

    test('video admite MP4 pero no renombra un MKV como MP4', () {
      Map<String, Object> metadata(String name) => {
        'metadata': {
          'identifier': 'artista-video',
          'mediatype': 'movies',
          'title': 'Artista - Canción del Corazón',
          'creator': 'Artista',
        },
        'files': [
          {'name': name, 'size': 20000000, 'format': 'MPEG4'},
        ],
      };
      expect(
        selectInternetArchiveFile(
          metadataResponse: metadata('video.mp4'),
          title: 'Canción del Corazón',
          artist: 'Artista',
          mediaType: InternetArchiveMediaType.video,
        ),
        isNotNull,
      );
      expect(
        selectInternetArchiveFile(
          metadataResponse: metadata('video.mkv'),
          title: 'Canción del Corazón',
          artist: 'Artista',
          mediaType: InternetArchiveMediaType.video,
        ),
        isNull,
      );
    });
  });
}
