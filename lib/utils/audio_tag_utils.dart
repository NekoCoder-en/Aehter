import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';

/// Lectura/escritura de etiquetas (ID3, MP4...) con audio_metadata_reader,
/// que es Dart puro: reemplaza a audiotags, cuya librería nativa
/// (libaudiotags.so) no está alineada a 16 KB y Android 15+ la marca como
/// incompatible. La API del paquete es síncrona, así que todo corre en un
/// isolate aparte para no trabar la UI con archivos grandes.
class AudioTagUtils {
  /// Bytes de la primera portada embebida en el archivo, o null.
  static Future<Uint8List?> readCover(String path) {
    return Isolate.run(() {
      final metadata = readMetadata(File(path), getImage: true);
      return metadata.pictures.firstOrNull?.bytes;
    });
  }

  /// Escribe título, artista, álbum opcional y portadas. Los demás campos que
  /// ya tenga el archivo (año, letra...) se conservan. Una lista vacía en
  /// [covers] quita las portadas embebidas.
  static Future<void> write(
    String path, {
    required String? title,
    required String? artist,
    String? album,
    required List<Uint8List> covers,
  }) {
    return Isolate.run(() {
      updateMetadata(File(path), (metadata) {
        metadata.setTitle(title);
        metadata.setArtist(artist);
        if (album != null && album.trim().isNotEmpty) {
          metadata.setAlbum(album.trim());
        }
        metadata.setPictures([
          for (final bytes in covers) Picture(bytes, 'image/jpeg', PictureType.coverFront),
        ]);
      });
    });
  }
}
