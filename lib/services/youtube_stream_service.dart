import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:youtube_explode_dart/js_challenge.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// Opción de calidad de audio lista para mostrar en la UI y descargar.
class AudioQualityOption {
  final int itag;
  final String label;
  final String detail;
  final int bitrateBps;
  final double sizeMb;
  final StreamInfo streamInfo;

  const AudioQualityOption({
    required this.itag,
    required this.label,
    required this.detail,
    required this.bitrateBps,
    required this.sizeMb,
    required this.streamInfo,
  });
}

/// Opción de calidad de video lista para mostrar en la UI y descargar.
/// Si [isMuxed] es false, se descarga [videoStream] + [audioStream] y se unen
/// nativamente con MediaMuxer de Android sin recodificar.
class VideoQualityOption {
  final int videoItag;
  final int? audioItag;
  final bool isMuxed;
  final String qualityLabel;
  final int height;
  final double totalSizeMb;
  final StreamInfo videoStream;
  final AudioOnlyStreamInfo? audioStream;

  const VideoQualityOption({
    required this.videoItag,
    required this.audioItag,
    required this.isMuxed,
    required this.qualityLabel,
    required this.height,
    required this.totalSizeMb,
    required this.videoStream,
    required this.audioStream,
  });
}

/// Cliente HTTP seguro para YoutubeExplode que:
/// 1. Evita el crash `Invalid argument(s): No host specified in URI` cuando
///    YouTube devuelve formatos SABR sin URL directa.
/// 2. Usa un User-Agent moderno y evita mezclar headers de navegador con
///    clientes móviles de InnerTube.
class SafeYoutubeHttpClient extends YoutubeHttpClient {
  @override
  Map<String, String> get headers => const {
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0',
        'accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'accept-language': 'en-US,en;q=0.9',
      };

  @override
  Future<int?> getContentLength(
    dynamic url, {
    Map<String, String> headers = const {},
    bool validate = true,
  }) async {
    final uri = url is Uri ? url : Uri.tryParse(url.toString());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return 0;
    }
    return super.getContentLength(uri, headers: headers, validate: validate);
  }

  @override
  send(request) {
    final ua =
        request.headers['User-Agent'] ?? request.headers['user-agent'] ?? '';
    final isNativeClient = ua.startsWith('com.google.ios.') ||
        ua.startsWith('com.google.android.');
    if (isNativeClient) {
      request.headers.remove('Origin');
      request.headers.remove('origin');
      request.headers.remove('Sec-Fetch-Mode');
      request.headers.remove('sec-fetch-mode');
      request.headers.remove('Cookie');
      request.headers.remove('cookie');
    }
    return super.send(request);
  }
}

/// Solver de desafíos JS (`sig` y `n`) de YouTube ejecutado sobre el WebView
/// nativo de Android mediante MethodChannel.
class AndroidWebViewEJSSolver extends BaseEJSSolver {
  final MethodChannel _channel;
  bool _initialized = false;
  Future<void>? _initFuture;

  AndroidWebViewEJSSolver(this._channel);

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await (_initFuture ??= _doInit());
  }

  Future<void> _doInit() async {
    try {
      final modules = await EJSBuilder.getJSModules();
      await _channel.invokeMethod<bool>('initJs', {'initCode': modules});
      _initialized = true;
    } catch (e) {
      _initFuture = null;
      rethrow;
    }
  }

  @override
  Future<String> executeJavaScript(String jsCode) async {
    await _ensureInitialized();
    final result = await _channel.invokeMethod<String>('evalJs', {
      'code': jsCode,
    });
    if (result == null || result.isEmpty) {
      throw StateError('Empty JS challenge result from Android WebView');
    }
    return result;
  }

  @override
  void dispose() {}
}

/// YouTube pide verificar que no se es un bot (demasiadas peticiones desde esta
/// conexión). No es un error de la canción: hay que esperar.
class YoutubeBlockedException implements Exception {
  const YoutubeBlockedException();

  String get message =>
      'YouTube limitó las descargas por ahora. Espera un rato y reintenta';

  @override
  String toString() => message;
}

class _CachedManifest {
  final String resolvedVideoId;
  final StreamManifest manifest;
  final DateTime timestamp;

  _CachedManifest(this.resolvedVideoId, this.manifest)
      : timestamp = DateTime.now();

  bool get isFresh =>
      DateTime.now().difference(timestamp) < const Duration(minutes: 4);
}

class YouTubeStreamService {
  static final YouTubeStreamService _instance =
      YouTubeStreamService._internal();
  factory YouTubeStreamService() => _instance;

  static const MethodChannel _nativeChannel =
      MethodChannel('com.example.screenrecorder.screen_recorder/media_muxer');

  static const String _uaWeb =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';
  static const String _uaVisionOs01 =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15';
  static const String _uaVisionOs102 =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
  static const String _uaIos =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const String _uaIosProducer =
      'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const String _uaAndroidVr143 =
      'com.google.android.apps.youtube.vr.oculus/1.43.32 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/107.0.5284.2)';
  static const String _uaTvSamsung =
      'Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1';

  late final SafeYoutubeHttpClient _httpClient;
  late final YoutubeExplode _yt;
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 90),
      validateStatus: (_) => true,
    ),
  );

  String? _cachedVisitorData;
  DateTime? _visitorDataFetchedAt;
  final Map<String, _CachedManifest> _manifestCache = {};

  YouTubeStreamService._internal() {
    _httpClient = SafeYoutubeHttpClient();
    final solver =
        Platform.isAndroid ? AndroidWebViewEJSSolver(_nativeChannel) : null;
    _yt = YoutubeExplode(httpClient: _httpClient, jsSolver: solver);
  }

  YoutubeExplode get yt => _yt;

  /// Obtiene un `visitorData` fresco desde YouTube Music para habilitar los
  /// clientes tokenless actuales (VISIONOS 0.1 / 1.02).
  Future<String?> _getVisitorData({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedVisitorData != null &&
        _visitorDataFetchedAt != null &&
        DateTime.now().difference(_visitorDataFetchedAt!) <
            const Duration(minutes: 20)) {
      return _cachedVisitorData;
    }

    for (final endpoint in [
      'https://music.youtube.com/sw.js_data',
      'https://www.youtube.com/sw.js_data',
    ]) {
      try {
        final res = await _dio.get<String>(
          endpoint,
          options: Options(
            headers: {'User-Agent': _uaWeb},
            responseType: ResponseType.plain,
          ),
        );
        var raw = res.data ?? '';
        if (raw.startsWith(")]}'")) {
          raw = raw.substring(4);
        }
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.isNotEmpty) {
          final visitor = decoded[0]?[2]?[0]?[0]?[13]?.toString();
          if (visitor != null && visitor.isNotEmpty) {
            _cachedVisitorData = visitor;
            _visitorDataFetchedAt = DateTime.now();
            return visitor;
          }
        }
      } catch (e) {
        debugPrint('Error obteniendo visitorData desde $endpoint: $e');
      }
    }
    return _cachedVisitorData;
  }

  YoutubeApiClient _buildVisionOs01Client(String? visitorData) {
    return YoutubeApiClient(
      {
        'context': {
          'client': {
            'clientName': 'VISIONOS',
            'clientVersion': '0.1',
            'userAgent': _uaVisionOs01,
            'osName': 'VISION_OS',
            'osVersion': '1.3',
            'deviceMake': 'Apple',
            'deviceModel': 'RealityDevice14,1',
            'platform': 'MOBILE',
            'hl': 'en',
            'gl': 'US',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            'visitorData': ?visitorData,
          },
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
      headers: {
        'User-Agent': _uaVisionOs01,
        'X-Youtube-Client-Name': '101',
        'X-Youtube-Client-Version': '0.1',
        'X-Goog-Visitor-Id': ?visitorData,
        'Origin': 'https://music.youtube.com',
        'Referer': 'https://music.youtube.com/',
        'Content-Type': 'application/json',
      },
    );
  }

  YoutubeApiClient _buildVisionOs102Client(String? visitorData) {
    return YoutubeApiClient(
      {
        'context': {
          'client': {
            'clientName': 'VISIONOS',
            'clientVersion': '1.02',
            'userAgent': _uaVisionOs102,
            'osName': 'visionOS',
            'osVersion': '26.5.23O471',
            'deviceMake': 'Apple',
            'deviceModel': 'RealityDevice17,1',
            'hl': 'en',
            'gl': 'US',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            'visitorData': ?visitorData,
          },
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
      headers: {
        'User-Agent': _uaVisionOs102,
        'X-Youtube-Client-Name': '101',
        'X-Youtube-Client-Version': '1.02',
        'X-Goog-Visitor-Id': ?visitorData,
        'Origin': 'https://music.youtube.com',
        'Referer': 'https://music.youtube.com/',
        'Content-Type': 'application/json',
      },
    );
  }

  YoutubeApiClient _buildIosProducerClient(String? visitorData) {
    return YoutubeApiClient(
      {
        'context': {
          'client': {
            'clientName': 'IOS_PRODUCER',
            'clientVersion': '0.147.945',
            'deviceMake': 'Apple',
            'deviceModel': 'iPhone16,2',
            'userAgent': _uaIosProducer,
            'osName': 'iPhone',
            'osVersion': '18.3.2.22D82',
            'hl': 'en',
            'gl': 'US',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            'visitorData': ?visitorData,
          },
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
      headers: {
        'User-Agent': _uaIosProducer,
        'X-Youtube-Client-Name': '92',
        'X-Youtube-Client-Version': '0.147.945',
        'X-Goog-Visitor-Id': ?visitorData,
        'Content-Type': 'application/json',
      },
    );
  }

  YoutubeApiClient _buildAndroidVr143Client(String? visitorData) {
    return YoutubeApiClient(
      {
        'context': {
          'client': {
            'clientName': 'ANDROID_VR',
            'clientVersion': '1.43.32',
            'userAgent': _uaAndroidVr143,
            'osName': 'Android',
            'osVersion': '12',
            'deviceMake': 'Oculus',
            'deviceModel': 'Quest 3',
            'androidSdkVersion': 32,
            'hl': 'en',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            'visitorData': ?visitorData,
          },
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
      headers: {
        'User-Agent': _uaAndroidVr143,
        'X-Youtube-Client-Name': '28',
        'X-Youtube-Client-Version': '1.43.32',
        'X-Goog-Visitor-Id': ?visitorData,
        'Content-Type': 'application/json',
      },
    );
  }

  YoutubeApiClient _buildTvSamsungClient(String? visitorData) {
    return YoutubeApiClient(
      {
        'context': {
          'client': {
            'clientName': 'TVHTML5',
            'clientVersion': '5.20260707',
            'deviceMake': 'Samsung',
            'deviceModel': 'UKS9800',
            'osName': 'Tizen',
            'osVersion': '2.4.0',
            'userAgent': _uaTvSamsung,
            'hl': 'en',
            'timeZone': 'UTC',
            'utcOffsetMinutes': 0,
            'visitorData': ?visitorData,
          },
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
      headers: {
        'User-Agent': _uaTvSamsung,
        'X-Youtube-Client-Name': '7',
        'X-Youtube-Client-Version': '5.20260707',
        'X-Goog-Visitor-Id': ?visitorData,
        'Origin': 'https://www.youtube.com',
        'Referer': 'https://www.youtube.com/tv',
        'Content-Type': 'application/json',
      },
    );
  }

  bool _hasUsableStreams(StreamManifest m) =>
      m.audioOnly.isNotEmpty || m.muxed.isNotEmpty || m.hls.isNotEmpty;

  bool _isBotCheck(Object e) =>
      e.toString().toLowerCase().contains('not a bot');

  Future<StreamManifest?> _tryGetManifestForId(String id) async {
    bool blocked = false;
    var visitor = await _getVisitorData();

    // Fase 1: VISIONOS 0.1 + 1.02 sobre music.youtube.com con visitorData.
    // Devuelve audioOnly (48k/64k/128k/160k) y videoOnly (144p..2160p MP4)
    // directos sin límite de 512 KB ni necesidad de PO token.
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        final manifest = await _yt.videos.streamsClient.getManifest(
          id,
          ytClients: [
            _buildVisionOs01Client(visitor),
            _buildVisionOs102Client(visitor),
          ],
          requireWatchPage: false,
        );
        if (_hasUsableStreams(manifest)) return manifest;
      } catch (e) {
        debugPrint('Fase 1 (VISIONOS intento ${attempt + 1}) falló para $id: $e');
        blocked = blocked || _isBotCheck(e);
        // ~4% de los visitorData devuelven 400/vacío: renovar una vez.
        if (attempt == 0) {
          visitor = await _getVisitorData(forceRefresh: true);
        }
      }
    }

    // Fase 2: Clientes móviles directos sin watchPage.
    try {
      final manifest = await _yt.videos.streamsClient.getManifest(
        id,
        ytClients: [
          _buildIosProducerClient(visitor),
          YoutubeApiClient.ios,
          _buildAndroidVr143Client(visitor),
        ],
        requireWatchPage: false,
      );
      if (_hasUsableStreams(manifest)) return manifest;
    } catch (e) {
      debugPrint('Fase 2 (móvil directo) falló para $id: $e');
      blocked = blocked || _isBotCheck(e);
    }

    // Fase 3: Clientes Web / Smart TV con watchPage + solver JS en WebView.
    try {
      final manifest = await _yt.videos.streamsClient.getManifest(
        id,
        ytClients: [
          _buildTvSamsungClient(visitor),
          YoutubeApiClient.safari,
          YoutubeApiClient.tv,
          YoutubeApiClient.mweb,
        ],
        requireWatchPage: true,
      );
      if (_hasUsableStreams(manifest)) return manifest;
    } catch (e) {
      debugPrint('Fase 3 (watchPage + JS solver) falló para $id: $e');
      blocked = blocked || _isBotCheck(e);
    }

    // Probar otros videos no sirve si el bloqueo es de la conexión, y solo
    // suma más peticiones.
    if (blocked) throw const YoutubeBlockedException();
    return null;
  }

  /// Obtiene el [StreamManifest] para [videoId], con caché en memoria y
  /// búsqueda alternativa por título/artista si un Art Track específico está
  /// restringido regionalmente.
  Future<StreamManifest> getManifest(
    String videoId, {
    String? title,
    String? artist,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _manifestCache[videoId];
      if (cached != null && cached.isFresh) {
        return cached.manifest;
      }
    }

    final direct = await _tryGetManifestForId(videoId);
    if (direct != null) {
      _manifestCache[videoId] = _CachedManifest(videoId, direct);
      return direct;
    }

    // Respaldo: si el ID puntual (p. ej. un Art Track bloqueado) falló y
    // conocemos título/artista, probar un video equivalente en YouTube.
    if (title != null && title.trim().isNotEmpty) {
      try {
        final cleanArtist = (artist != null &&
                artist.trim().isNotEmpty &&
                !RegExp(r'^\d+:\d+$').hasMatch(artist.trim()))
            ? artist.trim()
            : '';
        final query =
            cleanArtist.isNotEmpty ? '$cleanArtist $title' : title.trim();
        final candidates = await _yt.search.search(query);
        for (final candidate in candidates.take(3)) {
          if (candidate.id.value == videoId) continue;
          final altManifest = await _tryGetManifestForId(candidate.id.value);
          if (altManifest != null) {
            _manifestCache[videoId] =
                _CachedManifest(candidate.id.value, altManifest);
            return altManifest;
          }
        }
      } on YoutubeBlockedException {
        rethrow;
      } catch (e) {
        debugPrint('Respaldo de búsqueda falló para "$title": $e');
      }
    }

    throw VideoUnplayableException(
      'No se encontraron streams reproducibles para $videoId',
    );
  }

  /// Devuelve el User-Agent que corresponde al cliente `c=` embebido en la URL
  /// firmada de `googlevideo.com`, evitando errores HTTP 403 por discrepancia.
  String _userAgentForStreamUrl(Uri url) {
    final clientParam = (url.queryParameters['c'] ?? '').toUpperCase();
    switch (clientParam) {
      case 'VISIONOS':
        final cver = url.queryParameters['cver'] ?? '';
        return cver.startsWith('1.') ? _uaVisionOs102 : _uaVisionOs01;
      case 'IOS':
        return _uaIos;
      case 'IOS_PRODUCER':
        return _uaIosProducer;
      case 'ANDROID_VR':
        return _uaAndroidVr143;
      case 'TVHTML5':
        return _uaTvSamsung;
      default:
        return _uaWeb;
    }
  }

  /// Descarga un [StreamInfo] a [outputPath] por bloques (evitando el
  /// throttling de YouTube y enviando el User-Agent exacto del cliente que
  /// firmó la URL). Si [maxBytes] se especifica (ej. vista previa), corta al
  /// alcanzar esa cantidad.
  Future<void> downloadStreamToFile(
    StreamInfo streamInfo,
    String outputPath, {
    void Function(int received, int total)? onProgress,
    int? maxBytes,
    CancelToken? cancelToken,
  }) async {
    final outFile = File(outputPath);
    await outFile.parent.create(recursive: true);
    if (await outFile.exists()) {
      await outFile.delete();
    }

    // Si es un stream HLS (m3u8) o fragmentado DASH, delegar al lector de fragmentos.
    if (streamInfo.container.name == 'm3u8' ||
        streamInfo.fragments.isNotEmpty) {
      final sink = outFile.openWrite();
      final total = maxBytes ?? streamInfo.size.totalBytes;
      int written = 0;
      try {
        await for (final chunk in _yt.videos.streamsClient.get(streamInfo)) {
          final cancelError = cancelToken?.cancelError;
          if (cancelError != null) throw cancelError;
          sink.add(chunk);
          written += chunk.length;
          onProgress?.call(written, total);
          if (maxBytes != null && written >= maxBytes) break;
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return;
    }

    final totalBytes = streamInfo.size.totalBytes;
    final targetBytes =
        maxBytes != null && maxBytes < totalBytes ? maxBytes : totalBytes;
    final ua = _userAgentForStreamUrl(streamInfo.url);
    final useHeaderRange =
        (streamInfo.url.queryParameters['c'] ?? '').toUpperCase().startsWith('ANDROID');

    const int chunkSize = 2 * 1024 * 1024; // 2 MB por bloque
    final sink = outFile.openWrite();
    int downloaded = 0;

    try {
      while (downloaded < targetBytes) {
        final start = downloaded;
        final end = (start + chunkSize - 1 < targetBytes - 1)
            ? start + chunkSize - 1
            : targetBytes - 1;

        Uri chunkUri = streamInfo.url;
        final Map<String, String> reqHeaders = {'User-Agent': ua};

        if (useHeaderRange) {
          reqHeaders['Range'] = 'bytes=$start-$end';
        } else {
          final qp = Map<String, String>.from(chunkUri.queryParameters);
          qp['range'] = '$start-$end';
          chunkUri = chunkUri.replace(queryParameters: qp);
        }

        Response<ResponseBody>? response;
        Object? lastErr;
        for (int retry = 0; retry < 3; retry++) {
          try {
            response = await _dio.get<ResponseBody>(
              chunkUri.toString(),
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.stream,
                headers: reqHeaders,
              ),
            );
            if (response.statusCode != null &&
                response.statusCode! >= 200 &&
                response.statusCode! < 300 &&
                response.data != null) {
              break;
            }
            lastErr = HttpException(
              'HTTP ${response.statusCode} descargando stream itag=${streamInfo.tag}',
            );
            response = null;
          } catch (e) {
            if (cancelToken?.isCancelled ?? false) rethrow;
            lastErr = e;
            response = null;
          }
          await Future.delayed(Duration(milliseconds: 350 * (retry + 1)));
        }

        if (response == null || response.data == null) {
          throw lastErr ??
              const HttpException('No se pudo descargar el bloque de stream');
        }

        int chunkReceived = 0;
        await for (final data in response.data!.stream) {
          sink.add(data);
          downloaded += data.length;
          chunkReceived += data.length;
          onProgress?.call(downloaded, targetBytes);
          if (downloaded >= targetBytes) break;
        }

        if (chunkReceived == 0) {
          throw const HttpException('Respuesta vacía desde el servidor de medios');
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  /// Construye las opciones de calidad de audio ordenadas de mayor a menor
  /// bitrate, deduplicadas por nivel de calidad.
  List<AudioQualityOption> getAudioQualityOptions(StreamManifest manifest) {
    final audioStreams = manifest.audioOnly.toList();
    if (audioStreams.isEmpty) {
      // Respaldo extremo si solo hubiera stream muxed.
      final muxed = manifest.muxed.toList()
        ..sort((a, b) =>
            b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      if (muxed.isEmpty) return const [];
      final best = muxed.first;
      return [
        AudioQualityOption(
          itag: best.tag,
          label: 'Estándar (~128 kbps)',
          detail: 'M4A / AAC • ${best.size.totalMegaBytes.toStringAsFixed(1)} MB',
          bitrateBps: 128000,
          sizeMb: best.size.totalMegaBytes,
          streamInfo: best,
        ),
      ];
    }

    // Agrupar por nivel de calidad (kbps) para mostrar opciones claras sin
    // repetir dos streams casi idénticos de ~48 kbps. Si empatan en nivel, se
    // prefiere contenedor mp4 (AAC nativo, no requiere transcodificación).
    int tierForKbps(double kbps) {
      if (kbps >= 134) return 160;
      if (kbps >= 96) return 128;
      if (kbps >= 58) return 64;
      return 48;
    }

    final Map<int, AudioOnlyStreamInfo> byTier = {};
    for (final s in audioStreams) {
      final tier = tierForKbps(s.bitrate.kiloBitsPerSecond);
      final existing = byTier[tier];
      if (existing == null) {
        byTier[tier] = s;
      } else {
        final sIsMp4 = s.container == StreamContainer.mp4;
        final exIsMp4 = existing.container == StreamContainer.mp4;
        if (sIsMp4 && !exIsMp4) {
          byTier[tier] = s;
        } else if (sIsMp4 == exIsMp4 &&
            s.bitrate.bitsPerSecond > existing.bitrate.bitsPerSecond) {
          byTier[tier] = s;
        }
      }
    }

    final sortedTiers = byTier.keys.toList()..sort((a, b) => b.compareTo(a));
    return sortedTiers.map((tier) {
      final s = byTier[tier]!;
      final kbps = s.bitrate.kiloBitsPerSecond.round();
      final String tierName;
      final int targetBps;
      switch (tier) {
        case 160:
          tierName = 'Alta (~${kbps >= 150 ? kbps : 160} kbps)';
          targetBps = 192000;
          break;
        case 128:
          tierName = 'Estándar (~$kbps kbps)';
          targetBps = 128000;
          break;
        case 64:
          tierName = 'Media (~$kbps kbps)';
          targetBps = 64000;
          break;
        default:
          tierName = 'Baja / Ahorro (~$kbps kbps)';
          targetBps = 48000;
          break;
      }
      final formatLabel = s.container == StreamContainer.mp4 ? 'M4A / AAC' : 'M4A (Alta eficiencia)';
      return AudioQualityOption(
        itag: s.tag,
        label: tierName,
        detail: '$formatLabel • ${s.size.totalMegaBytes.toStringAsFixed(1)} MB',
        bitrateBps: targetBps,
        sizeMb: s.size.totalMegaBytes,
        streamInfo: s,
      );
    }).toList();
  }

  /// Construye todas las opciones de calidad de video disponibles (1080p, 720p,
  /// 480p, 360p, 240p, 144p, etc.), combinando videoOnly MP4 + audioOnly AAC
  /// mediante MediaMuxer nativo cuando hace falta.
  List<VideoQualityOption> getVideoQualityOptions(StreamManifest manifest) {
    // Mejor pista de audio MP4 (AAC) para unir con videoOnly MP4.
    final mp4AudioStreams = manifest.audioOnly
        .where((s) => s.container == StreamContainer.mp4)
        .toList()
      ..sort((a, b) =>
          b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
    final bestMp4Audio = mp4AudioStreams.firstOrNull;

    final Map<int, VideoQualityOption> byHeight = {};

    // 1. Pistas videoOnly MP4 (ofrecen todas las resoluciones: 144p..1080p+).
    //    Se prefiere códec H.264 (avc1) para compatibilidad universal con
    //    MediaMuxer y el reproductor de video en cualquier dispositivo Android.
    if (bestMp4Audio != null) {
      final mp4Videos = manifest.videoOnly
          .where((s) => s.container == StreamContainer.mp4)
          .toList();

      for (final v in mp4Videos) {
        final height = v.videoResolution.height;
        if (height <= 0) continue;
        // Limitar a <= 1080p si es AV1 en gamas medias, o permitir hasta 1080p/1440p/2160p
        // priorizando siempre avc1 > hevc > av01.
        final existing = byHeight[height];
        final vRank = _videoCodecRank(v.videoCodec);
        final exRank = existing != null && existing.videoStream is VideoOnlyStreamInfo
            ? _videoCodecRank((existing.videoStream as VideoOnlyStreamInfo).videoCodec)
            : -1;

        if (existing == null ||
            vRank > exRank ||
            (vRank == exRank &&
                v.bitrate.bitsPerSecond > existing.videoStream.bitrate.bitsPerSecond)) {
          final totalMb =
              v.size.totalMegaBytes + bestMp4Audio.size.totalMegaBytes;
          byHeight[height] = VideoQualityOption(
            videoItag: v.tag,
            audioItag: bestMp4Audio.tag,
            isMuxed: false,
            qualityLabel: '${height}p${v.framerate.framesPerSecond > 30 ? "${v.framerate.framesPerSecond.round()}" : ""}',
            height: height,
            totalSizeMb: totalMb,
            videoStream: v,
            audioStream: bestMp4Audio,
          );
        }
      }
    }

    // 2. Añadir cualquier stream muxed (video+audio juntos, ej. 360p) cuya
    //    resolución no esté ya cubierta.
    for (final m in manifest.muxed) {
      final height = m.videoResolution.height;
      byHeight.putIfAbsent(
        height,
        () => VideoQualityOption(
          videoItag: m.tag,
          audioItag: null,
          isMuxed: true,
          qualityLabel: m.qualityLabel,
          height: height,
          totalSizeMb: m.size.totalMegaBytes,
          videoStream: m,
          audioStream: null,
        ),
      );
    }

    final options = byHeight.values.toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    return options;
  }

  int _videoCodecRank(String codec) {
    final lower = codec.toLowerCase();
    if (lower.startsWith('avc1')) return 3; // H.264: máxima compatibilidad
    if (lower.startsWith('hev1') || lower.startsWith('hvc1')) return 2;
    if (lower.startsWith('av01')) return 1;
    return 0;
  }

  /// Une una pista de video MP4 y una de audio M4A en un único `.mp4` usando
  /// `android.media.MediaMuxer` sin recodificar.
  Future<String> muxVideoAndAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
  }) async {
    if (!Platform.isAndroid) {
      await File(videoPath).copy(outputPath);
      return outputPath;
    }
    final res = await _nativeChannel.invokeMethod<String>('muxVideoAndAudio', {
      'videoPath': videoPath,
      'audioPath': audioPath,
      'outputPath': outputPath,
    });
    return res ?? outputPath;
  }

  /// Convierte o remuxea cualquier pista de audio descargada (DASH M4A o
  /// WebM/Opus) a un archivo `.m4a` estándar (AAC en contenedor MPEG-4 no
  /// fragmentado), compatible con etiquetas MP4/portada y MediaStore.
  Future<String> convertToM4a({
    required String inputPath,
    required String outputPath,
    int bitrate = 128000,
  }) async {
    if (!Platform.isAndroid) {
      await File(inputPath).copy(outputPath);
      return outputPath;
    }
    final res = await _nativeChannel.invokeMethod<String>('convertToM4a', {
      'inputPath': inputPath,
      'outputPath': outputPath,
      'bitrate': bitrate,
    });
    return res ?? outputPath;
  }

  /// Notifica a MediaStore de Android para indexar un archivo recién guardado.
  Future<void> scanMedia(String path) async {
    if (!Platform.isAndroid) return;
    try {
      await _nativeChannel
          .invokeMethod<bool>('scanMedia', {'path': path})
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('scanMedia warning: $e');
    }
  }
}
