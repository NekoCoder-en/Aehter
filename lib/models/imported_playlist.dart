enum MusicImportSource {
  spotify('Spotify'),
  youtubeMusic('YouTube Music'),
  youtube('YouTube'),
  deezer('Deezer'),
  appleMusic('Apple Music'),
  file('Archivo'),
  text('Texto');

  final String label;
  const MusicImportSource(this.label);
}

class ImportedTrackCandidate {
  final String videoId;
  final String title;
  final String artist;
  final int? seconds;
  final String? artworkUrl;
  final int score;
  final bool autoAccepted;

  const ImportedTrackCandidate({
    required this.videoId,
    required this.title,
    required this.artist,
    this.seconds,
    this.artworkUrl,
    this.score = 100,
    this.autoAccepted = false,
  });
}

class ImportedTrack {
  final String sourceId;
  final int position;
  final String title;
  final String artist;
  final String? album;
  final Duration? duration;
  final String? artworkUrl;
  final String? sourceUrl;
  final String? directVideoId;

  bool selected;
  bool isMatching = false;
  bool alreadyDownloaded = false;
  String? localPath;
  String? error;
  List<ImportedTrackCandidate> candidates = [];
  int? selectedCandidateIndex;

  ImportedTrack({
    required this.sourceId,
    required this.position,
    required this.title,
    required this.artist,
    this.album,
    this.duration,
    this.artworkUrl,
    this.sourceUrl,
    this.directVideoId,
    this.selected = true,
  });

  ImportedTrackCandidate? get match {
    final index = selectedCandidateIndex;
    if (index == null || index < 0 || index >= candidates.length) return null;
    return candidates[index];
  }

  bool get isReady => directVideoId != null || match != null;
  bool get needsReview =>
      !alreadyDownloaded &&
      candidates.isNotEmpty &&
      match == null &&
      error == null;

  String get statusLabel {
    if (alreadyDownloaded) return 'Ya está en tu biblioteca';
    if (isMatching) return 'Buscando…';
    if (isReady) return 'Coincidencia lista';
    if (needsReview) return 'Elige una coincidencia';
    if (error != null) return error!;
    return 'Pendiente de búsqueda';
  }
}

class ImportedPlaylist {
  final MusicImportSource source;
  final String sourceId;
  final String? sourceUrl;
  final String title;
  final String? artworkUrl;
  final bool isAlbum;
  final bool isPartial;
  final int? declaredTotal;
  final List<ImportedTrack> tracks;

  ImportedPlaylist({
    required this.source,
    required this.sourceId,
    required this.title,
    required this.tracks,
    this.sourceUrl,
    this.artworkUrl,
    this.isAlbum = false,
    this.isPartial = false,
    this.declaredTotal,
  });

  List<ImportedTrack> get selectedTracks => tracks
      .where((track) => track.selected && !track.alreadyDownloaded)
      .toList();

  int get readyCount => selectedTracks.where((track) => track.isReady).length;
  int get reviewCount =>
      selectedTracks.where((track) => track.needsReview).length;
  int get errorCount =>
      selectedTracks.where((track) => track.error != null).length;
  bool get hasSearched => tracks.any(
    (track) =>
        track.candidates.isNotEmpty ||
        track.error != null ||
        track.directVideoId != null,
  );
}

class PlaylistImportException implements Exception {
  final String message;
  const PlaylistImportException(this.message);

  @override
  String toString() => message;
}
