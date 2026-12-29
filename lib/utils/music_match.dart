// Comparación de títulos y artistas para reconocer una canción por su nombre.

/// Normaliza títulos y nombres de archivo sin limitar la coincidencia a ASCII
/// o japonés. Conserva letras y números Unicode y unifica los acentos Latinos
/// más habituales para que "Canción" coincida con "Cancion".
String normalizeMusicText(String value) {
  var text = value.toLowerCase();
  const folded = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ç': 'c',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'æ': 'ae',
    'œ': 'oe',
    'ß': 'ss',
    'đ': 'd',
    'ð': 'd',
    'þ': 'th',
    'ł': 'l',
  };
  for (final entry in folded.entries) {
    text = text.replaceAll(entry.key, entry.value);
  }
  return text
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  var name = parts.isNotEmpty ? parts.last : path;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  return name;
}

final RegExp _noiseBlock = RegExp(
  r'\s*[\(\[][^\)\]]*(official|video|audio|lyrics?|letra|visuali[sz]er|'
  r'feat\.?|featuring|remaster(?:ed)?|en vivo|live version)[^\)\]]*[\)\]]',
  caseSensitive: false,
);

/// Genera variantes razonables de un título: completo, sin rótulos añadidos
/// por YouTube y, cuando existe, sus partes "original - romanización".
List<List<String>> titleTokenVariants(String title) {
  final cleanedTitle = title.replaceAll(_noiseBlock, ' ');
  final candidates = <String>[
    cleanedTitle,
    title,
    ...cleanedTitle.split(RegExp(r'\s+[-–—]\s+')),
    ...title.split(RegExp(r'\s+[-–—]\s+')),
  ];
  final result = <List<String>>[];
  final seen = <String>{};
  for (final candidate in candidates) {
    final tokens = normalizeMusicText(
      candidate,
    ).split(' ').where((token) => token.isNotEmpty).toList();
    if (tokens.isEmpty || !seen.add(tokens.join(' '))) continue;
    result.add(tokens);
  }
  return result;
}

int? _trackNumber(String path) {
  final name = _baseName(path);
  final match = RegExp(
    r'^\s*(?:(?:cd|disc|disk)\s*\d{1,2}[\s.\-_]*)?(\d{1,3})(?:[\s.\-_]+|$)',
    caseSensitive: false,
  ).firstMatch(name);
  return int.tryParse(match?.group(1) ?? '');
}

int _matchScore(
  int trackIndex,
  int trackCount,
  List<List<String>> variants,
  String path,
) {
  final fileName = normalizeMusicText(_baseName(path));
  if (fileName.isEmpty) return 0;

  var best = 0;
  for (final tokens in variants) {
    if (tokens.isEmpty) continue;
    final hits = tokens.where(fileName.contains).length;
    var score = hits * 1000 ~/ tokens.length;
    final phrase = tokens.join(' ');
    if (fileName == phrase) {
      score += 250;
    } else if (fileName.contains(phrase)) {
      score += 100;
    }
    if (score > best) best = score;
  }

  final number = _trackNumber(path);
  if (number != null && number >= 1 && number <= trackCount) {
    best += number == trackIndex + 1 ? 100 : -125;
  }
  return best;
}

/// Empareja cada pista con un solo archivo. Selecciona globalmente la mejor
/// pareja disponible en cada paso para evitar que una canción con un título
/// genérico ocupe el archivo correcto de otra.
Map<int, String> matchTracksToPaths(
  List<List<List<String>>> tracksVariants,
  List<String> relPaths,
) {
  final unmatchedTracks = List.generate(
    tracksVariants.length,
    (i) => i,
  ).toSet();
  final unusedPaths = relPaths.toSet();
  final result = <int, String>{};

  while (unmatchedTracks.isNotEmpty && unusedPaths.isNotEmpty) {
    var bestTrack = -1;
    String? bestPath;
    var bestScore = 649;
    for (final trackIndex in unmatchedTracks) {
      for (final path in unusedPaths) {
        final score = _matchScore(
          trackIndex,
          tracksVariants.length,
          tracksVariants[trackIndex],
          path,
        );
        if (score > bestScore) {
          bestScore = score;
          bestTrack = trackIndex;
          bestPath = path;
        }
      }
    }
    if (bestTrack < 0 || bestPath == null) break;
    result[bestTrack] = bestPath;
    unmatchedTracks.remove(bestTrack);
    unusedPaths.remove(bestPath);
  }
  return result;
}

String _cleanArtist(String artist) => artist
    .replaceAll(RegExp(r'\s+-\s+Topic\s*$', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s*VEVO\s*$', caseSensitive: false), '')
    .trim();

bool _containsNormalizedPhrase(String text, String phrase) {
  if (phrase.isEmpty) return false;
  return text == phrase ||
      text.startsWith('$phrase ') ||
      text.endsWith(' $phrase') ||
      text.contains(' $phrase ');
}

int _titleScore(String name, String title) {
  const stopWords = {
    'a',
    'an',
    'and',
    'as',
    'at',
    'by',
    'de',
    'del',
    'el',
    'en',
    'for',
    'in',
    'la',
    'las',
    'lo',
    'los',
    'of',
    'on',
    'or',
    'the',
    'to',
    'un',
    'una',
    'y',
  };
  final nameTokens = normalizeMusicText(
    name,
  ).split(' ').where((token) => token.isNotEmpty).toSet();
  for (final tokens in titleTokenVariants(title).take(3)) {
    if (tokens.isEmpty) continue;
    final significant = tokens
        .where((token) => !stopWords.contains(token))
        .toList();
    final required = significant.isEmpty ? tokens : significant;
    final hits = required.where(nameTokens.contains).length;
    if (hits == required.length ||
        (required.length >= 4 && hits + 1 == required.length)) {
      return 500;
    }
  }
  return 0;
}

/// Puntúa solo relaciones fuertes con la música pedida. En particular, el
/// artista debe aparecer como frase completa: "Milo j" no coincide con "Milo
/// Greene" ni con "Milo Goes To College". Un cero permite descartar el
/// candidato antes de gastar tiempo obteniendo sus metadatos.
int musicMetadataScore(
  String name, {
  required String title,
  String? artist,
  String? album,
}) {
  final normalizedName = normalizeMusicText(name);
  var score = _titleScore(name, title);

  final albumClean = normalizeMusicText(album ?? '');
  if (_containsNormalizedPhrase(normalizedName, albumClean)) score += 350;

  final artistClean = normalizeMusicText(
    artist == null ? '' : _cleanArtist(artist),
  );
  if (_containsNormalizedPhrase(normalizedName, artistClean)) score += 300;
  return score;
}
