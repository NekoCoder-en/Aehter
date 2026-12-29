import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../services/audio_manager.dart';
import '../services/download_manager.dart';
import '../theme/app_colors.dart';
import '../widgets/downloads_sheet.dart';
import 'explore_screen.dart';
import 'library_screen.dart';
import 'songs_tab.dart';

/// Contenedor de las tres pestañas. La lista de canciones está en [SongsTab].
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;

  // Se crean una sola vez: cambiar de pestaña no reconstruye las otras.
  late final List<Widget> _pages = [
    SongsTab(onExplore: () => _selectTab(1)),
    const ExploreScreen(),
    const LibraryScreen(),
  ];

  void _selectTab(int index) => setState(() => _selectedIndex = index);

  @override
  Widget build(BuildContext context) {
    final hasMiniPlayer = context.select<AudioManager, bool>((m) => m.currentSong != null);

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _pages),
      // Scoped a un Consumer propio: el progreso de descarga notifica muy seguido
      // (varias veces por segundo) y no debe reconstruir toda la pantalla.
      floatingActionButton: Consumer<DownloadManager>(
        builder: (context, downloadManager, child) {
          if (_selectedIndex != 1 || !downloadManager.hasVisibleDownloads) return const SizedBox.shrink();
          // Sin este margen tapaba el botón de play del mini reproductor.
          return Padding(
            padding: EdgeInsets.only(bottom: hasMiniPlayer ? 80 : 0),
            child: FloatingActionButton(
              backgroundColor: AppColors.primary,
              onPressed: () => DownloadsSheet.show(context),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const FaIcon(FontAwesomeIcons.download, color: Colors.black),
                  if (downloadManager.hasActiveDownloads)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                        child: Text(
                          '${downloadManager.activeDownloadsCount}',
                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: BottomNavigationBar(
        backgroundColor: const Color(0xFF1A1A1A),
        selectedItemColor: Colors.white,
        unselectedItemColor: Colors.grey,
        type: BottomNavigationBarType.fixed,
        currentIndex: _selectedIndex,
        onTap: _selectTab,
        items: const [
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.house), label: 'Inicio'),
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.compass), label: 'Explorar'),
          BottomNavigationBarItem(icon: FaIcon(FontAwesomeIcons.book), label: 'Biblioteca'),
        ],
      ),
    );
  }
}
