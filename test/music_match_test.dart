import 'package:flutter_test/flutter_test.dart';
import 'package:screen_recorder/utils/music_match.dart';

void main() {
  group('normalización de títulos', () {
    test('unifica acentos y conserva alfabetos no latinos', () {
      expect(
        normalizeMusicText('  Canción del Corazón! '),
        'cancion del corazon',
      );
      expect(normalizeMusicText('Милая песня'), 'милая песня');
      expect(normalizeMusicText('사랑 노래'), '사랑 노래');
      expect(
        normalizeMusicText('日本語 - Romanización'),
        '日本語 romanizacion',
      );
    });

    test('genera una variante sin rótulos de YouTube', () {
      final variants = titleTokenVariants(
        'Canción del Corazón (Official Video)',
      );
      expect(variants.first, ['cancion', 'del', 'corazon']);
    });

    test('mantiene variantes original y romanizada', () {
      final variants = titleTokenVariants('日本語 - Romanización');
      expect(
        variants.map((variant) => variant.join(' ')),
        containsAll(['日本語', 'romanizacion']),
      );
    });
  });

  group('emparejamiento de archivos', () {
    test('encuentra una canción aunque el archivo no tenga acentos', () {
      final match = matchTracksToPaths(
        [titleTokenVariants('Canción del Corazón')],
        ['Artista/03 - Cancion del Corazon.mp3'],
      );
      expect(match[0], 'Artista/03 - Cancion del Corazon.mp3');
    });

    test('empareja un álbum completo respetando el número de pista', () {
      final titles = ['Intro', 'Canción del Corazón', 'Mi Vida'];
      final variants = titles.map(titleTokenVariants).toList();
      final paths = [
        'Album/03 - Mi Vida.flac',
        'Album/01 - Intro.flac',
        'Album/02 - Cancion del Corazon.flac',
      ];
      final match = matchTracksToPaths(variants, paths);
      expect(match.length, 3);
      expect(match[0], paths[1]);
      expect(match[1], paths[2]);
      expect(match[2], paths[0]);
    });

    test('no reutiliza un mismo archivo para dos canciones', () {
      final variants = [
        titleTokenVariants('Mi Vida'),
        titleTokenVariants('Vida'),
      ];
      final match = matchTracksToPaths(variants, [
        '01 - Mi Vida.mp3',
        '02 - Vida.mp3',
      ]);
      expect(match.length, 2);
      expect(match.values.toSet().length, 2);
    });
  });

  group('relevancia de resultados', () {
    test('no confunde a Milo j con otros artistas llamados Milo', () {
      int score(String name) => musicMetadataScore(
        name,
        title: 'ANTES DE LOS 20',
        artist: 'Milo j',
      );

      expect(score('Milo Greene - Never Ender EP [2017-EP]'), 0);
      expect(score('Descendents - Milo Goes To College'), 0);
      expect(score('Milo - A Toothpaste Suburb - 2014'), 0);
      expect(score('Alejo ANTES DE 2024 Mp3 320kbps PMEDIA'), 0);
      expect(
        score('Milo J - La Vida Era Más Corta (2025) [MP3 320]'),
        greaterThanOrEqualTo(300),
      );
    });

    test('mantiene álbumes del artista y coincidencias de título', () {
      expect(
        musicMetadataScore(
          'Milo J - La Vida Era Más Corta',
          title: 'Niño',
          artist: 'Milo j',
        ),
        greaterThan(0),
      );
      expect(
        musicMetadataScore(
          'Varios - Antes de los 20.mp3',
          title: 'ANTES DE LOS 20',
          artist: 'Milo j',
        ),
        greaterThanOrEqualTo(500),
      );
    });
  });
}
