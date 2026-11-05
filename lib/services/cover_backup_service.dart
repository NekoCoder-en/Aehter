import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'audio_manager.dart';

/// Respaldo de portadas y metadatos corregidos (registro + carpeta covers/).
/// Todo eso vive en los datos privados de la app y Android lo borra al
/// desinstalar; con este .zip el usuario lo guarda donde quiera (Drive,
/// Descargas...) y lo restaura tras reinstalar sin volver a buscar nada.
class CoverBackupService {
  static const _registryName = 'metadata_registry.json';
  static const _coversDirName = 'covers';

  /// Crea el .zip y abre el menú de compartir para guardarlo.
  static Future<void> exportBackup(AudioManager audioManager) async {
    final docDir = await getApplicationDocumentsDirectory();
    final tempDir = await getTemporaryDirectory();
    final now = DateTime.now();
    final stamp = '${now.year}${_two(now.month)}${_two(now.day)}';
    final zipPath = '${tempDir.path}/aether_portadas_$stamp.zip';

    // Guardar primero el registro en memoria para incluir lo más reciente.
    await audioManager.saveMetadataRegistry();

    // Sin compresión: las portadas ya son JPG y comprimirlas otra vez solo
    // gasta CPU/batería. Se escribe por streams, sin cargar todo en memoria.
    final encoder = ZipFileEncoder()..create(zipPath, level: ZipFileEncoder.store);
    try {
      final registry = File('${docDir.path}/$_registryName');
      if (await registry.exists()) await encoder.addFile(registry, _registryName);
      final coversDir = Directory('${docDir.path}/$_coversDirName');
      if (await coversDir.exists()) await encoder.addDirectory(coversDir);
    } finally {
      await encoder.close();
    }

    await SharePlus.instance.share(ShareParams(
      files: [XFile(zipPath, mimeType: 'application/zip')],
      text: 'Respaldo de portadas de Aether',
    ));
  }

  /// Pide el .zip al usuario y lo restaura. Devuelve cuántas canciones se
  /// restauraron, o null si canceló.
  static Future<int?> importBackup(AudioManager audioManager) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked == null) return null;

    final docDir = await getApplicationDocumentsDirectory();
    final tempDir = await getTemporaryDirectory();
    final zipFile = File('${tempDir.path}/restore_backup.zip');
    final extractDir = Directory('${tempDir.path}/restore_backup');

    try {
      // En Android el archivo llega como content:// (sin ruta), así que se
      // copia por stream a un temporal antes de descomprimirlo.
      final sink = zipFile.openWrite();
      await sink.addStream(picked.readAsByteStream());
      await sink.close();

      if (await extractDir.exists()) await extractDir.delete(recursive: true);
      await extractFileToDisk(zipFile.path, extractDir.path);

      final backupRegistry = File('${extractDir.path}/$_registryName');
      if (!await backupRegistry.exists()) {
        throw const FormatException('El archivo no es un respaldo de Aether.');
      }

      // Copiar las portadas a la carpeta actual de la app.
      final coversDir = Directory('${docDir.path}/$_coversDirName');
      await coversDir.create(recursive: true);
      final backupCovers = Directory('${extractDir.path}/$_coversDirName');
      if (await backupCovers.exists()) {
        await for (final entity in backupCovers.list()) {
          if (entity is File) {
            await entity.copy('${coversDir.path}/${entity.uri.pathSegments.last}');
          }
        }
      }

      // Las rutas de las portadas apuntan a la carpeta de la instalación
      // anterior; se reescriben a la actual por si cambió.
      final Map<String, dynamic> data = jsonDecode(await backupRegistry.readAsString());
      final restored = <String, Map<String, dynamic>>{};
      data.forEach((songPath, value) {
        final meta = Map<String, dynamic>.from(value);
        final artworkUrl = meta['artworkUrl']?.toString();
        final marker = '/$_coversDirName/';
        if (artworkUrl != null && artworkUrl.startsWith('file://') && artworkUrl.contains(marker)) {
          final fileName = artworkUrl.substring(artworkUrl.lastIndexOf(marker) + marker.length);
          meta['artworkUrl'] = 'file://${coversDir.path}/$fileName';
        }
        restored[songPath] = meta;
      });

      await audioManager.importMetadata(restored);
      return restored.length;
    } finally {
      if (await zipFile.exists()) await zipFile.delete();
      if (await extractDir.exists()) await extractDir.delete(recursive: true);
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
