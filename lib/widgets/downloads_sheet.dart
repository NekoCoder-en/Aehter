/* lib/widgets/downloads_sheet.dart */
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/download_manager.dart';
import '../theme/app_colors.dart';

/// "3 de 14 canciones", más lo que haya fallado. Compartido con Explorar.
String albumDownloadStatus(AlbumDownload album) {
  if (album.total == 0) return 'Preparando...';
  final done = '${album.completedCount} de ${album.total} canciones';
  if (album.isWaitingForConnection) return '$done • Esperando conexión';
  if (album.isActive || album.failedCount == 0) return done;
  return '$done • ${album.failedCount} con error';
}

/// Panel "Descargas": cada álbum es una sola fila con su avance total (se abre
/// para ver sus canciones) y las canciones sueltas van aparte.
class DownloadsSheet extends StatelessWidget {
  const DownloadsSheet({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => const DownloadsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DownloadManager>();
    final albums = manager.albums;
    final singles = manager.singles;

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Descargas',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (manager.hasWaitingForConnection)
                    IconButton(
                      tooltip: 'Comprobar conexión y reanudar',
                      icon: const Icon(Icons.wifi_rounded, color: Colors.amber),
                      onPressed: manager.resumePendingDownloads,
                    ),
                  if (manager.hasActiveDownloads)
                    TextButton(
                      onPressed: manager.cancelAll,
                      child: const Text(
                        'Cancelar todo',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  TextButton(
                    onPressed: manager.clearFinished,
                    child: const Text(
                      'Limpiar',
                      style: TextStyle(color: AppColors.primary),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: albums.isEmpty && singles.isEmpty
                  ? Center(
                      child: Text(
                        'No hay descargas',
                        style: TextStyle(color: Colors.grey.shade500),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final album in albums)
                          _AlbumTile(key: ObjectKey(album), album: album),
                        for (final task in singles)
                          _TaskTile(key: ObjectKey(task), task: task),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  final AlbumDownload album;

  const _AlbumTile({super.key, required this.album});

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DownloadManager>();
    final failed = !album.isActive && album.failedCount > 0;
    final error = failed ? album.errorMessage : null;

    return Theme(
      // Sin las líneas que ExpansionTile dibuja al abrirse.
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        iconColor: Colors.grey,
        collapsedIconColor: Colors.grey,
        controlAffinity: ListTileControlAffinity.leading,
        title: Row(
          children: [
            _Cover(url: album.artworkUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                album.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(
                value: album.total == 0 ? null : album.progress,
                color: failed ? Colors.redAccent : AppColors.primary,
                backgroundColor: Colors.grey.shade800,
              ),
              const SizedBox(height: 4),
              Text(
                '${albumDownloadStatus(album)} • ${(album.progress * 100).toInt()}%',
                style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
              ),
              if (error != null)
                Text(
                  error,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
            ],
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (failed)
              IconButton(
                tooltip: 'Reintentar las que fallaron',
                icon: const Icon(Icons.refresh, color: AppColors.primary),
                onPressed: () => manager.retryAlbum(album.id),
              ),
            if (album.isCompleted)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.check, color: AppColors.primary),
              )
            else
              IconButton(
                tooltip: album.isActive ? 'Cancelar álbum' : 'Quitar',
                icon: const Icon(Icons.close, color: Colors.grey),
                onPressed: () => manager.cancelAlbum(album.id),
              ),
          ],
        ),
        children: [
          for (final task in album.tasks)
            _TaskTile(key: ObjectKey(task), task: task),
        ],
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  final DownloadTask task;

  const _TaskTile({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DownloadManager>();

    final Widget status;
    if (task.isCompleted) {
      status = const Text(
        'Completado',
        style: TextStyle(color: AppColors.primary),
      );
    } else if (task.hasError) {
      status = Text(
        task.errorMessage ?? 'Error',
        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
      );
    } else if (task.isDownloading) {
      status = Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: task.progress > 0 ? task.progress : null,
              color: AppColors.primary,
              backgroundColor: Colors.grey.shade800,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${(task.progress * 100).toInt()}%',
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
      );
    } else {
      final waiting = task.errorMessage?.startsWith('Sin internet') == true;
      status = Text(
        task.errorMessage ?? 'En cola...',
        style: TextStyle(color: waiting ? Colors.amber : Colors.grey),
      );
    }

    return ListTile(
      leading: _Cover(url: task.artworkUrl),
      title: Text(
        task.qualityLabel != null
            ? '${task.title} (${task.qualityLabel})'
            : task.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: status,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (task.hasError)
            IconButton(
              tooltip: 'Reintentar',
              icon: const Icon(Icons.refresh, color: AppColors.primary),
              onPressed: () => manager.retry(task),
            ),
          if (task.isCompleted)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.check, color: AppColors.primary),
            )
          else
            IconButton(
              tooltip: task.hasError ? 'Quitar' : 'Cancelar',
              icon: const Icon(Icons.close, color: Colors.grey),
              onPressed: () => manager.cancel(task),
            ),
        ],
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  final String? url;

  const _Cover({required this.url});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: 40,
      height: 40,
      color: Colors.grey.shade800,
      child: const Icon(Icons.music_note, color: Colors.grey, size: 20),
    );
    final source = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: source == null || source.isEmpty
          ? placeholder
          : source.startsWith('file://')
          ? Image.file(
              File(source.replaceFirst('file://', '')),
              width: 40,
              height: 40,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) => placeholder,
            )
          : CachedNetworkImage(
              imageUrl: source,
              width: 40,
              height: 40,
              fit: BoxFit.cover,
              errorWidget: (context, url, error) => placeholder,
            ),
    );
  }
}
