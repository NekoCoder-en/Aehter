import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:flutter/material.dart';
import 'package:screen_recorder/services/aether_channel.dart';
import 'package:screen_recorder/services/equalizer_service.dart';
import 'package:screen_recorder/services/yt_music_client.dart';
import 'package:screen_recorder/utils/audio_tag_utils.dart';
import 'package:screen_recorder/utils/title_sort.dart';
import 'package:dio/dio.dart' as dio_pkg;
import 'dart:typed_data';

class AudioManager extends ChangeNotifier {
  static final AudioManager _instance = AudioManager._internal();
  factory AudioManager() => _instance;

  final AudioPlayer audioPlayer = AudioPlayer();
  final OnAudioQuery audioQuery = OnAudioQuery();
  ConcatenatingAudioSource _playlist = ConcatenatingAudioSource(children: []);

  AudioManager._internal() {
    EqualizerService.instance.attach(audioPlayer);
    audioPlayer.currentIndexStream.listen((index) {
      // Mientras se reproduce una vista previa externa (ej. Explorar), el
      // audioPlayer no está usando _playlist, así que hay que ignorar estos
      // eventos para no pisar currentIndex/"last_song_path" con basura.
      if (_isPreviewingExternal) return;

      if (index != null && index >= 0 && index < queue.length) {
        currentIndex = index;
        final songPath = queue[currentIndex].data;

        // Save last played song
        SharedPreferences.getInstance().then((prefs) {
          prefs.setString('last_song_path', songPath);
        });

        notifyListeners();
      }
    });
  }

  List<SongModel> songs = [];
  List<SongModel> queue = [];
  Map<String, Map<String, dynamic>> simulatedMetadata = {};
  List<String> hiddenSongs = [];
  // Canciones eliminadas por el usuario: se excluyen igual que las ocultas,
  // pero en una lista separada para que NO aparezcan en "Canciones ocultas".
  List<String> deletedSongs = [];
  int currentIndex = -1;
  bool isLoadingSongs = false;
  bool hasLoadedSongs = false;
  bool isSyncingCovers = false;

  /// Sube cada vez que cambian las canciones o sus títulos/portadas. Inicio la
  /// usa para no rehacer la lista con los demás avisos del reproductor.
  int get libraryVersion => _libraryVersion;
  int _libraryVersion = 0;

  void _notifyLibraryChanged() {
    _libraryVersion++;
    notifyListeners();
  }

  // just_audio_background solo permite UNA instancia de AudioPlayer en toda
  // la app, así que la vista previa de Explorar tiene que reusar este mismo
  // reproductor en vez de crear uno propio. Estos campos guardan lo que
  // estaba sonando antes para poder restaurarlo al terminar la vista previa.
  bool _isPreviewingExternal = false;
  bool _previewWasPlaying = false;
  Duration? _previewSavedPosition;

  bool get isPreviewingExternal => _isPreviewingExternal;

  SongModel? get currentSong => currentIndex >= 0 && currentIndex < queue.length
      ? queue[currentIndex]
      : null;

  static const List<String> _unknownArtistValues = [
    'unknown artist',
    'artista desconocido',
    '<unknown>',
    'desconocido',
    'unknown',
    'n/a',
  ];

  bool _isUnknownArtist(String? a) {
    if (a == null) return true;
    final normalized = a.trim().toLowerCase();
    return normalized.isEmpty || _unknownArtistValues.contains(normalized);
  }

  // Marcas de audios que no son música: notas de voz de WhatsApp y descargas
  // de TikTok (ssstik/snaptik ponen su dominio como artista o en el nombre).
  static const List<String> _junkMarkers = [
    'AUD-',
    'PTT-',
    '-WA',
    'SSSTIK',
    'SNAPTIK',
  ];

  // Títulos autogenerados: solo dígitos/separadores (timestamps como
  // "1784011640733" o "20231015_123456") o hashes hex largos
  // ("8fe98d9279c3539ed545de529..."). Títulos reales con números, como
  // "7 rings", no coinciden porque llevan letras.
  static final RegExp _numericNamePattern = RegExp(r'^[\d\s_\-.]{8,}$');
  static final RegExp _hashNamePattern = RegExp(r'[0-9a-f]{16,}', caseSensitive: false);

  bool _isJunkAudio(SongModel song) {
    final title = song.title.trim();
    final fileName = song.data.split('/').last.toUpperCase();
    final artist = (song.artist ?? '').toUpperCase();
    final upperTitle = title.toUpperCase();

    for (final marker in _junkMarkers) {
      if (upperTitle.contains(marker) || fileName.contains(marker) || artist.contains(marker)) {
        return true;
      }
    }

    if (_numericNamePattern.hasMatch(title)) return true;
    final hashMatch = _hashNamePattern.firstMatch(title);
    // Exigir al menos un dígito evita descartar palabras raras hechas solo de a-f.
    if (hashMatch != null && hashMatch.group(0)!.contains(RegExp(r'\d'))) return true;

    return false;
  }

  /// Deduce artista y título del nombre de archivo ("Artista - Título.mp3").
  ({String artist, String title}) _parseFileName(String path) {
    final filename = path.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    for (final separator in [' - ', '-', '_']) {
      if (filename.contains(separator)) {
        final parts = filename.split(separator);
        return (artist: parts[0].trim(), title: parts.sublist(1).join(separator).trim());
      }
    }
    return (artist: 'Unknown Artist', title: filename);
  }

  /// Antes, un fallo de red contaba como "ya buscada" y esas canciones se
  /// quedaban sin datos para siempre. Las vuelve a buscar una sola vez.
  Future<void> _retryUnknownSongsOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('cover_retry_v2_done') ?? false) return;
    for (final meta in simulatedMetadata.values) {
      if (meta['artworkUrl'] == null || _isUnknownArtist(meta['artist'] as String?)) meta.remove('coverSearched');
    }
    await prefs.setBool('cover_retry_v2_done', true);
  }

  /// Versiones anteriores de "Actualizar portadas" tomaban el primer resultado
  /// de YouTube Music aunque fuera de otro artista (p. ej. el "Feel Me" de
  /// Trueno quedó como el de Sech) y lo escribían en el registro y en el ID3.
  /// Esto deshace ese daño una sola vez: si una canción tiene portada
  /// sincronizada y su artista no aparece en el nombre del archivo, se vuelve
  /// a lo que dice el nombre del archivo y se quita la portada equivocada.
  /// Las descargas de la app (AppRec) se excluyen: ahí el artista viene de
  /// YouTube y el archivo solo lleva el título.
  Future<void> _repairMismatchedMetadataOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('metadata_repair_v1_done') ?? false) return;

    final docDir = await getApplicationDocumentsDirectory();
    final coversPath = '${docDir.path}/covers/';
    int repaired = 0;

    for (final song in songs) {
      if (song.data.contains('/AppRec/')) continue;
      final meta = simulatedMetadata[song.data];
      final artworkUrl = meta?['artworkUrl']?.toString() ?? '';
      final artist = meta?['artist'] as String?;
      if (meta == null || !artworkUrl.startsWith('file://$coversPath') || _isUnknownArtist(artist)) continue;

      final fileInfo = ' ${_normalizeForMatch(song.data.split('/').last)} ';
      if (fileInfo.contains(' ${_normalizeForMatch(artist!)} ')) continue;

      final parsed = _parseFileName(song.data);
      simulatedMetadata[song.data] = {
        'artist': parsed.artist,
        'title': parsed.title,
        'artworkUrl': null,
      };
      repaired++;

      // Quitar también del ID3 el título/artista/portada ajenos, conservando
      // el resto de campos.
      try {
        await AudioTagUtils.write(
          song.data,
          title: parsed.title,
          artist: _isUnknownArtist(parsed.artist) ? null : parsed.artist,
          covers: [],
        );
        await audioQuery.scanMedia(song.data).timeout(const Duration(seconds: 5));
      } catch (e) {
        print("Error restoring ID3 for ${song.data}: $e");
      }
    }

    if (repaired > 0) {
      // Esas entradas quedan sin 'coverSearched', así que la sincronización
      // automática les vuelve a buscar portada, ya con la búsqueda estricta.
      print("Metadatos restaurados desde el nombre de archivo: $repaired canciones.");
    }
    await prefs.setBool('metadata_repair_v1_done', true);
  }

  /// Lista guardada de la última vez, para mostrarla al instante al abrir.
  Future<File> _songsCacheFile() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/songs_cache.json');

  List<SongModel> _visibleSongs(Iterable<SongModel> all) => all.where((song) {
        if (_isJunkAudio(song)) return false;
        if (hiddenSongs.contains(song.data)) return false;
        if (deletedSongs.contains(song.data)) return false;

        return true;
      }).toList();

  Future<void> loadSongs() async {
    isLoadingSongs = true;
    if (songs.isEmpty) {
      notifyListeners();
    }

    String? savedRegistry;
    try {
      try {
        final directory = await getApplicationDocumentsDirectory();
        final file = File('${directory.path}/metadata_registry.json');
        if (file.existsSync()) {
          savedRegistry = file.readAsStringSync();
          final Map<String, dynamic> data = jsonDecode(savedRegistry);
          simulatedMetadata = data.map(
            (key, value) => MapEntry(key, Map<String, dynamic>.from(value)),
          );

          // El respaldo automático de Android puede restaurar el registro tras
          // reinstalar pero no la carpeta de portadas (es muy pesada). Sin esto,
          // esas canciones quedarían marcadas como "ya buscadas" apuntando a
          // archivos que no existen y nunca volverían a tener portada.
          final coversPath = '${directory.path}/covers/';
          if (!Directory(coversPath).existsSync()) {
            for (final meta in simulatedMetadata.values) {
              if (meta['artworkUrl']?.toString().startsWith('file://$coversPath') ?? false) {
                meta['artworkUrl'] = null;
                meta.remove('coverSearched');
              }
            }
          }
        }
      } catch (e) {
        print("Error loading simulated metadata: $e");
      }

      try {
        final prefs = await SharedPreferences.getInstance();
        hiddenSongs = prefs.getStringList('hidden_songs') ?? [];
        deletedSongs = prefs.getStringList('deleted_songs') ?? [];
      } catch (e) {
        print("Error loading hidden songs: $e");
      }

      // Al abrir la app, mostrar de una vez lo que había la última vez. Lo que
      // haya cambiado en el teléfono se actualiza después, sin que se note.
      String? savedSongs;
      if (songs.isEmpty) {
        try {
          final cache = await _songsCacheFile();
          if (cache.existsSync()) {
            savedSongs = cache.readAsStringSync();
            songs = _visibleSongs([for (final info in jsonDecode(savedSongs) as List) SongModel(info as Map)]);
            if (songs.isNotEmpty) _notifyLibraryChanged();
          }
        } catch (e) {
          print("Error loading songs cache: $e");
        }
      }

      try {
        final allSongs = await audioQuery.querySongs(
          sortType: null,
          orderType: OrderType.ASC_OR_SMALLER,
          uriType: UriType.EXTERNAL,
          ignoreCase: true,
        );
        songs = _visibleSongs(allSongs);

        final currentSongs = jsonEncode([for (final song in allSongs) song.getMap]);
        if (currentSongs != savedSongs) {
          await (await _songsCacheFile()).writeAsString(currentSongs);
        }
      } catch (e) {
        // Si falla la consulta se queda la lista que ya se estaba mostrando.
        print("Error querying songs: $e");
      }

      await _retryUnknownSongsOnce();

      // Generar o arreglar metadatos simulados para canciones viejas
      for (var song in songs) {
        final meta = simulatedMetadata[song.data];
        if (meta == null || _isUnknownArtist(meta['artist'] as String?)) {
          String artist = song.artist ?? "Unknown Artist";
          if (_isUnknownArtist(artist)) artist = "Unknown Artist";
          String parsedTitle = song.title;

          if (_isUnknownArtist(artist)) {
            final parsed = _parseFileName(song.data);
            artist = parsed.artist;
            parsedTitle = parsed.title;
          }

          simulatedMetadata[song.data] = {
            'artist': artist,
            'title': parsedTitle,
            'artworkUrl': meta?['artworkUrl'],
            // Conservar la marca: si no, las canciones sin artista se volverían
            // a buscar en cada apertura.
            if (meta?['coverSearched'] == true) 'coverSearched': true,
          };
        }
      }

      await _repairMismatchedMetadataOnce();

      try {
        final registry = jsonEncode(simulatedMetadata);
        if (registry != savedRegistry) {
          final directory = await getApplicationDocumentsDirectory();
          await File('${directory.path}/metadata_registry.json').writeAsString(registry);
        }
      } catch (e) {
        print("Error saving metadata registry: $e");
      }
    } finally {
      isLoadingSongs = false;
      hasLoadedSongs = true;
      _notifyLibraryChanged();
    }

    // Solo buscar en segundo plano si hay canciones que nunca se han buscado
    // (primera apertura, canciones nuevas o una sincronización que se cortó).
    // Si ya se buscaron todas, abrir la app no hace ninguna petición de red.
    if (songs.any((s) => _needsAutoCoverSync(s))) {
      syncMissingCovers();
    }

    // Al final y con la lista ya en pantalla: preparar el reproductor puede
    // tardar, y antes la dejaba vacía mientras tanto.
    await _restoreLastSong();
    await _embedInfo();
  }

  /// Deja lista la última canción, solo al abrir la app (cola vacía).
  Future<void> _restoreLastSong() async {
    if (queue.isNotEmpty || songs.isEmpty || audioPlayer.playing || _isPreviewingExternal) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastSongPath = prefs.getString('last_song_path');
      if (lastSongPath == null || queue.isNotEmpty || _isPreviewingExternal) return;
      // Mismo orden que la lista de Inicio, para que "siguiente" no brinque a
      // canciones al azar.
      final ordered = _songsByTitle();
      final index = ordered.indexWhere((s) => s.data == lastSongPath);
      if (index != -1) await playQueue(ordered, index, autoPlay: false);
    } catch (e) {
      print("Error restoring last song: $e");
    }
  }

  Future<void> saveMetadataRegistry() async {
    final docDir = await getApplicationDocumentsDirectory();
    await File('${docDir.path}/metadata_registry.json').writeAsString(jsonEncode(simulatedMetadata));
  }

  /// Integra un registro restaurado desde un respaldo: lo del respaldo manda
  /// (tiene las portadas y artistas ya corregidos). Se fusiona en memoria,
  /// así una sincronización en curso no lo pisa al guardar.
  Future<void> importMetadata(Map<String, Map<String, dynamic>> restored) async {
    simulatedMetadata.addAll(restored);
    await saveMetadataRegistry();
    _notifyLibraryChanged();
  }

  /// La sincronización automática solo procesa canciones sin portada que no
  /// se hayan buscado antes. Las que ya se buscaron sin éxito se marcan con
  /// 'coverSearched' para no repetir la búsqueda en cada apertura;
  /// "Actualizar portadas" sí las reintenta (y recupera portadas borradas).
  /// Solo mira el registro en memoria: nada de disco ni red, porque se evalúa
  /// para toda la biblioteca en cada apertura.
  bool _needsAutoCoverSync(SongModel song) {
    final meta = simulatedMetadata[song.data];
    return meta?['coverSearched'] != true && meta?['artworkUrl'] == null;
  }

  /// Busca portadas (y corrige artistas desconocidos) en segundo plano.
  /// [manual] es el botón "Actualizar portadas": reintenta también las que
  /// ya se buscaron sin éxito y mejora portadas de baja resolución. La
  /// automática (al abrir la app) solo atiende canciones nunca buscadas.
  Future<void> syncMissingCovers({bool manual = false}) async {
    if (isSyncingCovers) return;
    isSyncingCovers = true;
    notifyListeners();

    try {
      await _syncMissingCoversInBackground(manual: manual);
    } finally {
      isSyncingCovers = false;
      notifyListeners();
    }
    await _embedInfo();
  }

  /// Minúsculas, sin "(Official Video)"/"[Lyrics]" ni signos, para comparar
  /// títulos y artistas sin que el formato del nombre de archivo estorbe.
  static String _normalizeForMatch(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  static bool _looselyEquals(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    // Permite "loca" vs "loca remix", pero no que "a" coincida con todo.
    return (a.length >= 3 && b.contains(a)) || (b.length >= 3 && a.contains(b));
  }

  /// Título que se muestra en la lista (registro de metadatos o MediaStore).
  String displayTitle(SongModel song) =>
      simulatedMetadata[song.data]?['title']?.toString() ?? song.title;

  /// Artista que se muestra, en español cuando no se conoce.
  String displayArtist(SongModel song) {
    final artist = simulatedMetadata[song.data]?['artist']?.toString() ?? song.artist;
    return _isUnknownArtist(artist) ? 'Artista desconocido' : artist!;
  }

  /// Canciones en el mismo orden que la lista de Inicio.
  List<SongModel> _songsByTitle() {
    final keyed = [for (final song in songs) (key: titleSortKey(displayTitle(song)), song: song)]
      ..sort((a, b) => a.key.compareTo(b.key));
    return [for (final item in keyed) item.song];
  }

  /// Un resultado de YouTube Music solo se acepta si el título coincide y el
  /// artista está respaldado por lo que ya sabemos del archivo: el artista
  /// conocido o, si no hay, que el nombre del artista aparezca en el nombre
  /// del archivo / título original, o que la duración sea prácticamente la
  /// misma (dos canciones distintas con el mismo título casi nunca duran
  /// igual). Sin esa evidencia no se inventa nada.
  bool _isReliableMatch(
    String resultName,
    String resultArtistName,
    int? resultSeconds,
    SongModel song,
    String title,
    String artist,
  ) {
    final durationMs = song.duration;
    final resultTitle = _normalizeForMatch(resultName);
    final resultArtist = _normalizeForMatch(resultArtistName);
    // El título puede coincidir con el guardado o con el "artista" cuando
    // este es en realidad el título en otro idioma; en ese caso el artista
    // no coincidirá y se exigirá además nombre de archivo o duración.
    final titleMatches = _looselyEquals(resultTitle, _normalizeForMatch(title));
    final aliasMatches = !_isUnknownArtist(artist) && _looselyEquals(resultTitle, _normalizeForMatch(artist));
    if (!titleMatches && !aliasMatches) return false;

    // Si el artista guardado coincide, listo. Si no coincide no se descarta
    // todavía: a veces ese "artista" es en realidad el título en otro idioma
    // (p. ej. "AiAiA" con artista "アイ・アイ・ア"), así que se exige la
    // misma evidencia que cuando no hay artista.
    if (!_isUnknownArtist(artist) && _looselyEquals(resultArtist, _normalizeForMatch(artist))) {
      return true;
    }
    final fileInfo = _normalizeForMatch('${song.data.split('/').last} ${song.title}');
    if (resultArtist.length >= 2 && ' $fileInfo '.contains(' $resultArtist ')) return true;

    if (resultSeconds == null || durationMs == null || durationMs <= 0) return false;
    return (resultSeconds - durationMs / 1000).abs() <= 3;
  }

  Future<void> _syncMissingCoversInBackground({required bool manual}) async {
    final docDir = await getApplicationDocumentsDirectory();
    final coversDir = Directory('${docDir.path}/covers');
    if (!await coversDir.exists()) await coversDir.create(recursive: true);

    bool registryChanged = false;
    int coversSinceNotify = 0;
    int processedSinceFlush = 0;
    // Muchas búsquedas seguidas hacen que YouTube limite la conexión, y Explorar
    // se queda sin YouTube Music. Al abrir la app se hacen pocas; el resto
    // continúa la próxima vez.
    const maxAutomaticSearches = 30;
    int onlineSearches = 0;
    bool limited = false;
    final dio = dio_pkg.Dio();

    /// Devuelve true si la canción se procesó (para marcarla como buscada).
    Future<bool> syncSong(SongModel song) async {
      if (!manual && !_needsAutoCoverSync(song)) return false;

      final meta = simulatedMetadata[song.data];
      String? artworkUrl = meta?['artworkUrl']?.toString();
      final alreadySearched = meta?['coverSearched'] == true;
      // En automático no se corrigen artistas de canciones ya buscadas.
      final needsArtistFix = _isUnknownArtist(meta?['artist'] as String?) && (manual || !alreadySearched);

      bool needsArtworkSync;
      if (artworkUrl == null) {
        // Sin portada asignada todavía: hay que buscarla.
        needsArtworkSync = true;
      } else if (artworkUrl.startsWith('http')) {
        needsArtworkSync = manual && !alreadySearched;
      } else if (artworkUrl.startsWith('file://')) {
        final localFile = File(artworkUrl.replaceFirst('file://', ''));
        // Si no existe hay que buscarla. Si pesa menos de 40KB es casi seguro
        // baja resolución: solo se intenta mejorar a mano y una sola vez.
        needsArtworkSync = !localFile.existsSync() ||
            (manual && !alreadySearched && localFile.lengthSync() < 40000);
      } else {
        needsArtworkSync = false;
      }

      if (!needsArtworkSync && !needsArtistFix) return false;

      Uint8List? hdArtworkBytes;
      String? correctedArtist;
      String? correctedTitle;

      // 1. Primero buscar una portada ya embebida en el archivo (MediaStore/ID3),
      // es gratis e instantáneo comparado con salir a buscar a YouTube.
      if (needsArtworkSync) {
        try {
          // Primero la del archivo, a tamaño completo; la de Android es una
          // miniatura.
          Uint8List? localBytes;
          try {
            localBytes = await AudioTagUtils.readCover(song.data);
          } catch (e) {
            print("Error reading ID3 directly: $e");
          }
          if (localBytes == null || localBytes.isEmpty) {
            localBytes = await audioQuery.queryArtwork(song.id, ArtworkType.AUDIO);
          }
          if (localBytes != null && localBytes.isNotEmpty) {
            hdArtworkBytes = localBytes;
          }
        } catch (e) {
          print("Error checking local artwork: $e");
        }
      }

      // 2. Si falta portada local o el artista sigue sin identificarse, buscar en
      // YouTube Music: esto permite corregir artista/título aunque la portada ya esté bien.
      bool searchFailed = false;
      if (hdArtworkBytes == null || needsArtistFix) {
        try {
          final artist = (meta?['artist'] as String?) ?? '';
          final title = (meta?['title'] as String?) ?? song.title;

          // Primero "artista título"; si no aparece nada, solo el título, por
          // si el artista guardado está mal (y ensucia la búsqueda).
          final queries = [
            if (!_isUnknownArtist(artist)) "$artist $title",
            title,
          ];

          // Buscar solo canciones (search() general mezcla artistas, álbumes
          // y playlists y casi no deja canciones con qué comparar); si no hay
          // coincidencia, probar con videos, porque mucha música solo está
          // subida como video ("... (Official Video)").
          // Nunca tomar el primer resultado a ciegas: con títulos genéricos
          // ("Loca") devuelve la canción de otro artista. Si ninguno coincide,
          // la canción se queda como está.
          // Sin artista solo decide la duración: conviene ver más versiones.
          final maxResults = _isUnknownArtist(artist) ? 20 : 8;
          YtTrack? match;
          for (final query in queries) {
            for (final search in [YtMusicClient.searchSongs, YtMusicClient.searchVideos]) {
              onlineSearches++;
              match = (await search(query))
                  .take(maxResults)
                  .where((r) => _isReliableMatch(r.title, r.artist, r.seconds, song, title, artist))
                  .firstOrNull;
              if (match != null) break;
            }
            if (match != null) break;
          }

          if (match != null) {
            // Si el "artista" guardado resultó ser el título en otro idioma,
            // también es un artista falso: corregirlo, pero conservar el título.
            final artistIsTitleAlias = !_isUnknownArtist(artist) &&
                _looselyEquals(_normalizeForMatch(match.title), _normalizeForMatch(artist));
            if (needsArtistFix) {
              correctedArtist = match.artist;
              correctedTitle = match.title;
            } else if (artistIsTitleAlias) {
              correctedArtist = match.artist;
              correctedTitle = title;
            }

            final artwork = match.artworkUrl;
            if (hdArtworkBytes == null && artwork != null) {
              final res = await dio.get<List<int>>(
                artwork,
                options: dio_pkg.Options(responseType: dio_pkg.ResponseType.bytes),
              );

              if (res.data != null) {
                hdArtworkBytes = Uint8List.fromList(res.data!);
              }
            }
          }
        } catch (e) {
          searchFailed = true;
          if (e is YtMusicLimitedException) limited = true;
          print("Error buscando en YouTube Music para ${song.title}: $e");
        }
      }

      // Si falló la búsqueda (sin internet), que se reintente otro día.
      if (hdArtworkBytes == null && correctedArtist == null) return !searchFailed;

      simulatedMetadata[song.data] = simulatedMetadata[song.data] ?? {};
      final songMeta = simulatedMetadata[song.data]!;
      // Ya traía datos dentro: hay que reemplazarlos por los nuevos.
      if (songMeta.remove('embedded') == true) songMeta['infoEdited'] = true;

      if (correctedArtist != null) {
        songMeta['artist'] = correctedArtist;
        songMeta['title'] = correctedTitle;
        registryChanged = true;
      }

      // 3. Guardar la portada físicamente (si se encontró una nueva)
      if (hdArtworkBytes != null) {
        final safeTitle = (songMeta['title']?.toString() ?? song.data.split('/').last).replaceAll(RegExp(r'[\\/*?:"<>|]'), "");
        // El id evita que dos canciones con el mismo título compartan portada.
        final artFile = File('${coversDir.path}/${safeTitle}_${song.id}.jpg');
        await artFile.writeAsBytes(hdArtworkBytes);

        songMeta['artworkUrl'] = 'file://${artFile.path}';
        registryChanged = true;

        // Inyectar en ID3 la versión HD (con el artista/título ya corregidos).
        // Solo a mano: reescribir el archivo de audio completo por cada
        // canción en la sincronización automática son gigas de escritura; la
        // app ya muestra la portada desde su propio registro.
        // Los demás campos existentes (álbum, año, letra...) se conservan.
        // Las que descargó la app se guardan aparte, en _embedInfo.
        if (manual && !_isOwnDownload(song)) {
          try {
            final artistTag = songMeta['artist'] as String?;
            await AudioTagUtils.write(
              song.data,
              title: songMeta['title'] as String?,
              artist: _isUnknownArtist(artistTag) ? null : artistTag,
              covers: [hdArtworkBytes],
            );
          } catch (_) {}
        }

        // Mostrar las portadas conforme llegan (de 5 en 5).
        if (++coversSinceNotify >= 5) {
          coversSinceNotify = 0;
          _notifyLibraryChanged();
        }
      }
      return true;
    }

    // Mismo orden que la lista de Inicio (alfabético), para que las portadas
    // de lo que el usuario ve primero lleguen primero.
    final pending = _songsByTitle();

    // Varias búsquedas en paralelo: una por una, 7000 canciones tardan horas.
    int nextIndex = 0;
    Future<void> worker() async {
      while (nextIndex < pending.length && !limited) {
        if (!manual && onlineSearches >= maxAutomaticSearches) return;
        final searchesBefore = onlineSearches;
        final song = pending[nextIndex++];
        bool processed = false;
        try {
          processed = await syncSong(song);
        } catch (e) {
          print("Error sincronizando portada de ${song.title}: $e");
        }
        if (!manual && onlineSearches > searchesBefore) await Future.delayed(const Duration(seconds: 2));
        if (!processed) continue;

        // Marcar como buscada (con o sin resultado) para no repetir la
        // búsqueda en la próxima apertura, y guardar el registro por tandas
        // para no perder el avance si se cierra la app a medias.
        (simulatedMetadata[song.data] ??= {})['coverSearched'] = true;
        registryChanged = true;
        if (++processedSinceFlush >= 50) {
          processedSinceFlush = 0;
          await File('${docDir.path}/metadata_registry.json').writeAsString(jsonEncode(simulatedMetadata));
        }
      }
    }
    // La automática va más despacio para no trabar la app mientras se usa.
    await Future.wait(List.generate(manual ? 3 : 1, (_) => worker()));

    if (registryChanged) {
      final file = File('${docDir.path}/metadata_registry.json');
      await file.writeAsString(jsonEncode(simulatedMetadata));
      _notifyLibraryChanged();
      print("Sincronización de portadas offline y actualización HD completada.");
    }
  }

  Future<void> hideSong(String path) async {
    if (!hiddenSongs.contains(path)) {
      hiddenSongs.add(path);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('hidden_songs', hiddenSongs);
      } catch (e) {
        print("Error saving hidden songs: $e");
      }
      songs.removeWhere((s) => s.data == path);
      _notifyLibraryChanged();
    }
  }

  Future<void> unhideSong(String path) async {
    if (hiddenSongs.contains(path)) {
      hiddenSongs.remove(path);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('hidden_songs', hiddenSongs);
      } catch (e) {
        print("Error saving hidden songs: $e");
      }
      // Reload songs to ensure the unhidden song is back in the library
      await loadSongs();
    }
  }

  /// Borra la canción del teléfono. Si la descargó otra instalación u otra app,
  /// Android le pregunta al usuario. Devuelve false si no se borró, y entonces
  /// se queda en la lista.
  Future<bool> deleteSong(SongModel song) async {
    final path = song.data;
    final file = File(path);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {
        try {
          if (!await AetherChannel.deleteAudio(song.id)) return false;
        } catch (e) {
          print("Error deleting song file: $e");
          return false;
        }
      }
      try {
        // Que Android quite la canción de su índice; si no, querySongs() la
        // seguiría devolviendo.
        await audioQuery.scanMedia(path);
      } catch (e) {
        print("Error updating MediaStore: $e");
      }
    }

    final queueIndex = queue.indexWhere((s) => s.data == path);
    if (queueIndex != -1) removeFromQueue(queueIndex);
    songs.removeWhere((s) => s.data == path);

    // Por si el índice de Android tarda en enterarse. Va en su propia lista
    // para que no aparezca en "Canciones ocultas".
    if (!deletedSongs.contains(path)) deletedSongs.add(path);
    hiddenSongs.remove(path);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('deleted_songs', deletedSongs);
      await prefs.setStringList('hidden_songs', hiddenSongs);
      if (simulatedMetadata.remove(path) != null) await saveMetadataRegistry();
    } catch (e) {
      print("Error updating deleted song: $e");
    }

    _notifyLibraryChanged();
    return true;
  }

  // ------------------------------------------- Datos dentro de las canciones

  List<SongModel> _unprotected = [];
  bool _isEmbedding = false;

  /// Canciones de una instalación anterior cuyos datos no están dentro del
  /// archivo: se perderían al desinstalar. Android exige permiso para tocarlas.
  int get unprotectedSongs => _unprotected.length;

  bool _isOwnDownload(SongModel song) =>
      song.data.contains('/AppRec/') && song.data.toLowerCase().endsWith('.m4a');

  Future<void> _writeInfo(SongModel song, {int? id}) async {
    final meta = simulatedMetadata[song.data]!;
    final cover = File(meta['artworkUrl'].toString().replaceFirst('file://', ''));
    await AetherChannel.writeTags(
      song.data,
      id: id,
      title: displayTitle(song),
      artist: meta['artist'] as String?,
      album: meta['album'] as String?,
      cover: await cover.readAsBytes(),
    );
    simulatedMetadata[song.data]?['embedded'] = true;
  }

  /// Guarda artista, título y portada dentro de las descargas que aún no los
  /// traen, para que no se pierdan al desinstalar la app.
  Future<void> _embedInfo() async {
    if (_isEmbedding || isSyncingCovers) return;
    _isEmbedding = true;
    final unprotected = <SongModel>[];
    bool changed = false;
    try {
      for (final song in songs.toList()) {
        final meta = simulatedMetadata[song.data];
        if (meta == null || meta['embedded'] == true || !_isOwnDownload(song)) continue;
        if (_isUnknownArtist(meta['artist'] as String?)) continue;
        if (!(meta['artworkUrl']?.toString().startsWith('file://') ?? false)) continue;
        try {
          // Tras reinstalar, las que ya los traen no necesitan nada.
          if (meta['infoEdited'] != true && await AetherChannel.hasTags(song.data)) {
            meta['embedded'] = true;
          } else {
            await _writeInfo(song);
            meta.remove('infoEdited');
          }
          changed = true;
        } catch (_) {
          unprotected.add(song);
        }
      }
      if (changed) await saveMetadataRegistry();
    } catch (e) {
      print("Error guardando datos en las canciones: $e");
    } finally {
      _isEmbedding = false;
    }
    if (unprotected.length != _unprotected.length) {
      _unprotected = unprotected;
      _notifyLibraryChanged();
    } else {
      _unprotected = unprotected;
    }
  }

  /// Pide permiso una sola vez y guarda los datos en las canciones de una
  /// instalación anterior. Devuelve cuántas quedaron, o null si no dio permiso.
  Future<int?> protectSongs() async {
    final pending = _unprotected.toList();
    if (pending.isEmpty) return 0;
    if (!await AetherChannel.requestWrite([for (final song in pending) song.id])) return null;

    int saved = 0;
    final failed = <SongModel>[];
    for (final song in pending) {
      try {
        await _writeInfo(song, id: song.id);
        simulatedMetadata[song.data]?.remove('infoEdited');
        saved++;
      } catch (e) {
        print("No se pudo guardar en ${song.data}: $e");
        failed.add(song);
      }
    }
    _unprotected = failed;
    await saveMetadataRegistry();
    _notifyLibraryChanged();
    return saved;
  }

  // --------------------------------------------- Corregir artista y portada

  /// Busca canciones para que el usuario elija cuál es.
  Future<List<YtTrack>> searchSongInfo(String query) async {
    final results = await YtMusicClient.searchSongs(query);
    if (results.length < 5) results.addAll(await YtMusicClient.searchVideos(query));
    return results.take(20).toList();
  }

  /// Pone a [song] los datos elegidos y descarga su portada.
  Future<void> applySongInfo(SongModel song, YtTrack info) async {
    String? coverUrl;
    final url = info.artworkUrl;
    if (url != null) {
      final response = await dio_pkg.Dio().get<List<int>>(
        url,
        options: dio_pkg.Options(responseType: dio_pkg.ResponseType.bytes),
      );
      final docDir = await getApplicationDocumentsDirectory();
      final coversDir = Directory('${docDir.path}/covers');
      await coversDir.create(recursive: true);
      // Nombre nuevo cada vez: con el mismo se seguiría viendo la anterior.
      final file = File('${coversDir.path}/${song.id}_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await file.writeAsBytes(response.data!);
      coverUrl = 'file://${file.path}';
    }

    final meta = simulatedMetadata[song.data] ??= {};
    meta
      ..['title'] = info.title
      ..['artist'] = info.artist
      ..['coverSearched'] = true
      ..['infoEdited'] = true
      ..remove('embedded');
    if (coverUrl != null) meta['artworkUrl'] = coverUrl;
    await saveMetadataRegistry();
    _notifyLibraryChanged();
    _embedInfo();
  }

  Future<List<SongModel>> getHiddenSongModels() async {
    if (hiddenSongs.isEmpty) return [];
    final allSongs = await audioQuery.querySongs(
      sortType: null,
      orderType: OrderType.ASC_OR_SMALLER,
      uriType: UriType.EXTERNAL,
      ignoreCase: true,
    );
    return allSongs.where((song) => hiddenSongs.contains(song.data)).toList();
  }

  Future<void> playSong(int index) async {
    if (index < 0 || index >= songs.length) return;
    await playQueue(songs, index);
  }

  Future<void> playQueue(
    List<SongModel> newQueue,
    int startIndex, {
    bool autoPlay = true,
  }) async {
    if (startIndex < 0 || startIndex >= newQueue.length) return;

    // Si había una vista previa de Explorar sonando, termina aquí. Sin esto se
    // seguían ignorando los cambios de índice y la pantalla se quedaba en esta
    // canción aunque ya sonara otra.
    _isPreviewingExternal = false;

    queue = List.from(newQueue);
    currentIndex = startIndex;
    // Mostrar la canción de inmediato: con colas grandes, preparar el
    // reproductor tarda.
    notifyListeners();

    final audioSources = queue.map((song) => _createAudioSource(song)).toList();
    _playlist = ConcatenatingAudioSource(children: audioSources);

    try {
      await audioPlayer.setAudioSource(
        _playlist,
        initialIndex: startIndex,
        initialPosition: Duration.zero,
      );
      if (autoPlay) {
        audioPlayer.play();
      }
      notifyListeners();
    } catch (e) {
      print("Error playing queue: $e");
    }
  }

  AudioSource _createAudioSource(SongModel song) {
    final songPath = song.data;
    final metadata = simulatedMetadata[songPath];
    final title = metadata?['title'] ?? song.title;
    final artist = displayArtist(song);
    final artworkUrl = metadata?['artworkUrl']?.toString();
    // Las portadas locales llevan el título en el nombre del archivo. Con
    // Uri.parse, un "#" se toma como fragmento y la notificación se queda
    // mostrando la canción anterior; Uri.file sí escapa esos caracteres.
    final Uri? artworkUri;
    if (artworkUrl == null) {
      artworkUri = null;
    } else if (artworkUrl.startsWith('file://')) {
      artworkUri = Uri.file(artworkUrl.replaceFirst('file://', ''));
    } else {
      artworkUri = Uri.parse(
        artworkUrl.replaceFirst(RegExp(r'=w\d+-h\d+'), '=w1080-h1080'),
      );
    }

    return AudioSource.uri(
      Uri.file(songPath),
      tag: MediaItem(
        id: songPath,
        album: artist,
        title: title,
        artist: artist,
        artUri: artworkUri,
      ),
    );
  }

  void playNext() {
    if (audioPlayer.hasNext) {
      audioPlayer.seekToNext();
    } else if (queue.isNotEmpty) {
      audioPlayer.seek(Duration.zero, index: 0);
    }
  }

  void playPrevious() {
    if (audioPlayer.hasPrevious) {
      audioPlayer.seekToPrevious();
    } else if (queue.isNotEmpty) {
      audioPlayer.seek(Duration.zero, index: queue.length - 1);
    }
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = queue.removeAt(oldIndex);
    queue.insert(newIndex, item);

    // Move in ConcatenatingAudioSource to keep native queue in sync
    _playlist.move(oldIndex, newIndex);

    if (currentIndex == oldIndex) {
      currentIndex = newIndex;
    } else if (currentIndex > oldIndex && currentIndex <= newIndex) {
      currentIndex--;
    } else if (currentIndex < oldIndex && currentIndex >= newIndex) {
      currentIndex++;
    }
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= queue.length) return;

    queue.removeAt(index);
    _playlist.removeAt(index);

    if (currentIndex > index) {
      currentIndex--;
    }
    // If the removed item was the currently playing one, just_audio automatically skips to the next source!
    notifyListeners();
  }

  /// Reproduce una URL o archivo local suelto (ej. vista previa de una
  /// búsqueda en Explorar) usando el único AudioPlayer de la app. Guarda el
  /// estado de la cola real la primera vez que se llama, para poder
  /// restaurarlo con [stopExternalPreview].
  Future<void> playExternalPreview(
    String source, {
    String title = 'Vista previa',
    String? artist,
    bool isLocalFile = false,
  }) async {
    if (!_isPreviewingExternal) {
      _previewWasPlaying = audioPlayer.playing;
      _previewSavedPosition = queue.isNotEmpty ? audioPlayer.position : null;
    }
    _isPreviewingExternal = true;
    try {
      final uri = isLocalFile ? Uri.file(source) : Uri.parse(source);
      // just_audio_background exige que todo AudioSource tenga un MediaItem
      // como tag, o falla el assert al setearlo.
      await audioPlayer.setAudioSource(AudioSource.uri(
        uri,
        tag: MediaItem(id: source, title: title, artist: artist),
      ));
      // Sin await: play() no termina hasta que acaba o se pausa el audio.
      audioPlayer.play();
    } catch (e) {
      _isPreviewingExternal = false;
      rethrow;
    }
  }

  /// Detiene la vista previa y restaura la cola real (canción y posición)
  /// que estaba sonando antes de empezar a previsualizar, si había alguna.
  Future<void> stopExternalPreview() async {
    if (!_isPreviewingExternal) return;
    _isPreviewingExternal = false;
    try {
      await audioPlayer.stop();
      if (queue.isNotEmpty) {
        final restoreIndex = currentIndex.clamp(0, queue.length - 1);
        await audioPlayer.setAudioSource(
          _playlist,
          initialIndex: restoreIndex,
          initialPosition: _previewSavedPosition ?? Duration.zero,
        );
        if (_previewWasPlaying) {
          audioPlayer.play();
        }
      }
    } catch (e) {
      print("Error restaurando reproducción tras la vista previa: $e");
    }
  }

  void togglePlayPause() {
    if (audioPlayer.playing) {
      audioPlayer.pause();
    } else {
      audioPlayer.play();
    }
  }

  void toggleShuffle() {
    final enable = !audioPlayer.shuffleModeEnabled;
    audioPlayer.setShuffleModeEnabled(enable);
  }

  void toggleLoop() {
    final current = audioPlayer.loopMode;
    if (current == LoopMode.off) {
      audioPlayer.setLoopMode(LoopMode.all);
    } else if (current == LoopMode.all) {
      audioPlayer.setLoopMode(LoopMode.one);
    } else {
      audioPlayer.setLoopMode(LoopMode.off);
    }
  }
}
