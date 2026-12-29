// Orden alfabético de títulos en español: "Ángel" va con la A y "¿Qué?" con la
// Q. Lo que no empieza con letra latina (números, japonés...) va al final, en
// el mismo grupo '#' del índice lateral.

const Map<String, String> _accents = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a', 'ā': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e', 'ē': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i', 'ī': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o', 'ō': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ū': 'u',
  'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
};

final RegExp _accentPattern = RegExp('[${_accents.keys.join()}]');
final RegExp _leadingSigns = RegExp(r'''^[\s¿¡"'“”‘’«»(\[{.,\-_*]+''');
final RegExp _startsWithLetter = RegExp(r'^[a-z]');

/// Minúsculas y sin acentos, para buscar y ordenar.
String foldText(String text) =>
    text.toLowerCase().replaceAllMapped(_accentPattern, (m) => _accents[m[0]]!);

/// Clave para ordenar: '0…' si empieza con letra, '1…' para el grupo '#'.
String titleSortKey(String title) {
  final folded = foldText(title);
  final stripped = folded.replaceFirst(_leadingSigns, '');
  final base = stripped.isEmpty ? folded : stripped;
  return _startsWithLetter.hasMatch(base) ? '0$base' : '1$base';
}

/// Letra del índice lateral (A-Z o '#') a partir de [titleSortKey].
String indexLetter(String sortKey) =>
    sortKey.startsWith('0') ? sortKey[1].toUpperCase() : '#';
