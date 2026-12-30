import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_manager.dart';
import '../../theme/app_colors.dart';
import '../song_artwork.dart';

class PlayerQueueSheet extends StatefulWidget {
  final bool isExpanded;
  final VoidCallback onToggle;
  final ValueChanged<DragUpdateDetails> onDragUpdate;
  final Color bgColor;

  const PlayerQueueSheet({
    super.key,
    required this.isExpanded,
    required this.onToggle,
    required this.onDragUpdate,
    required this.bgColor,
  });

  @override
  State<PlayerQueueSheet> createState() => _PlayerQueueSheetState();
}

class _PlayerQueueSheetState extends State<PlayerQueueSheet> {
  // La lista solo existe mientras se ve: cerrada, se rehacía completa con cada
  // cambio de canción.
  late bool _showList = widget.isExpanded;

  @override
  void didUpdateWidget(PlayerQueueSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isExpanded) _showList = true;
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      bottom: widget.isExpanded ? 0 : -(height * 0.77),
      left: 0,
      right: 0,
      height: height * 0.85,
      onEnd: () {
        if (!widget.isExpanded && _showList) setState(() => _showList = false);
      },
      child: GestureDetector(
        onVerticalDragUpdate: widget.onDragUpdate,
        // Color sólido en vez de desenfoque: el desenfoque se recalculaba en
        // cada cuadro y era lo que más pesaba en esta pantalla.
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Color.lerp(widget.bgColor, Colors.black, 0.45),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onToggle,
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 12, bottom: 10),
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2)),
                      ),
                      const Text(
                        'Siguiente en la cola',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
              if (_showList) const Expanded(child: _QueueList()),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueueList extends StatelessWidget {
  const _QueueList();

  @override
  Widget build(BuildContext context) {
    final audioManager = context.watch<AudioManager>();
    if (audioManager.queue.isEmpty) {
      return const Center(child: Text('La cola está vacía', style: TextStyle(color: Colors.white54)));
    }

    return ReorderableListView.builder(
      itemCount: audioManager.queue.length,
      onReorder: audioManager.reorderQueue,
      padding: const EdgeInsets.only(bottom: 24),
      proxyDecorator: (child, index, animation) => Material(color: Colors.transparent, child: child),
      itemBuilder: (context, index) {
        final song = audioManager.queue[index];
        final isCurrent = index == audioManager.currentIndex;
        return Dismissible(
          key: ValueKey('${song.id}_$index'),
          direction: DismissDirection.endToStart,
          onDismissed: (_) => audioManager.removeFromQueue(index),
          background: Container(
            color: Colors.red,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
              leading: SongArtwork(
                songId: song.id,
                artworkUrl: audioManager.simulatedMetadata[song.data]?['artworkUrl']?.toString(),
                size: 48,
              ),
              title: Text(
                audioManager.displayTitle(song),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isCurrent ? AppColors.primary : Colors.white,
                  fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              subtitle: Text(
                audioManager.displayArtist(song),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              trailing: const Icon(Icons.drag_handle, color: Colors.white38),
              onTap: () => audioManager.playQueue(audioManager.queue, index),
            ),
          ),
        );
      },
    );
  }
}
