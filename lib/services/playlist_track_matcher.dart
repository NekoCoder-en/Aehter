import 'package:screen_recorder/models/imported_playlist.dart';
import 'package:screen_recorder/services/yt_music_client.dart';
import 'package:screen_recorder/utils/music_match.dart';

class PlaylistTrackMatcher {
  Future<void> match(ImportedTrack track) async {
    track.error = null;
    track.selectedCandidateIndex = null;
    track.candidates = [];
    final directId = track.directVideoId;
    if (directId != null && directId.isNotEmpty) {
      track.candidates = [
        ImportedTrackCandidate(
          videoId: directId,
          title: track.title,
          artist: track.artist,
          seconds: track.duration?.inSeconds,
          artworkUrl: track.artworkUrl,
          autoAccepted: true,
        ),
      ];
      track.selectedCandidateIndex = 0;
      return;
    }

    final query = '${track.artist} ${track.title}'.trim();
    if (query.isEmpty) {
      track.candidates = [];
      track.error = 'Faltan título y artista';
      return;
    }
    final results = await YtMusicClient.searchSongs(query);
    final scored = <ImportedTrackCandidate>[];
    final seen = <String>{};
    for (final result in results.take(15)) {
      if (!seen.add(result.videoId)) continue;
      final parts = score(
        track.title,
        track.artist,
        track.duration,
        result.title,
        result.artist,
        result.seconds,
      );
      if (parts.title < 25) continue;
      scored.add(
        ImportedTrackCandidate(
          videoId: result.videoId,
          title: result.title,
          artist: result.artist,
          seconds: result.seconds,
          artworkUrl: result.artworkUrl,
          score: parts.total,
        ),
      );
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    track.candidates = scored.take(3).toList();
    if (track.candidates.isEmpty) {
      track.error = 'Sin coincidencias confiables';
      return;
    }

    final best = results
        .where((result) => result.videoId == track.candidates.first.videoId)
        .first;
    final parts = score(
      track.title,
      track.artist,
      track.duration,
      best.title,
      best.artist,
      best.seconds,
    );
    final durationOkay =
        track.duration == null ||
        best.seconds == null ||
        (best.seconds! - track.duration!.inSeconds).abs() <= 8;
    final artistOkay = track.artist.trim().isEmpty ? false : parts.artist >= 18;
    final automatic =
        parts.total >= 78 && parts.title >= 44 && artistOkay && durationOkay;
    if (automatic) {
      track.selectedCandidateIndex = 0;
      track.candidates[0] = ImportedTrackCandidate(
        videoId: track.candidates.first.videoId,
        title: track.candidates.first.title,
        artist: track.candidates.first.artist,
        seconds: track.candidates.first.seconds,
        artworkUrl: track.candidates.first.artworkUrl,
        score: track.candidates.first.score,
        autoAccepted: true,
      );
    }
  }

  static MatchScore score(
    String wantedTitle,
    String wantedArtist,
    Duration? wantedDuration,
    String candidateTitle,
    String candidateArtist,
    int? candidateSeconds,
  ) {
    final title = _titleSimilarity(wantedTitle, candidateTitle);
    final artist = _artistSimilarity(wantedArtist, candidateArtist);
    var duration = 8;
    if (wantedDuration != null && candidateSeconds != null) {
      final difference = (wantedDuration.inSeconds - candidateSeconds).abs();
      duration = switch (difference) {
        <= 2 => 15,
        <= 5 => 13,
        <= 8 => 10,
        <= 15 => 5,
        <= 25 => 1,
        _ => 0,
      };
    }
    var penalty = 0;
    final wanted = normalizeMusicText(wantedTitle);
    final candidate = normalizeMusicText(candidateTitle);
    for (final label in const [
      'live',
      'en vivo',
      'remix',
      'cover',
      'karaoke',
      'sped up',
      'slowed',
    ]) {
      final normalized = normalizeMusicText(label);
      if (candidate.contains(normalized) && !wanted.contains(normalized)) {
        penalty += 15;
      }
    }
    final total = (title + artist + duration - penalty).clamp(0, 100);
    return MatchScore(
      title: title,
      artist: artist,
      duration: duration,
      total: total,
    );
  }

  static int _titleSimilarity(String wanted, String candidate) {
    final a = normalizeMusicText(wanted);
    final b = normalizeMusicText(candidate);
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 55;
    final aVariants = titleTokenVariants(
      wanted,
    ).map((tokens) => tokens.join(' ')).toSet();
    final bVariants = titleTokenVariants(
      candidate,
    ).map((tokens) => tokens.join(' ')).toSet();
    if (aVariants.any(bVariants.contains)) return 52;
    if (aVariants.any((value) => value.length > 4 && b.contains(value)) ||
        bVariants.any((value) => value.length > 4 && a.contains(value))) {
      return 44;
    }
    return (_tokenSimilarity(a, b) * 40).round();
  }

  static int _artistSimilarity(String wanted, String candidate) {
    final a = normalizeMusicText(
      wanted.replaceAll(
        RegExp(r'\s+-\s+Topic$|VEVO$', caseSensitive: false),
        '',
      ),
    );
    final b = normalizeMusicText(
      candidate.replaceAll(
        RegExp(r'\s+-\s+Topic$|VEVO$', caseSensitive: false),
        '',
      ),
    );
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 30;
    final artists = wanted
        .split(
          RegExp(
            r'\s*(?:,|;|&|/|\bfeat\.?\b|\bfeaturing\b|\bwith\b|\bcon\b)\s*',
            caseSensitive: false,
          ),
        )
        .map(normalizeMusicText)
        .where((name) => name.length > 1);
    for (final artist in artists) {
      if (artist == b || _containsPhrase(b, artist) || _containsPhrase(a, b)) {
        return 27;
      }
    }
    return (_tokenSimilarity(a, b) * 21).round();
  }

  static bool _containsPhrase(String text, String phrase) =>
      text == phrase ||
      text.startsWith('$phrase ') ||
      text.endsWith(' $phrase') ||
      text.contains(' $phrase ');

  static double _tokenSimilarity(String a, String b) {
    final left = a.split(' ').where((token) => token.isNotEmpty).toSet();
    final right = b.split(' ').where((token) => token.isNotEmpty).toSet();
    if (left.isEmpty || right.isEmpty) return 0;
    final intersection = left.intersection(right).length;
    return 2 * intersection / (left.length + right.length);
  }
}

class MatchScore {
  final int title;
  final int artist;
  final int duration;
  final int total;

  const MatchScore({
    required this.title,
    required this.artist,
    required this.duration,
    required this.total,
  });
}
